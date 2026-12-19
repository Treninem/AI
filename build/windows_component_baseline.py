"""Freeze a small pre-Inno Windows baseline or build an EXE-only component feed.

Use the same trusted release worktree and packaged build/windows tree that ISCC
consumes. This is not an install scanner, manifest signer, or artifact publisher.

    python build/windows_component_baseline.py freeze --stage build/windows \
      --version 1.5.0.4 --commit <base-sha> --out baseline.json \
      --engine-file <reviewed extra basename from the shipped engine directory>
    python build/windows_component_baseline.py delta --stage build/windows \
      --baseline baseline.json --base-version 1.5.0.4 --base-commit <base-sha> \
      --version 1.5.0.5 --commit <target-sha> --out component-candidate

Repeat --engine-file for *each* exact extra file shipped under core_runtime/engine
(including runtime DLLs). A reviewed packaging manifest supplies these names; no
glob or arbitrary path. An unexpected file, changed Core member, or unembedded
PCK requires direct full update. Stage must stay unchanged until ISCC completes.
The release reviewer must independently establish that the plan may update only
the EXE; this narrow cohort is not a statement about unrelated package files.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import tempfile
from typing import BinaryIO
import zipfile

import windows_component_artifact as artifact


SCHEMA = "trenvoq.windows.preinstaller-baseline.v1"
APP = "AuroraFox.exe"
CORE = "core_runtime"
ENGINE = f"{CORE}/engine"
MODEL = "aurorafox-core.gguf"
RUNTIME = "llama-server.exe"
REQUIRED_ENGINE_FILES = {MODEL, RUNTIME}
RECOVERY = f"{CORE}/install_core.ps1"
REQUIRED = {APP, RECOVERY}
MAX_BASELINE_BYTES = 128 * 1024
MAX_COHORT = 256
HASH_HEX = re.compile(r"[0-9a-f]{64}")


def _unsupported(reason: str) -> artifact.ArtifactError:
    return artifact.ArtifactError(f"{reason}; use the direct full Windows installer")


def _check_type(path: Path, directory: bool) -> os.stat_result:
    meta = path.lstat()
    reparse = getattr(meta, "st_file_attributes", 0) & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400)
    if reparse or not (stat.S_ISDIR(meta.st_mode) if directory else stat.S_ISREG(meta.st_mode)):
        raise _unsupported(f"not a regular staged {'directory' if directory else 'file'}: {path.name}")
    return meta


def _checked_stage(stage: Path) -> Path:
    absolute = Path(os.path.abspath(stage))
    # Trust only a real staged tree. The CI producer must not mutate it in parallel.
    for part in [*reversed(absolute.parents), absolute]:
        _check_type(part, True)
    return absolute


def _engine_names(values: list[str]) -> set[str]:
    names = set(REQUIRED_ENGINE_FILES)
    folded = {name.lower() for name in names}
    for name in values:
        artifact._path(name)
        if "/" in name or name.lower() in folded:
            raise _unsupported(f"invalid or duplicate extra engine filename: {name!r}")
        folded.add(name.lower())
        names.add(name)
    if len(names) + len(REQUIRED) > MAX_COHORT:
        raise _unsupported("managed Core cohort exceeds file limit")
    return names


def _embedded_pck(stream: BinaryIO, size: int) -> None:
    # Decode only bounded header fields. On Windows Godot resolves the embedded
    # package via the raw offset of the PE section named "pck".
    head = stream.read(64)
    if len(head) != 64 or head[:2] != b"MZ":
        raise _unsupported("application is not a PE executable")
    pe = struct.unpack_from("<I", head, 60)[0]
    if not 64 <= pe <= min(size - 24, 1 << 20):
        raise _unsupported("invalid PE header")
    stream.seek(pe)
    coff = stream.read(24)
    if coff[:4] != b"PE\0\0":
        raise _unsupported("invalid PE signature")
    machine, count = struct.unpack_from("<HH", coff, 4)
    optional = struct.unpack_from("<H", coff, 20)[0]
    table_end = pe + 24 + optional + 40 * count
    if machine not in (0x8664, 0xAA64) or not 1 <= count <= 96 or table_end > size:
        raise _unsupported("expected a bounded x64/Arm64 Windows PE section table")
    stream.seek(pe + 24 + optional)
    sections = stream.read(40 * count)
    matches = []
    for offset in range(0, len(sections), 40):
        if sections[offset:offset + 8].rstrip(b"\0") == b"pck":
            matches.append(struct.unpack_from("<II", sections, offset + 16))
    if len(matches) != 1:
        raise _unsupported("expected exactly one embedded Godot PCK section")
    length, pointer = matches[0]
    if length < 16 or pointer < table_end or length > size - pointer:
        raise _unsupported("embedded Godot PCK is out of file bounds")
    stream.seek(pointer)
    if stream.read(4) != b"GDPC":
        raise _unsupported("embedded Godot PCK signature is absent")
    stream.seek(0)


def _measure(path: Path, name: str, out: BinaryIO | None = None) -> dict:
    before = _check_type(path, False)
    size = before.st_size
    if not 0 < size <= artifact.MAX_FILE_BYTES:
        raise _unsupported(f"invalid managed file length: {name}")
    measured = 0
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        if name == APP:
            _embedded_pck(stream, size)
        elif name == f"{ENGINE}/{MODEL}":
            if stream.read(4) != b"GGUF":
                raise _unsupported("model is not GGUF")
            stream.seek(0)
        while blob := stream.read(artifact.CHUNK):
            measured += len(blob)
            if measured > size:
                raise _unsupported(f"managed file grew during inventory: {name}")
            digest.update(blob)
            if out is not None:
                out.write(blob)
    after = _check_type(path, False)
    if measured != size or (after.st_size, after.st_mtime_ns, after.st_ino) != (size, before.st_mtime_ns, before.st_ino):
        raise _unsupported(f"managed file changed during inventory: {name}")
    return {"path": name, "size": size, "sha256": digest.hexdigest()}


def _scan(stage: Path, engine_names: set[str]) -> dict[str, dict]:
    stage = _checked_stage(stage)
    _check_type(stage / CORE, True)
    _check_type(stage / ENGINE, True)
    with os.scandir(stage) as items:
        if any(item.name.lower().endswith(".pck") for item in items):
            raise _unsupported("external PCK present in staged root")
    seen = set()
    with os.scandir(stage / ENGINE) as items:
        for item in items:
            if item.name not in engine_names:
                raise _unsupported(f"unknown Core engine entry: {item.name}")
            seen.add(item.name)
    if seen != engine_names:
        raise _unsupported("missing staged Core engine file")
    rows = {}
    for name in sorted(REQUIRED | {f"{ENGINE}/{name}" for name in seen}, key=str.lower):
        rows[name.lower()] = _measure(stage / name, name)
    if sum(row["size"] for row in rows.values()) > artifact.MAX_TOTAL_BYTES:
        raise _unsupported("managed cohort total exceeds planner bounds")
    return rows


def _identity(version: str, commit: str) -> tuple[int, ...]:
    if not artifact.VERSION.fullmatch(version) or not artifact.COMMIT.fullmatch(commit):
        raise _unsupported("expected exact four-part version and lowercase 40-hex commit")
    return tuple(map(int, version.split(".")))


def freeze(stage: Path, version: str, commit: str, out: Path, engine_files: list[str]) -> dict:
    _identity(version, commit)
    rows = _scan(stage, _engine_names(engine_files))
    baseline = {"schema": SCHEMA, "version": version, "commit": commit,
                "inventory_sha256": artifact._inventory_digest(rows), "files": list(rows.values())}
    contents = (json.dumps(baseline, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")
    if len(contents) > MAX_BASELINE_BYTES:
        raise _unsupported("baseline exceeds limit")
    with out.open("xb") as dest:
        dest.write(contents)
    return baseline


def _read_baseline(baseline: Path, version: str, commit: str) -> tuple[dict[str, dict], set[str]]:
    if _check_type(baseline, False).st_size > MAX_BASELINE_BYTES:
        raise _unsupported("baseline exceeds limit")
    with baseline.open("rb") as stream:
        raw = stream.read(MAX_BASELINE_BYTES + 1)
    if len(raw) > MAX_BASELINE_BYTES:
        raise _unsupported("baseline exceeds limit")
    saved = json.loads(raw)
    if (not isinstance(saved, dict) or set(saved) != {"schema", "version", "commit", "inventory_sha256", "files"}
            or saved["schema"] != SCHEMA or saved["version"] != version or saved["commit"] != commit
            or not isinstance(saved["files"], list) or not 1 <= len(saved["files"]) <= MAX_COHORT):
        raise _unsupported("missing or different frozen baseline")
    rows = {}
    names: set[str] = set()
    for row in saved["files"]:
        if not isinstance(row, dict) or set(row) != {"path", "size", "sha256"}:
            raise _unsupported("malformed frozen baseline row")
        name, size, digest = row["path"], row["size"], row["sha256"]
        if not isinstance(name, str) or type(size) is not int or not 0 < size <= artifact.MAX_FILE_BYTES:
            raise _unsupported("invalid frozen baseline file")
        artifact._path(name)
        if not isinstance(digest, str) or not HASH_HEX.fullmatch(digest) or name.lower() in rows:
            raise _unsupported("invalid or conflicting frozen baseline hash")
        if name.startswith(ENGINE + "/"):
            names.add(name[len(ENGINE) + 1:])
        elif name not in REQUIRED:
            raise _unsupported("outside approved baseline cohort")
        rows[name.lower()] = row
    if (not REQUIRED_ENGINE_FILES <= names or _engine_names(sorted(names - REQUIRED_ENGINE_FILES)) != names
            or not {name.lower() for name in REQUIRED} <= rows.keys()
            or sum(row["size"] for row in rows.values()) > artifact.MAX_TOTAL_BYTES
            or list(rows) != sorted(rows) or saved["inventory_sha256"] != artifact._inventory_digest(rows)):
        raise _unsupported("frozen baseline has incomplete or inconsistent inventory")
    return rows, names


def delta(stage: Path, baseline: Path, base_version: str, base_commit: str,
          version: str, commit: str, out: Path) -> dict:
    if _identity(version, commit) <= _identity(base_version, base_commit) or commit == base_commit:
        raise _unsupported("target must identify a newer distinct staged build")
    old, names = _read_baseline(baseline, base_version, base_commit)
    new = _scan(stage, names)
    if old.keys() != new.keys() or any(old[key] != new[key] for key in old if key != APP.lower()):
        raise _unsupported("the Core cohort changed")
    if old[APP.lower()] == new[APP.lower()]:
        raise _unsupported("no application change")
    if os.path.lexists(out):
        raise _unsupported("output already exists")
    staging = Path(tempfile.mkdtemp(prefix=".component-", dir=out.parent))
    try:
        payload = staging / artifact.FEED_OVERLAY_NAME
        info = zipfile.ZipInfo(APP, (1980, 1, 1, 0, 0, 0))
        info.create_system = 3
        info.external_attr = (stat.S_IFREG | 0o644) << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        info.file_size = new[APP.lower()]["size"]
        with zipfile.ZipFile(payload, "w", allowZip64=True) as overlay:
            with overlay.open(info, "w", force_zip64=info.file_size >= (1 << 30)) as writer:
                actual = _measure(stage / APP, APP, writer)
            if actual != new[APP.lower()]:
                raise _unsupported("application modified while writing overlay")
        summary = artifact._describe_file(payload)
        if not 0 < summary["size"] <= artifact.MAX_TOTAL_BYTES:
            raise _unsupported("overlay exceeds planner limit")
        descriptor = {
            "schema": artifact.SCHEMA, "base_version": base_version,
            "target_version": version, "target_commit": commit,
            "base_inventory_sha256": artifact._inventory_digest(old),
            "target_inventory_sha256": artifact._inventory_digest(new),
            "files": list(new.values()), "overlay": summary,
        }
        artifact._write_json(staging / "descriptor.unsigned.json", descriptor)
        artifact._write_feed(staging, payload, descriptor, old)
        staging.rename(out)
        return descriptor
    finally:
        if staging.exists():
            shutil.rmtree(staging)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("freeze", "delta"):
        command = commands.add_parser(name)
        command.add_argument("--stage", required=True, type=Path)
        command.add_argument("--version", required=True)
        command.add_argument("--commit", required=True)
        command.add_argument("--out", required=True, type=Path)
        if name == "freeze":
            command.add_argument("--engine-file", action="append", dest="engine_files", default=[])
        else:
            command.add_argument("--baseline", required=True, type=Path)
            command.add_argument("--base-version", required=True)
            command.add_argument("--base-commit", required=True)
    options = vars(parser.parse_args())
    command = options.pop("command")
    try:
        (freeze if command == "freeze" else delta)(**options)
    except (ValueError, OSError, struct.error) as exc:
        parser.exit(2, f"{command} not built: {exc}\n")


if __name__ == "__main__":
    main()
