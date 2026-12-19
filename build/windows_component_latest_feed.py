"""Assemble an unsigned, one-overlay latest feed from reviewed per-base builder outputs."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import zipfile

import windows_component_artifact as package

MANIFEST_LIMIT = 8 * 1024 * 1024
MAX_BASES = 16
ANCHOR = "1.5.0.5"
APP = "AuroraFox.exe"
HEX = re.compile(r"[0-9a-f]{64}")

def require(ok, message):
    if not ok:
        raise ValueError(message)

def version(value):
    require(isinstance(value, str) and package.VERSION.fullmatch(value), "invalid version")
    return tuple(map(int, value.split(".")))

def rows(value):
    require(isinstance(value, list) and 0 < len(value) <= package.MAX_FILES, "invalid inventory count")
    result = {}
    total = 0
    for row in value:
        require(isinstance(row, dict) and set(row) == {"path", "size", "sha256"}, "invalid inventory row")
        path, size, sha = row["path"], row["size"], row["sha256"]
        require(isinstance(path, str) and package._path(path) == path and len(path) <= 240 and path.lower() not in result, "invalid/colliding path")
        require(type(size) is int and 0 <= size <= package.MAX_FILE_BYTES and isinstance(sha, str) and HEX.fullmatch(sha), "invalid size or digest")
        total += size
        result[path.lower()] = row
    require(total <= package.MAX_TOTAL_BYTES, "inventory exceeded file-size budget")
    return result

def strict_object(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, "duplicate JSON key")
        result[key] = value
    return result

def read_variant(path):
    with path.open("rb") as f:
        data = f.read(MANIFEST_LIMIT + 1)
    require(0 < len(data) <= MANIFEST_LIMIT, "variant exceeds byte limit")
    return json.loads(data.decode("utf-8"), object_pairs_hook=strict_object)

def verify_asset(out, parts_dir, latest, target_app):
    url = package.FEED_ROOT + latest + "/" + package.FEED_OVERLAY_NAME
    require(set(out) == {"url", "size", "sha256", "parts"} and out["url"] == url, "non-canonical overlay")
    size, sha, parts = out["size"], out["sha256"], out["parts"]
    require(type(size) is int and 0 < size <= package.MAX_TOTAL_BYTES and isinstance(sha, str) and HEX.fullmatch(sha), "invalid overlay metadata")
    require(isinstance(parts, list) and 0 < len(parts) <= package.FEED_MAX_PARTS, "invalid chunk count")
    whole = hashlib.sha256()
    summed = 0
    for i, part in enumerate(parts):
        suffix = f".chunk-{i:03d}"
        name = package.FEED_OVERLAY_NAME + suffix
        require(isinstance(part, dict) and set(part) == {"name", "url", "size", "sha256"} and part["name"] == name and part["url"] == url + suffix, "invalid chunk URL or fields")
        n = part["size"]
        require(type(n) is int and 0 < n <= package.FEED_PART_BYTES and (i == len(parts) - 1 or n == package.FEED_PART_BYTES), "invalid chunk size/plan")
        p = parts_dir / name
        require(not p.is_symlink() and p.is_file() and p.stat().st_size == n, "chunk file must match manifest size")
        part_hash = hashlib.sha256()
        with p.open("rb") as f:
            while block := f.read(package.CHUNK):
                whole.update(block)
                part_hash.update(block)
        require(part_hash.hexdigest() == part["sha256"], "chunk digest mismatch")
        summed += n
    require(summed == size and whole.hexdigest() == sha, "overlay reassembly mismatch")
    archive = parts_dir / package.FEED_OVERLAY_NAME
    require(not archive.is_symlink() and archive.is_file() and package._describe_file(archive) == {"size": size, "sha256": sha}, "retained original overlay mismatch")
    with archive.open("rb") as handle:
        count = package._zip_preflight(handle)
        with zipfile.ZipFile(handle) as z:
            files = package._inspect(z, count)
            require(count == 1 and set(files) == {APP.lower()} and files[APP.lower()].filename == APP, "overlay must contain exactly the target EXE")
            length, digest = package._read_member(z, files[APP.lower()])
            require(length == target_app["size"] and digest == target_app["sha256"], "overlay EXE differs from target inventory")

def assemble(latest, commit, anchor_digest, inputs, parts_dir, legacy=None):
    target_version = version(latest)
    require(target_version > version(ANCHOR) and isinstance(commit, str) and package.COMMIT.fullmatch(commit), "latest must be after the anchor with a valid target commit")
    require(isinstance(anchor_digest, str) and HEX.fullmatch(anchor_digest), "require reviewed anchor inventory SHA-256")
    require(0 < len(inputs) <= MAX_BASES, "too many/few exact component bases")
    by_base = {}
    target = common_asset = None
    for path in inputs:
        feed = read_variant(path)
        require(isinstance(feed, dict) and set(feed) == {"descriptor", "asset", "base_files"}, "invalid variant fields")
        d, asset = feed["descriptor"], feed["asset"]
        require(isinstance(d, dict) and set(d) == {"schema", "base_version", "target_version", "target_commit", "base_inventory_sha256", "target_inventory_sha256", "files", "overlay"}
                and d["schema"] == package.SCHEMA and d["target_version"] == latest and d["target_commit"] == commit, "variant target mismatch")
        base = d["base_version"]
        require(version(base) < target_version and base not in by_base, "duplicate or invalid base")
        old, next_files = rows(feed["base_files"]), rows(d["files"])
        require(package._inventory_digest(old) == d["base_inventory_sha256"] and package._inventory_digest(next_files) == d["target_inventory_sha256"], "inventory digest mismatch")
        require(set(old) == set(next_files) and APP.lower() in old and old[APP.lower()]["path"] == APP,
                "variant cannot add/remove files or rename the installed EXE")
        require({k for k in old if old[k] != next_files[k]} == {APP.lower()}
                and next_files[APP.lower()]["path"] == APP and old[APP.lower()]["size"] > 0 and next_files[APP.lower()]["size"] > 0
                and old[APP.lower()]["sha256"] != next_files[APP.lower()]["sha256"], "only an exact changed EXE can be offered")
        require(isinstance(asset, dict) and d["overlay"] == {"sha256": asset.get("sha256"), "size": asset.get("size")}, "overlay metadata does not bind asset")
        if target is None:
            target, common_asset = next_files, asset
        else:
            require(target == next_files and common_asset == asset, "variants do not share one exact target/asset")
        by_base[base] = feed
    require(ANCHOR in by_base and by_base[ANCHOR]["descriptor"]["base_inventory_sha256"] == anchor_digest,
            "standing 1.5.0.5 anchor missing or differs from reviewed installation")
    require(legacy is None or legacy == "1.5.0.4" and legacy in by_base, "unknown or absent legacy reader base")
    payload = {"schema_version": 2, "version": latest, "channel": "stable", "mandatory": False}
    if legacy is not None:
        payload["windows_components"] = by_base.pop(legacy)
    payload["windows_component_variants"] = [by_base[b] for b in sorted(by_base, key=version)]
    raw = (json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True) + "\n").encode("utf-8")
    require(len(raw) <= MANIFEST_LIMIT, "latest manifest exceeds 8 MiB")
    verify_asset(common_asset, parts_dir, latest, target[APP.lower()])
    return raw

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--latest", required=True)
    parser.add_argument("--target-commit", required=True)
    parser.add_argument("--anchor-inventory-sha256", required=True)
    parser.add_argument("--legacy-base")
    parser.add_argument("--parts-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("variants", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        raw = assemble(args.latest, args.target_commit, args.anchor_inventory_sha256, args.variants, args.parts_dir, args.legacy_base)
        with args.output.open("xb") as f:
            f.write(raw)
    except (ValueError, OSError, zipfile.BadZipFile) as exc:
        parser.exit(2, f"Unsigned latest feed refused: {exc}\n")

if __name__ == "__main__":
    main()
