from __future__ import annotations

import hashlib
import importlib.util
import json
from pathlib import Path
import random
import stat
import struct
import tempfile
import unittest
from unittest import mock
import warnings
import zipfile

SPEC = importlib.util.spec_from_file_location(
    "component_artifact", Path(__file__).resolve().parents[1] / "build/windows_component_artifact.py"
)
c = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(c)


class WindowsComponentArtifactTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.base = self.root / "base.zip"
        self.target = self.root / "target.zip"
        self.out = self.root / "output"

    def write(self, path, members, method=zipfile.ZIP_STORED):
        with zipfile.ZipFile(path, "w", compression=method) as archive:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                for name, blob in members:
                    archive.writestr(name, blob)

    def build(self, dest=None, **kwargs):
        options = dict(base_version="1.5.0.4", target_version="1.5.0.5",
                       base_commit="a" * 40, target_commit="b" * 40)
        options.update(kwargs)
        return c.build_component_artifact(self.base, self.target, dest or self.out, **options)

    def rejects(self, pattern):
        with self.assertRaisesRegex(c.ArtifactError, pattern):
            self.build()
        self.assertFalse(self.out.exists())
        self.assertFalse(list(self.root.glob(".component-*")))

    def test_unchanged_model_only_application_sent_and_determinism(self):
        model = random.Random(45).randbytes(2 * 1024 * 1024)
        old_exe, new_exe = b"fixture binary v4", b"fixture binary v5"
        self.write(self.base, [("models/", b""), ("models/core.gguf", model), ("TRENVOQ.exe", old_exe)])
        self.write(self.target, [("TRENVOQ.exe", new_exe), ("models/core.gguf", model)])
        first = self.build()
        payload = self.out / "overlay.zip"
        self.assertEqual(payload.stat().st_size, first["overlay"]["size"])
        self.assertEqual(hashlib.sha256(payload.read_bytes()).hexdigest(), first["overlay"]["sha256"])
        self.assertLess(payload.stat().st_size, 512)
        self.assertEqual(first["target_commit"], "b" * 40)
        self.assertEqual(len(first), 8)
        self.assertEqual(json.loads((self.out / "descriptor.unsigned.json").read_text()), first)
        self.assertEqual([r["path"] for r in first["files"]], ["models/core.gguf", "TRENVOQ.exe"])
        canonical = (
            "trenvoq.windows.inventory.v1\n"
            f"models/core.gguf\t{len(model)}\t{hashlib.sha256(model).hexdigest()}\n"
            f"TRENVOQ.exe\t{len(new_exe)}\t{hashlib.sha256(new_exe).hexdigest()}\n"
        ).encode()
        self.assertEqual(first["target_inventory_sha256"], hashlib.sha256(canonical).hexdigest())
        with zipfile.ZipFile(payload) as archive:
            self.assertEqual(archive.namelist(), ["TRENVOQ.exe"])
            self.assertEqual(archive.read("TRENVOQ.exe"), new_exe)
        self.write(self.target, [("models/core.gguf", model), ("TRENVOQ.exe", new_exe)], zipfile.ZIP_DEFLATED)
        second = self.root / "again"
        self.assertEqual(first, self.build(second))
        self.assertEqual(payload.read_bytes(), (second / "overlay.zip").read_bytes())
        print(f"COMPONENT_FIXTURE full_staged_bytes={self.target.stat().st_size} "
              f"overlay_bytes={payload.stat().st_size} "
              f"unchanged_model_bytes={len(model)} overlay_model_bytes=0")

    def test_unsigned_feed_has_exact_transport_and_canonical_base(self):
        model = random.Random(92).randbytes(8192)
        app = b"updated application only"
        self.write(self.base, [("TRENVOQ.exe", b"old"), ("models/core.gguf", model)])
        self.write(self.target, [("models/core.gguf", model), ("TRENVOQ.exe", app)])
        descriptor = self.build(component_feed=True)
        filename = "TRENVOQ-AI-Windows-components.zip"
        url = "https://github.com/Treninem/AI/releases/download/v1.5.0.5/" + filename
        root = json.loads((self.out / "component-feed.unsigned.json").read_text())
        self.assertEqual(set(root), {"descriptor", "asset", "base_files"})
        self.assertEqual(root["descriptor"], descriptor)
        self.assertEqual(root["asset"]["url"], url)
        self.assertEqual(root["asset"]["sha256"], descriptor["overlay"]["sha256"])
        self.assertEqual(root["asset"]["size"], descriptor["overlay"]["size"])
        self.assertEqual([row["path"] for row in root["base_files"]], ["models/core.gguf", "TRENVOQ.exe"])
        old_map = {row["path"].lower(): row for row in root["base_files"]}
        self.assertEqual(root["descriptor"]["base_inventory_sha256"], c._inventory_digest(old_map))
        self.assertEqual(old_map["trenvoq.exe"]["sha256"], hashlib.sha256(b"old").hexdigest())
        self.assertEqual(c.FEED_PART_BYTES, 64 * 1024 * 1024)
        self.assertEqual(len(root["asset"]["parts"]), 1)
        part = root["asset"]["parts"][0]
        self.assertEqual(part["name"], filename + ".chunk-000")
        self.assertEqual(part["url"], url + ".chunk-000")
        overlay = (self.out / filename).read_bytes()
        self.assertEqual(part["size"], len(overlay))
        self.assertEqual((self.out / part["name"]).read_bytes(), overlay)
        self.assertEqual(part["sha256"], hashlib.sha256(overlay).hexdigest())
        with zipfile.ZipFile(self.out / filename) as archive:
            self.assertEqual(archive.namelist(), ["TRENVOQ.exe"])
            self.assertEqual(archive.read("TRENVOQ.exe"), app)

    def test_feed_multipart_reassembles_exact_overlay_and_is_deterministic(self):
        data = random.Random(32).randbytes(2048)
        self.write(self.base, [("app.exe", b"old"), ("support.dat", b"same")])
        self.write(self.target, [("support.dat", b"same"), ("app.exe", data)])
        other = self.root / "other"
        with mock.patch.object(c, "FEED_PART_BYTES", 256):
            self.build(component_feed=True)
            self.write(self.base, [("support.dat", b"same"), ("app.exe", b"old")])
            self.write(self.target, [("app.exe", data), ("support.dat", b"same")])
            self.build(other, component_feed=True)
        for file in self.out.iterdir():
            self.assertEqual(file.read_bytes(), (other / file.name).read_bytes())
        asset = json.loads((self.out / "component-feed.unsigned.json").read_text())["asset"]
        self.assertGreater(len(asset["parts"]), 2)
        rebuilt = bytearray()
        for i, part in enumerate(asset["parts"]):
            self.assertEqual(part["name"], f"{c.FEED_OVERLAY_NAME}.chunk-{i:03d}")
            self.assertEqual(part["url"], f"{asset['url']}.chunk-{i:03d}")
            data = (self.out / part["name"]).read_bytes()
            self.assertEqual(part["sha256"], hashlib.sha256(data).hexdigest())
            self.assertEqual(part["size"], len(data))
            self.assertTrue(0 < len(data) <= 256)
            rebuilt += data
        self.assertEqual(bytes(rebuilt), (self.out / c.FEED_OVERLAY_NAME).read_bytes())
        self.assertEqual(asset["size"], len(rebuilt))
        self.assertEqual(asset["sha256"], hashlib.sha256(rebuilt).hexdigest())

    def test_feed_failure_does_not_publish_partial_output(self):
        self.write(self.base, [("app.exe", b"old")])
        self.write(self.target, [("app.exe", b"new")])
        with mock.patch.object(c, "FEED_PART_BYTES", 8), mock.patch.object(c, "FEED_MAX_PARTS", 1):
            with self.assertRaisesRegex(c.ArtifactError, "too many"):
                self.build(component_feed=True)
        self.assertFalse(self.out.exists())
        self.assertFalse(list(self.root.glob(".component-*")))

    def test_regular_additions_and_deletions(self):
        self.write(self.base, [("config.ini", b"old"), ("remove.dat", b"gone")])
        self.write(self.target, [("config.ini", b"changed"), ("data/add.dat", b"new")])
        result = self.build()
        self.assertEqual([row["path"] for row in result["files"]], ["config.ini", "data/add.dat"])
        with zipfile.ZipFile(self.out / "overlay.zip") as archive:
            self.assertEqual(archive.namelist(), ["config.ini", "data/add.dat"])

    def test_unsafe_paths_and_collisions(self):
        self.write(self.base, [("TRENVOQ.exe", b"old")])
        bad = [
            ["../x"], ["/absolute"], ["C:/z"], ["D/a:ads"], ["CON.log"],
            ["p/NUL.txt"], ["name."], [".hidden"], ["a/../b"], ["Windows File"],
            ["имя"], ["a" * 121], ["a", "a"], ["A", "a"], ["P/x", "p/y"],
            ["p", "p/q"], ["P/", "p/x"], ["p", "p/"],
        ]
        for names in bad:
            with self.subTest(names=names):
                self.write(self.target, [(name, b"" if name.endswith("/") else b"data") for name in names])
                self.rejects("path|colliding|conflict")

    def test_raw_backslash_rejected_even_when_zipfile_normalizes_windows_paths(self):
        self.write(self.base, [("TRENVOQ.exe", b"old")])
        # ZipInfo normalizes a Windows path when writing. Encode the raw bytes
        # into both ZIP headers, without changing their declared length.
        self.write(self.target, [("nested@x", b"data")])
        raw = self.target.read_bytes()
        self.assertEqual(raw.count(b"nested@x"), 2)
        self.target.write_bytes(raw.replace(b"nested@x", b"nested\\x"))
        self.rejects("path|normalization")
        # Exercise CPython's Windows filename normalization on Linux as well.
        with mock.patch.object(zipfile.os, "sep", "\\"):
            self.rejects("normalization")

    def test_links_reparse_and_unknown_compression(self):
        self.write(self.base, [("TRENVOQ.exe", b"old")])
        for attributes in ((stat.S_IFLNK | 0o777) << 16, 0x400, stat.S_IFCHR << 16):
            info = zipfile.ZipInfo("bad.dat")
            info.create_system = 3
            info.external_attr = attributes
            self.write(self.target, [(info, b"data")])
            self.rejects("unsupported ZIP member")
        self.write(self.target, [("app.exe", b"new")], zipfile.ZIP_BZIP2)
        self.rejects("unsupported ZIP member")

    def test_corrupt_crc_truncated_entry_and_nul_name(self):
        self.write(self.base, [("app.exe", b"old")])
        self.write(self.target, [("app.exe", b"CORRUPT-ME")])
        data = self.target.read_bytes()
        self.target.write_bytes(data.replace(b"CORRUPT-ME", b"XORRUPT-ME"))
        self.rejects("CRC")
        self.target.write_bytes(data[:-12])
        self.rejects("end record|invalid staged ZIP")
        self.target.write_bytes(data.replace(b"app.exe", b"app\x00exe"))
        self.rejects("name normalization")

    def test_conflicting_local_header_and_trailing_data(self):
        self.write(self.base, [("app.exe", b"old")])
        self.write(self.target, [("app.exe", b"new")])
        raw = bytearray(self.target.read_bytes())
        struct.pack_into("<H", raw, 8, zipfile.ZIP_DEFLATED)
        self.target.write_bytes(raw)
        self.rejects("header mismatch")
        self.write(self.target, [("app.exe", b"new")])
        self.target.write_bytes(self.target.read_bytes() + b"unexpected")
        self.rejects("end record")

    def test_base_is_validated_and_case_only_rename_rejected(self):
        self.write(self.base, [("../app.exe", b"old")])
        self.write(self.target, [("app.exe", b"new")])
        self.rejects("path")
        self.write(self.base, [("APP.exe", b"old")])
        self.rejects("case-only")

    def test_bounds_no_overwrite_and_empty_overlay(self):
        self.write(self.base, [("app.exe", b"old")])
        self.write(self.target, [("app.exe", b"old")])
        self.rejects("empty overlay")
        self.write(self.target, [("app.exe", b"other")])
        with mock.patch.object(c, "MAX_FILE_BYTES", 4):
            self.rejects("unsupported ZIP member")
        self.out.mkdir()
        with self.assertRaisesRegex(c.ArtifactError, "already exists"):
            self.build()
        for overrides in (
            {"base_commit": "1"}, {"target_commit": "A" * 40},
            {"target_version": "1.5.0.4"}, {"target_version": "1.5.0.03"},
        ):
            with self.subTest(overrides=overrides), self.assertRaises(c.ArtifactError):
                self.build(self.root / "other", **overrides)

    def test_zip64_local_metadata(self):
        self.write(self.base, [("app.exe", b"old")])
        with zipfile.ZipFile(self.target, "w") as archive:
            with archive.open("app.exe", "w", force_zip64=True) as stream:
                stream.write(b"new")
        self.assertEqual(len(self.build()["files"]), 1)


if __name__ == "__main__":
    unittest.main()
