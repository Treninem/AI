from __future__ import annotations

import hashlib
import json
from pathlib import Path
import random
import struct
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "build"))
import windows_component_baseline as baseline


def synthetic_export(text: bytes) -> bytes:
    """PE-shaped nonexecutable fixture for Godot's PCK offset check."""
    head = bytearray(128)
    head[:2] = b"MZ"
    struct.pack_into("<I", head, 60, 64)
    head[64:68] = b"PE\0\0"
    struct.pack_into("<HH", head, 68, 0x8664, 1)
    head[88:91] = b"pck"
    payload = b"GDPC" + b"\0" * 12 + text
    struct.pack_into("<II", head, 104, len(payload), len(head))
    return bytes(head) + payload


class BaselineTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.base = self.root / "base"
        self.target = self.root / "target"
        self.proof = self.root / "baseline.json"
        self.out = self.root / "candidate"
        self.model = b"GGUF" + random.Random(45).randbytes(2 * 1024 * 1024)
        for stage, app in ((self.base, b"old"), (self.target, b"new")):
            engine = stage / baseline.ENGINE
            engine.mkdir(parents=True)
            (stage / baseline.APP).write_bytes(synthetic_export(app))
            (stage / baseline.RECOVERY).write_bytes(b"fixed recovery")
            (engine / baseline.MODEL).write_bytes(self.model)
            (engine / baseline.RUNTIME).write_bytes(b"fixed server")
            (engine / "llama.dll").write_bytes(b"fixed library")

    def freeze(self):
        return baseline.freeze(self.base, "1.5.0.4", "a" * 40, self.proof, ["llama.dll"])

    def delta(self, **kwargs):
        args = dict(stage=self.target, baseline=self.proof, base_version="1.5.0.4", base_commit="a" * 40,
                    version="1.5.0.5", commit="b" * 40, out=self.out)
        args.update(kwargs)
        return baseline.delta(**args)

    def test_frozen_baseline_is_small_and_model_excluded_from_feed(self):
        frozen = self.freeze()
        self.assertLess(self.proof.stat().st_size, 1000)
        self.assertEqual([row["path"] for row in frozen["files"]], [
            baseline.APP, f"{baseline.ENGINE}/{baseline.MODEL}", f"{baseline.ENGINE}/{baseline.RUNTIME}",
            f"{baseline.ENGINE}/llama.dll", baseline.RECOVERY,
        ])
        self.assertFalse(list(self.root.rglob("*.zip")))
        result = self.delta()
        feed = json.loads((self.out / "component-feed.unsigned.json").read_text())
        self.assertEqual(feed["base_files"], frozen["files"])
        self.assertEqual(feed["descriptor"], result)
        self.assertEqual(feed["asset"]["size"], result["overlay"]["size"])
        payload = self.out / baseline.artifact.FEED_OVERLAY_NAME
        self.assertEqual(payload.stat().st_size, result["overlay"]["size"])
        with zipfile.ZipFile(payload) as overlay:
            self.assertEqual(overlay.namelist(), [baseline.APP])
            self.assertEqual(overlay.read(baseline.APP), (self.target / baseline.APP).read_bytes())
        model = next(row for row in result["files"] if row["path"].endswith(".gguf"))
        self.assertEqual(model["sha256"], hashlib.sha256(self.model).hexdigest())
        print(f"BASELINE_FIXTURE inventory_bytes={self.proof.stat().st_size} "
              f"overlay_bytes={payload.stat().st_size} reused_model_bytes={len(self.model)} model_wire_bytes=0")

    def test_rejects_changed_model_runtime_recovery(self):
        self.freeze()
        for path in (f"{baseline.ENGINE}/{baseline.MODEL}", f"{baseline.ENGINE}/{baseline.RUNTIME}",
                     f"{baseline.ENGINE}/llama.dll", baseline.RECOVERY):
            with self.subTest(path=path):
                file = self.target / path
                old = file.read_bytes()
                file.write_bytes(old[:-1] + b"Z")
                with self.assertRaisesRegex(ValueError, "Core cohort changed.*direct full"):
                    self.delta()
                self.assertFalse(self.out.exists())
                file.write_bytes(old)

    def test_engine_scope_is_exact(self):
        with self.assertRaisesRegex(ValueError, "unknown Core engine entry"):
            baseline.freeze(self.base, "1.5.0.4", "a" * 40, self.proof, [])
        for bad in ["../dll", "a/b", "LLAMA-SERVER.EXE", "CON"]:
            with self.subTest(path=bad), self.assertRaises(ValueError):
                baseline.freeze(self.base, "1.5.0.4", "a" * 40, self.proof, [bad])
        self.freeze()
        (self.target / baseline.ENGINE / "extra.dll").write_bytes(b"not in base")
        with self.assertRaisesRegex(ValueError, "unknown Core engine entry"):
            self.delta()

    def test_fail_closed_on_external_or_broken_pck(self):
        self.freeze()
        sidecar = self.target / "extra.PCK"
        sidecar.write_bytes(b"sidecar")
        with self.assertRaisesRegex(ValueError, "external PCK"):
            self.delta()
        sidecar.unlink()
        (self.target / baseline.APP).write_bytes(b"not embedded")
        with self.assertRaisesRegex(ValueError, "not a PE executable"):
            self.delta()

    def test_baseline_identity_and_hash_mismatch(self):
        self.freeze()
        with self.assertRaisesRegex(ValueError, "different frozen baseline"):
            self.delta(base_commit="c" * 40)
        broken = json.loads(self.proof.read_text())
        broken["files"][1]["sha256"] = "d" * 64
        self.proof.write_text(json.dumps(broken))
        with self.assertRaisesRegex(ValueError, "inconsistent inventory"):
            self.delta()

    def test_reject_symlink_if_supported(self):
        self.freeze()
        helper = self.target / baseline.RECOVERY
        helper.unlink()
        try:
            helper.symlink_to(self.base / baseline.RECOVERY)
        except (OSError, NotImplementedError):
            self.skipTest("symlink creation unavailable")
        with self.assertRaisesRegex(ValueError, "not a regular staged file"):
            self.delta()


if __name__ == "__main__":
    unittest.main()
