"""Publish an already independently verified draft, once, on exact owner-approved branch.

The signed draft is never built again. An exact release-pins.json is required.
"""
import argparse
import hashlib
import json
import os
import pathlib
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

import prepare_release_draft as draft
import prepare

SOURCE = "4c66f4471d90efe9abd04a5051af5b8d4b24a39b"
TREE = "3f3cbb176c9a215212070b5877e6427071d05cd8"
QUAL = "9f5510768fdf09ce47e556c894420a57a3b954fd"
DRAFT_HEAD = "fdfd6572b2ff7ee571f1cab4aad39b3d4c05f3bd"
DRAFT_RUN = 53163420878
DRAFT_JOB = 164628934820
DRAFT_SCRIPT_BLOB = "ae6daf962492be0b6bfc113ffb685167944f7a0d"
BRANCH = "refs/heads/work/trenvoq-v1602-finish-draft"
H = "build/hosted-1601-m3600/"
WORKFLOW = ".github/workflows/trenvoq-1602-finish-draft.yml"
DELTA = {WORKFLOW, H + "finish_release.py", H + "release-pins.json"}
need = draft.need


def git(repo, *args):
    env = {k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "UPDATE_KEY_B64")}
    return subprocess.check_output(["git", "-C", str(repo), *args], env=env).decode().strip()


def check_pins(value):
    need(type(value) is dict and set(value) == {"id", "alias", "source", "tree", "exe_size", "exe_sha",
        "assets", "draft_head", "draft_run", "draft_job", "qualification_head"}, "exact pins schema")
    need(value["source"] == SOURCE and value["tree"] == TREE and value["qualification_head"] == QUAL and
         value["draft_head"] == DRAFT_HEAD and value["draft_run"] == DRAFT_RUN and value["draft_job"] == DRAFT_JOB,
         "exact qualified draft provenance")
    need(type(value["id"]) is int and value["id"] > 0 and
         (value["alias"] == draft.TAG or re.fullmatch(r"untagged-[a-f0-9]+", value["alias"])),
         "draft identity")
    need(type(value["exe_size"]) is int and 2 <= value["exe_size"] <= 200_000_000 and
         re.fullmatch(r"[a-f0-9]{64}", value["exe_sha"]), "exact executable pin")
    assets = value["assets"]
    need(type(assets) is dict and set(assets) == set(draft.ASSETS), "exact assets")
    for name, row in assets.items():
        need(type(row) is list and len(row) == 3 and type(row[0]) is int and row[0] > 0 and
             type(row[1]) is int and row[1] > 0 and re.fullmatch(r"[a-f0-9]{64}", row[2]), "asset pin " + name)
    need(len({row[0] for row in assets.values()}) == len(draft.ASSETS) and
         assets["update.sig"][1] == 512 and assets[draft.meta.ZIP][1:] == assets[draft.meta.ZIP + ".chunk-000"][1:],
         "distinct ID, signature and chunk pin")
    return {name: tuple(row) for name, row in assets.items()}


def before(info, assets, token):
    draft.check_prior(token)
    r = draft.api("GET", draft.API + "/releases/" + str(info["id"]), token)
    pins = {name: (size, sha) for name, (_, size, sha) in assets.items()}
    need(draft.check_draft(r, pins, info["id"]) == (info["alias"], assets),
         "signed existing draft changed; no publication")


def verify_published(r, info, assets):
    need(r.get("id") == info["id"] and r.get("tag_name") == draft.TAG and
         r.get("target_commitish") == SOURCE and r.get("draft") is False and
         r.get("prerelease") is False and r.get("name") == draft.TITLE and
         r.get("body") == draft.BODY, "published release identity")
    rows = r.get("assets")
    need(type(rows) is list and len(rows) == len(assets) and {a.get("name") for a in rows} == set(assets),
         "published asset set")
    for a in rows:
        name = a["name"]
        aid, size, sha = assets[name]
        need(a.get("id") == aid and a.get("state") == "uploaded" and a.get("size") == size and
             a.get("digest") == "sha256:" + sha and a.get("url") == draft.API + "/releases/assets/" + str(aid) and
             a.get("browser_download_url") == draft.FEED + "download/" + draft.TAG + "/" + name,
             "published asset identity " + name)


def publish_once(info, assets, token):
    # This is the single publication mutation. Never retry an uncertain PATCH.
    endpoint = draft.API + "/releases/" + str(info["id"])
    req = urllib.request.Request(endpoint, method="PATCH", data=json.dumps({
        "draft": False, "make_latest": "true"}).encode("utf-8"), headers={
            "User-Agent": "TRENVOQ-finish-exact-draft", "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28", "Content-Type": "application/json",
            "Authorization": "Bearer " + token})
    try:
        with urllib.request.build_opener(draft.NoRedirect()).open(req, timeout=60) as f:
            published = json.load(f)
    except (urllib.error.URLError, TimeoutError):
        raise RuntimeError("Publication outcome uncertain. Inspect existing release; do not republish.") from None
    verify_published(published, info, assets)
    print("TQ1602_PUBLISHED", info["id"], SOURCE, flush=True)


def public_asset(name, path, pin, latest):
    _, size, sha = pin
    url = draft.FEED + ("latest/download/" if latest else "download/" + draft.TAG + "/") + name
    for _ in range(5):
        try:
            response = draft.safe_open(url)
            break
        except urllib.error.HTTPError as ex:
            if ex.code not in (301, 302, 303, 307, 308):
                raise RuntimeError("public download HTTP " + str(ex.code)) from None
            url = ex.headers["Location"]
    else:
        raise RuntimeError("too many public redirects")
    draft.stream_asset(response, path, size, sha)


def check_public(info, assets, job_root):
    for attempt in range(6):
        try:
            verify_published(draft.api("GET", draft.API + "/releases/latest", None), info, assets)
            verify_published(draft.api("GET", draft.API + "/releases/tags/" + draft.TAG, None), info, assets)
            tag = draft.api("GET", draft.API + "/git/ref/tags/" + draft.TAG, None)["object"]
            need(tag.get("type") == "commit" and tag.get("sha") == SOURCE, "public tag source")
            with tempfile.TemporaryDirectory(dir=job_root, prefix="public-readback-") as td:
                p = pathlib.Path(td)
                for name in draft.ASSETS:
                    public_asset(name, p / ("tag-" + name), assets[name], False)
                    public_asset(name, p / ("latest-" + name), assets[name], True)
            print("TQ1602_PUBLIC_TAG_LATEST_ALL_FOUR_BYTES_OK", info["id"], SOURCE, flush=True)
            return
        except (ValueError, RuntimeError, urllib.error.URLError, TimeoutError, FileExistsError):
            if attempt == 5:
                raise RuntimeError("Published but public readback unconfirmed; inspect release, do not republish") from None
            time.sleep(20)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("pins", type=pathlib.Path)
    args = parser.parse_args()
    need(os.environ.get("GITHUB_REPOSITORY") == draft.REPO and os.environ.get("GITHUB_REF") == BRANCH and
         os.environ.get("GITHUB_EVENT_NAME") == "push" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted",
         "exact finish job guard")
    need(not os.environ.get("UPDATE_KEY_B64") and bool(os.environ.get("GH_TOKEN")), "scoped publish token only")
    token = os.environ.pop("GH_TOKEN")
    repo = pathlib.Path(os.environ["GITHUB_WORKSPACE"]).resolve()
    need(args.pins.resolve() == repo / H / "release-pins.json", "exact reviewed pins path")
    need(git(repo, "rev-parse", "HEAD^") == DRAFT_HEAD and git(repo, "rev-parse", "HEAD") == os.environ["GITHUB_SHA"],
         "exact draft branch ancestry")
    need(set(git(repo, "diff", "--no-renames", "--name-only", DRAFT_HEAD, "HEAD").splitlines()) == DELTA,
         "finish-only changes")
    need(git(repo, "rev-parse", "HEAD:" + H + "prepare_release_draft.py") == DRAFT_SCRIPT_BLOB and
         git(repo, "rev-parse", SOURCE + "^{tree}") == TREE, "exact independent verification code and source")
    need(not git(repo, "status", "--porcelain", "--untracked-files=all"), "unclean finish checkout")
    info = json.loads(args.pins.read_bytes())
    assets = check_pins(info)
    before(info, assets, token)
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"], prefix="tq1602-finish-") as td:
        root = pathlib.Path(td)
        source = root / "exact-product"
        env = {k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "UPDATE_KEY_B64")}
        subprocess.run(["git", "-C", str(repo), "worktree", "add", "--detach", str(source), SOURCE],
                       env=env, check=True, stdout=subprocess.DEVNULL)
        try:
            files = root / "verified-draft"
            files.mkdir()
            for name in draft.ASSETS:
                draft.download(name, files / name, assets[name], token)
            # Authenticated readback bytes are re-verified in a separate Linux job.
            # Pinned public key, source, full old signed manifest, chunk and the
            # current exact signed ZIP member are checked before any mutation.
            pins, exe_size, exe_sha = draft.validate_local(files, source, repo / H / "prior",
                assets["update.json"][2], False)
            need((exe_size, exe_sha) == (info["exe_size"], info["exe_sha"]) and
                 pins == {name: (size, sha) for name, (_, size, sha) in assets.items()}, "exact draft readback")
            print("TQ1602_INDEPENDENT_DRAFT_SIGNED_BYTES_OK", info["id"], exe_sha, flush=True)
            before(info, assets, token)
            publish_once(info, assets, token)
            check_public(info, assets, root)
        finally:
            subprocess.run(["git", "-C", str(repo), "worktree", "remove", "--force", str(source)],
                           env=env, check=True)


if __name__ == "__main__":
    main()
