"""Owner-authorized draft only; independently verify exact signed component assets.
No publishing PATCH, tag creation/deletion, secret signing access, or product edits.
"""
import argparse
import copy
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile

import manifest_preflight as meta
import prepare

REPO = "Treninem/AI"
FINAL_TAG = "v1.6.0.3"
TAG = "v1.6.0.3-compact-candidate"
PRIOR = "v1.6.0.2"
BRANCH = "refs/heads/work/trenvoq-v1603-compact-qualification"
SOURCE = "5b0aefae4ec635cca6d7c5542046199c1a3d4387"
SOURCE_TREE = "4440e9ea6bae3b70c8b28c3bd7d180980ba55656"
API = "https://api.github.com/repos/" + REPO
UPLOAD = "https://uploads.github.com/repos/" + REPO
FEED = "https://github.com/" + REPO + "/releases/"
ASSETS = ("update.json", "update.sig", meta.ZIP, meta.ZIP + ".chunk-000")
TITLE = "TRENVOQ AI 1.6.0.3 (Windows, компактный интерфейс)"
BODY = """Обновление TRENVOQ AI 1.6.0.3 для Windows.

Исправлены управление обновлениями приложения и отдельные элементы интерфейса. Ручное обновление получает приоритет над новым фоновым циклом; автоматическое ожидает свободного состояния. Обновлены видимые названия TRENVOQ AI и отображение управления мутациями. Уменьшены компактные кнопки настроек и смягчены их контуры. Это исправления ветки 1.6; локальная модель, движок и экспериментальные функции версии 2.0 не менялись.

В настройках нажмите «Проверить обновления сейчас», затем «Обновить». Подписанное компонентное обновление поддерживает исходные версии 1.5.1.0–1.5.1.5 и 1.6.0.0–1.6.0.2 при совпадении исходных файлов. Модель повторно не загружается. Для чистой установки используйте полный установщик [1.6.0.0](https://github.com/Treninem/AI/releases/tag/v1.6.0.0) по инструкции на его странице, затем обновите приложение через настройки. Отдельный полный установщик 1.6.0.3 не входит в этот выпуск. Android, Linux, физический микрофон, компьютер владельца и работа при 4 ГБ ОЗУ не проверялись.
"""


def need(ok, message):
    if not ok:
        raise ValueError(message)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def api(method, url, token, data=None, content_type="application/json", missing=False):
    u = urllib.parse.urlsplit(url)
    need(u.scheme == "https" and u.hostname in ("api.github.com", "uploads.github.com")
         and not u.username and not u.password and u.port in (None, 443)
         and u.path.startswith("/repos/" + REPO + "/"), "API destination")
    need(method in ("GET", "POST"), "draft stage cannot publish or change public state")
    if isinstance(data, dict):
        data = json.dumps(data, ensure_ascii=False).encode("utf-8")
    headers = {"Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
               "User-Agent": "TRENVOQ-draft-only", "Content-Type": content_type}
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(url, method=method, headers=headers, data=data)
    try:
        with urllib.request.build_opener(NoRedirect()).open(req, timeout=300) as response:
            return json.load(response)
    except urllib.error.HTTPError as ex:
        if missing and ex.code == 404:
            return None
        raise RuntimeError(f"GitHub {method} HTTP {ex.code}; inspect exact existing draft before retry") from None
    except (urllib.error.URLError, TimeoutError):
        raise RuntimeError(f"GitHub {method} outcome unconfirmed; inspect existing draft before retry") from None


def validate_local(root, source, prior, expected_manifest, make_chunk):
    need(re.fullmatch(r"[a-f0-9]{40}", SOURCE) and SOURCE != meta.PRIOR and re.fullmatch(r"[a-f0-9]{40}", SOURCE_TREE), "unbound product pins")
    need(meta.SOURCE == SOURCE and prepare.SOURCE_TREE == SOURCE_TREE, "exact source constants")
    old = meta.read_prior(prior)
    mpath, sig, overlay, chunk = (root / n for n in ASSETS)
    for path in (mpath, sig, overlay):
        need(path.is_file() and not path.is_symlink(), "missing or linked asset")
    key = source / "update/release_public.pub"
    need(key.is_file() and not key.is_symlink() and prepare.measure(key)[1] == meta.KEY_SHA, "public key identity")
    need(prepare.measure(mpath)[1] == expected_manifest and sig.stat().st_size == 512, "same-job signed manifest")
    env = {k: v for k, v in os.environ.items() if k not in ("GH_TOKEN", "UPDATE_KEY_B64")}
    head = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], env=env).decode().strip()
    tree = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD^{tree}"], env=env).decode().strip()
    need((head, tree) == (SOURCE, SOURCE_TREE), "exact signed source and tree")
    subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(key),
                    "-signature", str(sig), str(mpath)], env=env, check=True)
    with zipfile.ZipFile(overlay) as z:
        exe_size, exe_sha = prepare.measure_member(z)
    size, sha = prepare.measure(overlay)
    need(0 < size <= 64 << 20, "one chunk bound")
    manifest = json.loads(mpath.read_bytes())
    need(manifest == meta.manifest(old, exe_sha, exe_size, sha, size), "exact signed manifest reconstruction")
    records = [manifest["windows_components"]] + manifest["windows_component_variants"]
    need(len(records) == 9 and all(r["descriptor"]["target_commit"] == SOURCE and
         r["descriptor"]["target_version"] == "1.6.0.3" and r["descriptor"]["files"][1:] == r["base_files"][1:]
         for r in records), "current target and unchanged engines")
    if make_chunk:
        need(not chunk.exists(), "chunk collision")
        with overlay.open("rb") as f, chunk.open("xb") as g:
            shutil.copyfileobj(f, g, 1 << 20)
    need(chunk.is_file() and not chunk.is_symlink() and prepare.measure(chunk) == (size, sha), "exact chunk bytes")
    pins = {name: prepare.measure(root / name) for name in ASSETS}
    return pins, exe_size, exe_sha


def alias_for(a, name):
    url = urllib.parse.urlsplit(a["browser_download_url"])
    need(url.scheme == "https" and url.netloc == "github.com" and not url.query and not url.fragment,
         "draft asset browser address origin")
    prefix = "/" + REPO + "/releases/download/"
    need(url.path.startswith(prefix), "draft asset browser address scope")
    parts = url.path[len(prefix):].split("/")
    need(len(parts) == 2 and parts[1] == name, "draft asset browser address member")
    alias = parts[0]
    # M3910's failure: authenticated draft assets use an untagged alias,
    # even while release.tag_name is the intended future stable tag.
    need(alias == TAG or re.fullmatch(r"untagged-[a-f0-9]+", alias) is not None, "draft browser alias")
    return alias


def check_draft(r, pins, rid=None):
    need(type(r.get("id")) is int and (rid is None or rid == r["id"]) and
         r.get("tag_name") == TAG and r.get("target_commitish") == SOURCE and
         r.get("draft") is True and r.get("prerelease") is False and
         r.get("name") == TITLE and r.get("body") == BODY, "draft identity and release notes")
    assets = r.get("assets")
    need(type(assets) is list and len(assets) == len(pins) and
         {a.get("name") for a in assets} == set(pins), "exact draft asset set")
    result, aliases = {}, set()
    for a in assets:
        name = a["name"]
        size, sha = pins[name]
        need(type(a.get("id")) is int and a.get("state") == "uploaded" and
             a.get("size") == size and a.get("digest") == "sha256:" + sha and
             a.get("url") == API + "/releases/assets/" + str(a["id"]), "draft asset identity " + name)
        aliases.add(alias_for(a, name))
        result[name] = (a["id"], size, sha)
    need(len(aliases) == 1 and len({x[0] for x in result.values()}) == len(result), "distinct assets and common alias")
    return next(iter(aliases)), result


def stream_asset(response, dest, size, sha):
    total = 0
    digest = hashlib.sha256()
    with response as f, dest.open("xb") as out:
        while b := f.read(1 << 20):
            total += len(b)
            need(total <= size, "oversized draft asset")
            digest.update(b)
            out.write(b)
    need((total, digest.hexdigest()) == (size, sha), "authenticated downloaded bytes mismatch " + dest.name)


def safe_open(url):
    u = urllib.parse.urlsplit(url)
    need(u.scheme == "https" and u.hostname in ("github.com", "release-assets.githubusercontent.com",
         "objects.githubusercontent.com", "raw.githubusercontent.com") and not u.username and not u.password
         and u.port in (None, 443), "draft redirect origin")
    # Never carry the token to redirected asset hosts.
    req = urllib.request.Request(url, headers={"User-Agent": "TRENVOQ-draft-only", "Cache-Control": "no-cache"})
    return urllib.request.build_opener(NoRedirect()).open(req, timeout=120)


def download(name, dest, pin, token):
    aid, size, sha = pin
    req = urllib.request.Request(API + "/releases/assets/" + str(aid), headers={
        "User-Agent": "TRENVOQ-draft-only", "X-GitHub-Api-Version": "2022-11-28",
        "Accept": "application/octet-stream", "Authorization": "Bearer " + token})
    try:
        try:
            resp = urllib.request.build_opener(NoRedirect()).open(req, timeout=120)
        except urllib.error.HTTPError as ex:
            if ex.code not in (301, 302, 303, 307, 308):
                raise RuntimeError("draft download HTTP " + str(ex.code)) from None
            url = ex.headers["Location"]
            for _ in range(5):
                try:
                    resp = safe_open(url)
                    break
                except urllib.error.HTTPError as redirect:
                    if redirect.code not in (301, 302, 303, 307, 308):
                        raise RuntimeError("redirect asset HTTP " + str(redirect.code)) from None
                    url = redirect.headers["Location"]
            else:
                raise RuntimeError("too many asset redirects")
        stream_asset(resp, dest, size, sha)
    except (urllib.error.URLError, TimeoutError):
        raise RuntimeError("draft download unconfirmed; inspect exact draft, do not create again") from None
    print("TQ1603_DRAFT_DOWNLOADED_BYTES_OK", name, flush=True)


def check_prior(token):
    old = api("GET", API + "/releases/latest", token)
    need(old.get("tag_name") == PRIOR and old.get("draft") is False and
         old.get("target_commitish") == meta.PRIOR and old.get("id") == 506698783,
         "prior latest changed")
    tag = api("GET", API + "/git/ref/tags/" + PRIOR, token)["object"]
    need(tag.get("type") == "commit" and tag.get("sha") == meta.PRIOR, "prior tag changed")
    for tag_name in (TAG, FINAL_TAG):
        need(api("GET", API + "/git/ref/tags/" + tag_name, token, missing=True) is None, "target tag already exists")
    archived = api("GET", API + "/releases/506828376", token)
    need(archived.get("draft") is True and archived.get("target_commitish") == "dec443db76b971a637fd38e5ebd50c351237796b" and archived.get("tag_name") == FINAL_TAG, "old private draft changed")
    need(api("GET", API + "/releases/tags/" + TAG, token, missing=True) is None, "public target release exists")


def create_draft(offer, source, prior, expected_manifest, token):
    pins, exe_size, exe_sha = validate_local(offer, source, prior, expected_manifest, True)
    print("TQ1603_SAME_JOB_SIGNED_ASSETS_OK", json.dumps({
        "source": SOURCE, "tree": SOURCE_TREE, "exe_size": exe_size, "exe_sha": exe_sha,
        "manifest_sha": expected_manifest, "pins": pins}, separators=(",", ":")), flush=True)
    check_prior(token)
    for page in range(1, 21):
        releases = api("GET", API + "/releases?per_page=100&page=" + str(page), token)
        need(not any(r.get("tag_name") == TAG for r in releases), "target draft already exists; inspect, do not repeat")
        if len(releases) < 100:
            break
    else:
        raise ValueError("release listing exceeded bounded pagination")
    r = api("POST", API + "/releases", token, {"tag_name": TAG, "target_commitish": SOURCE,
        "name": TITLE, "body": BODY, "draft": True, "prerelease": False})
    need(r.get("draft") is True and r.get("tag_name") == TAG and r.get("target_commitish") == SOURCE
         and r.get("prerelease") is False and type(r.get("id")) is int and not r.get("assets"), "new draft identity")
    rid = r["id"]
    print("TQ1603_DRAFT_CREATED", rid, flush=True)
    for name in ASSETS:
        path = offer / name
        need(prepare.measure(path) == pins[name], "asset changed before upload")
        asset = api("POST", UPLOAD + f"/releases/{rid}/assets?" + urllib.parse.urlencode({"name": name}),
                    token, path.read_bytes(), "application/octet-stream")
        need(asset.get("name") == name and asset.get("size") == pins[name][0] and
             asset.get("digest") == "sha256:" + pins[name][1] and asset.get("state") == "uploaded",
             "draft upload receipt mismatch")
        print("TQ1603_DRAFT_ASSET_UPLOADED", name, asset.get("id"), pins[name][0], pins[name][1], flush=True)
    alias, asset_pins = check_draft(api("GET", API + f"/releases/{rid}", token), pins, rid)
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"], prefix="tq1603-draft-readback-") as directory:
        root = pathlib.Path(directory)
        for name in ASSETS:
            download(name, root / name, asset_pins[name], token)
        observed, observed_size, observed_sha = validate_local(root, source, prior, expected_manifest, False)
        need((observed, observed_size, observed_sha) == (pins, exe_size, exe_sha),
             "draft readback independently reconstructed signed manifest")
    # GET /releases/tags normally does not see a draft. Use authenticated RID
    # readback for the draft, and unauthenticated latest/tag before health check.
    check_prior(token)
    need(check_draft(api("GET", API + f"/releases/{rid}", token), pins, rid) == (alias, asset_pins),
         "draft identity changed during readback")
    print("TQ1603_SIGNED_DRAFT_VERIFIED_NO_PUBLICATION", json.dumps({
        "id": rid, "alias": alias, "source": SOURCE, "tree": SOURCE_TREE,
        "exe_size": exe_size, "exe_sha": exe_sha, "assets": asset_pins}, separators=(",", ":")), flush=True)


def selftest():
    pins = {name: (1024 + i, str(i + 1) * 64) for i, name in enumerate(ASSETS)}
    def fixture(alias):
        return {"id": 123, "tag_name": TAG, "target_commitish": SOURCE, "draft": True,
                "prerelease": False, "name": TITLE, "body": BODY,
                "assets": [{"id": i + 1, "name": n, "state": "uploaded", "size": size,
                    "digest": "sha256:" + sha, "url": API + "/releases/assets/" + str(i + 1),
                    "browser_download_url": FEED + "download/" + alias + "/" + n}
                    for i, (n, (size, sha)) in enumerate(pins.items())]}
    for alias in (TAG, "untagged-415f88377ffaaa3d7018"):
        a, pp = check_draft(fixture(alias), pins, 123)
        assert a == alias and len(pp) == 4
    mutations = (
        lambda r: r.update(draft=False), lambda r: r.update(target_commitish=meta.PRIOR),
        lambda r: r.update(tag_name=PRIOR), lambda r: r.update(body="different"),
        lambda r: r["assets"].pop(), lambda r: r["assets"][0].update(state="new"),
        lambda r: r["assets"][0].update(digest="sha256:" + "0" * 64),
        lambda r: r["assets"][0].update(size=999), lambda r: r["assets"][0].update(id=2),
        lambda r: r["assets"][0].update(url="https://evil.example/asset"),
        lambda r: r["assets"][0].update(browser_download_url="https://evil.example/asset"),
        lambda r: r["assets"][0].update(browser_download_url=FEED + "download/" + TAG + "/" + ASSETS[0]),
        lambda r: r["assets"][0].update(browser_download_url=FEED + "download/" + PRIOR + "/" + ASSETS[0]),
    )
    for mutate in mutations:
        r = fixture("untagged-415f88377ffaaa3d7018")
        mutate(r)
        try:
            check_draft(r, pins, 123)
        except ValueError:
            pass
        else:
            raise AssertionError("invalid draft fixture accepted")
    print("TQ1603_DRAFT_ALIAS_IDENTITY_PREFLIGHT_OK cases=" + str(2 + len(mutations)), flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--selftest", action="store_true")
    parser.add_argument("offer", nargs="?", type=pathlib.Path)
    parser.add_argument("source", nargs="?", type=pathlib.Path)
    parser.add_argument("prior", nargs="?", type=pathlib.Path)
    args = parser.parse_args()
    if args.selftest:
        need(not args.offer and not args.source and not args.prior, "selftest only")
        selftest()
        return
    need(os.name == "nt" and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted" and
         os.environ.get("GITHUB_REPOSITORY") == REPO and os.environ.get("GITHUB_EVENT_NAME") == "push" and
         os.environ.get("GITHUB_REF") == BRANCH, "exact draft job guard")
    need(not os.environ.get("UPDATE_KEY_B64") and bool(os.environ.get("GH_TOKEN")), "scoped draft token")
    token = os.environ.pop("GH_TOKEN")
    root = pathlib.Path(os.environ["RUNNER_TEMP"]).resolve()
    need(args.offer and args.source and args.prior and args.offer.resolve().is_relative_to(root) and
         args.offer.name == "closed-offer" and args.source.resolve().is_relative_to(root), "owned job scope")
    expected = os.environ.get("TQ_UNSIGNED_MANIFEST_SHA", "")
    need(re.fullmatch(r"[a-f0-9]{64}", expected), "signed manifest same-job pin")
    create_draft(args.offer, args.source, args.prior, expected, token)


if __name__ == "__main__":
    main()
