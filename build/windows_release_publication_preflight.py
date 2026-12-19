"""Read-only preflight for an unsigned Windows-only latest candidate (04 bridge and optional v2).

Inputs that say "reviewed" must be supplied independently of the candidate. A local
preflight does not certify GitHub objects, signatures, or native installation.
"""
import argparse
import hashlib
import json
from pathlib import Path
import tempfile
import zipfile

import windows_component_artifact as package
from windows_component_latest_feed import HEX, MANIFEST_LIMIT, read_variant, require, rows, strict_object, version
from windows_managed_release_plan import POLICY, plan_references

APP = "AuroraFox.exe"
SIDECARS = {"api/install_api.ps1", "computer/install_computer.ps1"}
LEGACY_FILES = {APP, "core_runtime/engine/llama-server.exe", "core_runtime/engine/aurorafox-core.gguf"}
BOOTSTRAP = "1.5.0.5"
BASE = "1.5.0.4"
# Keep the transfer bounded to the EXE cap plus ZIP container overhead.
OVERLAY_LIMIT = POLICY[APP] + 1024 * 1024
TOP_LEVEL = {"schema_version", "version", "channel", "mandatory", "windows_components"}

def _match_hex(value):
    return isinstance(value, str) and HEX.fullmatch(value) is not None

def _verify_chunks(asset, parts_dir, target, target_app):
    url = package.FEED_ROOT + target + "/" + package.FEED_OVERLAY_NAME
    require(isinstance(asset, dict) and set(asset) == {"url", "size", "sha256", "parts"} and asset["url"] == url,
            "non-canonical legacy overlay asset")
    size, digest, parts = asset["size"], asset["sha256"], asset["parts"]
    require(type(size) is int and 0 < size <= OVERLAY_LIMIT and _match_hex(digest), "invalid legacy overlay size or digest")
    require(isinstance(parts, list) and 0 < len(parts) <= package.FEED_MAX_PARTS, "invalid legacy part count")
    require(parts_dir.is_dir() and not parts_dir.is_symlink(), "invalid legacy chunk directory")
    total = 0
    whole = hashlib.sha256()
    names = []
    with tempfile.TemporaryFile() as archive:
        for i, part in enumerate(parts):
            suffix = f".chunk-{i:03d}"
            name = package.FEED_OVERLAY_NAME + suffix
            require(isinstance(part, dict) and set(part) == {"name", "url", "size", "sha256"}
                    and part["name"] == name and part["url"] == url + suffix, "invalid legacy part fields or URL")
            n = part["size"]
            require(type(n) is int and 0 < n <= package.FEED_PART_BYTES and (i == len(parts)-1 or n == package.FEED_PART_BYTES)
                    and total + n <= size and _match_hex(part["sha256"]), "invalid legacy part size or digest")
            f = parts_dir / name
            require(f.is_file() and not f.is_symlink() and f.stat().st_size == n, "legacy part missing, linked, or wrong size")
            got = 0
            current = hashlib.sha256()
            with f.open("rb") as stream:
                while data := stream.read(package.CHUNK):
                    got += len(data)
                    require(got <= n, "legacy part grew during inspection")
                    archive.write(data)
                    current.update(data)
                    whole.update(data)
            require(got == n and current.hexdigest() == part["sha256"], "legacy part content mismatch")
            total += n
            names.append(name)
        require(total == size and whole.hexdigest() == digest, "legacy overlay reassembly mismatch")
        archive.flush()
        archive.seek(0)
        count = package._zip_preflight(archive)
        with zipfile.ZipFile(archive) as z:
            files = package._inspect(z, count)
            require(count == 1 and set(files) == {APP.lower()} and files[APP.lower()].filename == APP,
                    "legacy overlay must contain exactly the target EXE")
            length, sha = package._read_member(z, files[APP.lower()])
            require(length == target_app["size"] and sha == target_app["sha256"], "legacy ZIP EXE differs from reviewed target")
    return names

def check(manifest_path, parts_dir, source, base_inventory_sha256, target_exe_sha256,
          managed_stage=None, reviewed_catalog=None, reviewed_04_sidecars=None):
    raw = _manifest_bytes(manifest_path)
    info = json.loads(raw.decode("utf-8"), object_pairs_hook=strict_object)
    require(isinstance(info, dict) and set(info) in (TOP_LEVEL, TOP_LEVEL | {"windows_managed"}),
            "unsupported top-level fields; never offer generic assets to old Windows or Android")
    require(type(info["schema_version"]) is int and info["schema_version"] == 2 and info["channel"] == "stable"
            and info["mandatory"] is False, "legacy schema/channel or optionality changed")
    target = info["version"]
    require(version(target) >= version(BOOTSTRAP) and isinstance(source, str) and package.COMMIT.fullmatch(source),
            "invalid target or reviewed source")
    require(_match_hex(base_inventory_sha256) and _match_hex(target_exe_sha256), "reviewed base and exported EXE SHA-256 required")
    fed = info["windows_components"]
    require(isinstance(fed, dict) and set(fed) == {"descriptor", "asset", "base_files"}, "invalid stock 04 recipe shape")
    d = fed["descriptor"]
    require(isinstance(d, dict) and set(d) == {"schema", "base_version", "target_version", "target_commit",
            "base_inventory_sha256", "target_inventory_sha256", "files", "overlay"}
            and d["schema"] == package.SCHEMA and d["base_version"] == BASE
            and d["target_version"] == target and d["target_commit"] == source, "stock 04 descriptor/version/source mismatch")
    old, new = rows(fed["base_files"]), rows(d["files"])
    require({r["path"] for r in old.values()} == {r["path"] for r in new.values()} == LEGACY_FILES,
            "legacy 04 inventory must be exact EXE, engine and model")
    require(package._inventory_digest(old) == d["base_inventory_sha256"] == base_inventory_sha256
            and package._inventory_digest(new) == d["target_inventory_sha256"], "legacy base/target inventory digest mismatch")
    current, wanted = old[APP.lower()], new[APP.lower()]
    require({k for k in old if old[k] != new[k]} == {APP.lower()} and current["sha256"] != wanted["sha256"]
            and 0 < wanted["size"] <= POLICY[APP] and wanted["sha256"] == target_exe_sha256,
            "legacy 04 can receive only the exact reviewed changed EXE")
    asset = fed["asset"]
    require(isinstance(asset, dict) and d["overlay"] == {"sha256": asset.get("sha256"), "size": asset.get("size")},
            "descriptor does not bind legacy overlay")
    # Cross-check before reconstructing transfer to avoid heavy work on invalid v2.
    managed = info.get("windows_managed")
    managed_stats = {"retained_blobs": 0, "new_blobs": 0}
    if "windows_managed" in info:
        require(version(target) > version(BOOTSTRAP) and isinstance(managed, dict),
                "1.5.0.5 bootstrap must not offer a v2 target")
        require(all(p is not None for p in (managed_stage, reviewed_catalog, reviewed_04_sidecars)),
                "v2 needs independent reviewed historical and Golden 04 sidecar inputs")
        catalog = read_variant(reviewed_catalog)
        sidecars = read_variant(reviewed_04_sidecars)
        planned = plan_references(target, source, managed_stage, catalog, minimum=BOOTSTRAP)
        require(_canonical(managed) == _canonical(planned["manifest"]["windows_managed"]), "managed metadata differs from exact stage/catalog plan")
        managed_rows = {r["path"]: {"sha256": r["sha256"], "size": r["size"]} for r in managed["managed_files"]}
        require(managed_rows[APP] == {"sha256": wanted["sha256"], "size": wanted["size"]},
                "legacy and v2 do not install the same EXE")
        require(_canonical(sidecars) == _canonical({p: managed_rows[p] for p in SIDECARS}),
                "direct 04 bridge would leave incompatible managed sidecars in place")
        managed_stats = {"retained_blobs": len(planned["retain"]), "new_blobs": len(planned["upload"])}
    else:
        require(all(p is None for p in (managed_stage, reviewed_catalog, reviewed_04_sidecars)), "unused v2 proof inputs")
    names = _verify_chunks(asset, parts_dir, target, wanted)
    require(_manifest_bytes(manifest_path) == raw, "manifest changed during preflight")
    return {"ok": True, "source": source, "version": target, "manifest_sha256": hashlib.sha256(raw).hexdigest(),
            "legacy_only_exe": True, "legacy_target_sha256": target_exe_sha256, "overlay_bytes": asset["size"],
            "legacy_chunks": names, "model_payload_bytes": 0, "older_platforms": "no_new_generic_package",
            "managed_v2_present": managed is not None, **managed_stats,
            "signature_checked": False, "published": False}

def _canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)

def _manifest_bytes(path):
    require(path.is_file() and not path.is_symlink(), "manifest must be a regular local file")
    with path.open("rb") as f:
        data = f.read(MANIFEST_LIMIT + 1)
    require(0 < len(data) <= MANIFEST_LIMIT, "manifest moved or is oversized")
    return data

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--legacy-chunks", type=Path, required=True)
    parser.add_argument("--source", required=True)
    parser.add_argument("--base04-inventory-sha256", required=True)
    parser.add_argument("--target-exe-sha256", required=True)
    parser.add_argument("--managed-stage", type=Path)
    parser.add_argument("--reviewed-catalog", type=Path)
    parser.add_argument("--reviewed-04-sidecars", type=Path)
    args = parser.parse_args()
    try:
        result = check(args.manifest, args.legacy_chunks, args.source, args.base04_inventory_sha256,
                       args.target_exe_sha256, args.managed_stage, args.reviewed_catalog, args.reviewed_04_sidecars)
    except (ValueError, KeyError, TypeError, OSError, zipfile.BadZipFile) as exc:
        parser.exit(2, f"Unsigned Windows latest refused: {exc}\n")
    print(json.dumps(result, sort_keys=True))

if __name__ == "__main__":
    main()
