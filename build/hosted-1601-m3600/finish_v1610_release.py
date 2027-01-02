"""Publish an already independently verified draft, once, on exact owner-approved branch.

The signed draft is never built again. An exact v1610-release-pins.json is required.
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

SOURCE = "918842fc6cd1aff191f3bd169b7036d11715e3eb"
TREE = "9d88f611aebd729d95efe3fd6b73911a003a732e"
QUAL = "f7d5665bf81392035664c31941e51c4b9e4f1903"
DRAFT_HEAD = "f7d5665bf81392035664c31941e51c4b9e4f1903"
DRAFT_RUN = 53335213065
DRAFT_JOB = 165174770451
DRAFT_SCRIPT_BLOB = "c5e0f77b968a3a7720ebe9af6877818cea39284c"
BRANCH = "refs/heads/work/trenvoq-v1610-finish-exact-draft"
H = "build/hosted-1601-m3600/"
WORKFLOW = ".github/workflows/trenvoq-1610-finish-exact-draft.yml"
DELTA = {WORKFLOW, H + "finish_v1610_release.py", H + "v1610-release-pins.json"}
need = draft.need
DRAFT_TREE = "44d786efb7eb84aca3dba08245f03ea3cb348e15"
DRAFT_BRANCH = "work/trenvoq-v1610-history-scope-qualification"
MAIN = "a9d971cd59dee706459e002e17a3eb15fc1e854e"
PRIOR = "5b0aefae4ec635cca6d7c5542046199c1a3d4387"
PIN_SHA = "1dbd707fd9f4e058ca6e7cb1e7537f48bd689a0d865bea325d45c8fa6bb0e4dc"
DEPS = {
    "prepare_release_draft.py": DRAFT_SCRIPT_BLOB,
    "prepare.py": "415298846c654f2eb1ed9d495ad9bf19ba344dcc",
    "manifest_preflight.py": "21d009989d3f9f1943be5ed31a8f4a83c7622b26",
}
NEW_ID = 507960286
NEW_ALIAS = "untagged-3bc94f5fe6a0164c8e71"
PRIOR_ASSETS = {
    "TRENVOQ-AI-Windows-components.zip": (986019597,51526679,"4200dcc33553969e4ed480a4b04b73881f014f88b9cbdc8474f4d5f529d8fff4"),
    "TRENVOQ-AI-Windows-components.zip.chunk-000": (986020679,51526679,"4200dcc33553969e4ed480a4b04b73881f014f88b9cbdc8474f4d5f529d8fff4"),
    "update.json": (986019457,15852,"b98a69f0e36e88cbed4d0bbd87558ddccb607abb703de69153495d447380f7f8"),
    "update.sig": (986019540,512,"8f0395de2a3325d0229830f6eb1c67fcbf5201a9c6a4cad44894ba547470dc2e"),
}

def get(path, token=None, missing=False):
    return draft.api("GET", draft.API + path, token, missing=missing)

def check_unchanged(token=None):
    need(get("/git/ref/heads/main",token)["object"]["sha"] == MAIN, "main unchanged")
    prior = get("/releases/506930670",token)
    need(prior.get("tag_name")==draft.PRIOR and prior.get("target_commitish")==PRIOR and prior.get("draft") is False and prior.get("prerelease") is False, "prior release unchanged")
    need({a["name"]:(a["id"],a["size"],a["digest"].removeprefix("sha256:")) for a in prior["assets"]} == PRIOR_ASSETS and len(prior["assets"])==4, "prior assets unchanged")
    need(get("/git/ref/tags/"+draft.PRIOR,token)["object"] == {"sha": PRIOR,"type":"commit","url":draft.API+"/git/commits/"+PRIOR}, "prior tag unchanged")
    if token:
        archived = get("/releases/506828376",token)
        need(archived.get("draft") is True and archived.get("tag_name")=="v1.6.0.3-precompact-private-506828376" and archived.get("target_commitish")=="dec443db76b971a637fd38e5ebd50c351237796b","preserved older draft")

def verify_run(token):
    run=get("/actions/runs/"+str(DRAFT_RUN),token)
    need((run.get("id"),run.get("head_sha"),run.get("head_branch"),run.get("status"),run.get("conclusion"),run.get("event"),run.get("run_attempt"))==(DRAFT_RUN,DRAFT_HEAD,DRAFT_BRANCH,"completed","success","push",1),"exact successful native run")
    jobs=get("/actions/runs/"+str(DRAFT_RUN)+"/jobs?per_page=100",token)
    need(jobs.get("total_count")==1 and len(jobs.get("jobs",[]))==1,"one successful native job")
    job=jobs["jobs"][0]
    need(job.get("id")==DRAFT_JOB and job.get("run_id")==DRAFT_RUN and job.get("status")=="completed" and job.get("conclusion")=="success" and job.get("name")=="qualify" and "windows-2025" in job.get("labels",[]),"exact Windows job")
    need(all(s.get("conclusion")=="success" for s in job.get("steps",[])) and {s.get("number") for s in job.get("steps",[])} >= {13,14,15}, "all native and signed draft gates")

def one_draft(token):
    found=[]
    for page in range(1,21):
        rs=get("/releases?per_page=100&page="+str(page),token)
        need(type(rs) is list,"release pagination")
        found.extend((r.get("id"),r.get("draft")) for r in rs if r.get("tag_name")==draft.TAG)
        if len(rs)<100: break
    else: raise ValueError("release listing exceeded bound")
    need(found==[(NEW_ID,True)],"exact sole release draft")



def git(repo, *args):
    env = {k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "UPDATE_KEY_B64")}
    return subprocess.check_output(["git", "-C", str(repo), *args], env=env).decode().strip()


def check_pins(value):
    need(type(value) is dict and set(value) == {"id", "alias", "source", "tree", "exe_size", "exe_sha",
        "assets", "draft_head", "draft_run", "draft_job", "qualification_head"}, "exact pins schema")
    need(value["source"] == SOURCE and value["tree"] == TREE and value["qualification_head"] == QUAL and
         value["draft_head"] == DRAFT_HEAD and value["draft_run"] == DRAFT_RUN and value["draft_job"] == DRAFT_JOB,
         "exact qualified draft provenance")
    need(value["id"] == NEW_ID and value["alias"] == NEW_ALIAS,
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
    check_unchanged(token)
    verify_run(token)
    one_draft(token)
    r = draft.api("GET", draft.API + "/releases/" + str(info["id"]), token)
    pins = {name: (size, sha) for name, (_, size, sha) in assets.items()}
    need(draft.check_draft(r, pins, info["id"]) == (info["alias"], assets),
         "signed existing draft changed; no publication")


def verify_published(r, info, assets, public_urls=True):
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
             (not public_urls or a.get("browser_download_url") == draft.FEED + "download/" + draft.TAG + "/" + name),
             "published asset identity " + name)


def publish_once(info, assets, token):
    # This is the single publication mutation. Never retry an uncertain PATCH.
    need(info["id"] == NEW_ID, "exact publication ID")
    endpoint = draft.API + "/releases/" + str(NEW_ID)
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
    verify_published(published, info, assets, False)
    print("TQ1610_PUBLISHED", info["id"], SOURCE, flush=True)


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


def check_public(info, assets, job_root, source, prior, token):
    for attempt in range(6):
        try:
            verify_published(draft.api("GET", draft.API + "/releases/latest", None), info, assets)
            verify_published(draft.api("GET", draft.API + "/releases/tags/" + draft.TAG, None), info, assets)
            tag = draft.api("GET", draft.API + "/git/ref/tags/" + draft.TAG, None)["object"]
            need(tag.get("type") == "commit" and tag.get("sha") == SOURCE, "public tag source")
            check_unchanged(token)
            with tempfile.TemporaryDirectory(dir=job_root, prefix="public-readback-") as td:
                p = pathlib.Path(td)
                for latest in (False, True):
                    out = p / ("latest" if latest else "tag"); out.mkdir()
                    for name in draft.ASSETS: public_asset(name, out / name, assets[name], latest)
                    pins, size, sha = draft.validate_local(out, source, prior, assets["update.json"][2], False)
                    need((size,sha)==(info["exe_size"],info["exe_sha"]) and pins=={n:(s,h) for n,(_,s,h) in assets.items()},"public exact signed bytes")
            print("TQ1610_PUBLIC_TAG_LATEST_ALL_FOUR_BYTES_OK", info["id"], SOURCE, flush=True)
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
    need(not os.environ.get("UPDATE_KEY_B64") and not os.environ.get("AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64") and bool(os.environ.get("GH_TOKEN")), "scoped publish token only")
    token = os.environ.pop("GH_TOKEN")
    repo = pathlib.Path(os.environ["GITHUB_WORKSPACE"]).resolve()
    need(args.pins.resolve() == repo / H / "v1610-release-pins.json" and hashlib.sha256(args.pins.read_bytes()).hexdigest()==PIN_SHA, "exact reviewed pins path and bytes")
    need(git(repo, "rev-parse", "HEAD^") == DRAFT_HEAD and git(repo, "rev-parse", "HEAD") == os.environ["GITHUB_SHA"],
         "exact draft branch ancestry")
    need(set(git(repo, "diff", "--no-renames", "--name-only", DRAFT_HEAD, "HEAD").splitlines()) == DELTA,
         "finish-only changes")
    need(git(repo,"rev-parse",DRAFT_HEAD+"^{tree}")==DRAFT_TREE and git(repo,"rev-parse",DRAFT_HEAD+"^")==SOURCE and git(repo,"rev-parse",SOURCE+"^")==PRIOR and git(repo,"rev-parse",SOURCE+"^{tree}")==TREE, "exact immutable provenance")
    need(len(git(repo,"ls-tree","-r",SOURCE).splitlines())==7940,"exact product entry count")
    for rel,blob in DEPS.items():
        need(git(repo,"rev-parse","HEAD:"+H+rel)==blob and git(repo,"hash-object","--no-filters",str(repo/H/rel))==blob,"exact verification code "+rel)
    need(not git(repo, "status", "--porcelain", "--untracked-files=all"), "unclean finish checkout")
    info = json.loads(args.pins.read_bytes())
    assets = check_pins(info)
    before(info, assets, token)
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"], prefix="tq1610-finish-") as td:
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
            pins, exe_size, exe_sha = draft.validate_local(files, source, repo / H / "prior1603",
                assets["update.json"][2], False)
            need((exe_size, exe_sha) == (info["exe_size"], info["exe_sha"]) and
                 pins == {name: (size, sha) for name, (_, size, sha) in assets.items()}, "exact draft readback")
            print("TQ1610_INDEPENDENT_DRAFT_SIGNED_BYTES_OK", info["id"], exe_sha, flush=True)
            before(info, assets, token)
            publish_once(info, assets, token)
            check_public(info, assets, root, source, repo/H/"prior1603", token)
        finally:
            subprocess.run(["git", "-C", str(repo), "worktree", "remove", "--force", str(source)],
                           env=env, check=True)


if __name__ == "__main__":
    main()
