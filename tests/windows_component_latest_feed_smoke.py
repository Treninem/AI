"""Offline fixture for cumulative latest EXE offers. No signing or publication."""
import copy
import json
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "build"))
import windows_component_artifact as package
import windows_component_latest_feed as latest

def rejected(fn):
    try:
        fn()
    except (ValueError, OSError):
        return
    raise AssertionError("invalid input accepted")

def make_zip(path, app):
    with zipfile.ZipFile(path, "x") as z:
        z.writestr("AuroraFox.exe", app)
        z.writestr("core_runtime/engine/llama-server.exe", b"test engine")
        z.writestr("core_runtime/engine/aurorafox-core.gguf", b"test model")

def main():
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        target = root / "target.zip"
        make_zip(target, b"latest test app")
        for version in (4, 5):
            base = root / f"base{version}.zip"
            make_zip(base, f"source{version}".encode())
            package.build_component_artifact(base, target, root / str(version),
                base_version=f"1.5.0.{version}", target_version="1.5.0.99",
                base_commit=str(version) * 40, target_commit="9" * 40, component_feed=True)

        old = root / "4/component-feed.unsigned.json"
        anchor = root / "5/component-feed.unsigned.json"
        approved = json.loads(anchor.read_bytes())["descriptor"]["base_inventory_sha256"]
        def assemble(items, digest=approved):
            return latest.assemble("1.5.0.99", "9" * 40, digest, items, root / "5", "1.5.0.4")

        raw = assemble([anchor, old])
        out = json.loads(raw)
        assert raw == assemble([old, anchor])
        assert out["version"] == "1.5.0.99"
        assert out["windows_components"]["descriptor"]["base_version"] == "1.5.0.4"
        assert [x["descriptor"]["base_version"] for x in out["windows_component_variants"]] == ["1.5.0.5"]

        rejected(lambda: assemble([old]))
        rejected(lambda: assemble([anchor, old], "0" * 64))
        rejected(lambda: assemble([anchor, old, anchor]))
        rejected(lambda: assemble([anchor] * 17))
        variant = json.loads(old.read_bytes())
        altered = root / "altered.json"
        def check_altered(data):
            altered.write_text(json.dumps(data), encoding="utf-8")
            rejected(lambda: assemble([anchor, altered]))

        changed = copy.deepcopy(variant)
        new_rows = changed["descriptor"]["files"]
        next(row for row in new_rows if row["path"].endswith(".gguf"))["sha256"] = "b" * 64
        changed["descriptor"]["target_inventory_sha256"] = package._inventory_digest({r["path"].lower(): r for r in new_rows})
        check_altered(changed)
        changed = copy.deepcopy(variant)
        changed["asset"]["parts"][0]["sha256"] = "a" * 64
        check_altered(changed)

        older_limit = latest.MANIFEST_LIMIT
        latest.MANIFEST_LIMIT = len(raw) - 1
        assert old.stat().st_size <= latest.MANIFEST_LIMIT and anchor.stat().st_size <= latest.MANIFEST_LIMIT
        rejected(lambda: assemble([anchor, old]))
        latest.MANIFEST_LIMIT = older_limit

        chunk = root / "5" / (package.FEED_OVERLAY_NAME + ".chunk-000")
        content = bytearray(chunk.read_bytes())
        content[0] ^= 1
        chunk.write_bytes(content)
        rejected(lambda: assemble([anchor, old]))
    print("WINDOWS_LATEST_FEED_ASSEMBLER_OK direct=99 anchor=true deterministic=true model_rejected=true duplicate_rejected=true part_mismatch=true byte_limit=true")

if __name__ == "__main__":
    main()
