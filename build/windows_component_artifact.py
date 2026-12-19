"""Build an unsigned component descriptor and overlay from trusted staged Windows ZIPs.

This release-side tool neither extracts an input archive nor signs/publishes anything.
Versions/commits describe the caller's staged builds; intake authenticity belongs to
the release pipeline. The eight-field descriptor matches windows_component_plan.gd.
Optional --component-feed produces a transport wrapper for later managed signing;
it is not a signed update feed and does not contact the declared GitHub origin.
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
import zlib


SCHEMA = "trenvoq.windows.components.v1"
MAX_FILES = 16_384
MAX_FILE_BYTES = 4_294_967_296
MAX_TOTAL_BYTES = 17_179_869_184
MAX_ENTRIES = MAX_FILES * 2
MAX_PREFIXES = 131_072
MAX_CENTRAL_BYTES = 16 * 1024 * 1024
MAX_ARCHIVE_BYTES = MAX_TOTAL_BYTES + 256 * 1024 * 1024
CHUNK = 1 << 20
FEED_PART_BYTES = 64 << 20
FEED_MAX_PARTS = 1000
FEED_OVERLAY_NAME = "TRENVOQ-AI-Windows-components.zip"
FEED_ROOT = "https://github.com/Treninem/AI/releases/download/v"
VERSION = re.compile(r"(?:0|[1-9][0-9]{0,7})(?:\.(?:0|[1-9][0-9]{0,7})){3}")
COMMIT = re.compile(r"[0-9a-f]{40}")
PART = re.compile(r"[A-Za-z0-9_.-]{1,120}")
DEVICES = {"CON", "PRN", "AUX", "NUL", *(f"COM{i}" for i in range(10)), *(f"LPT{i}" for i in range(10))}


class ArtifactError(ValueError):
    """Input cannot safely produce a v1 component update; use the full release."""


def _path(name: str) -> str:
    if not name or len(name) > 240:
        raise ArtifactError(f"invalid Windows archive path {name!r}")
    for part in name.split("/"):
        if (
            not PART.fullmatch(part)
            or part.startswith(".")
            or part.endswith(".")
            or part.split(".", 1)[0].upper() in DEVICES
        ):
            raise ArtifactError(f"invalid Windows archive path {name!r}")
    return name


def _zip_preflight(source: BinaryIO) -> int:
    # Bound central-directory allocation before ZipFile parses it. CPython's own
    # bounded EOCD reader handles ZIP64, needed by legitimate multi-GB staging.
    metadata = os.fstat(source.fileno())
    if not stat.S_ISREG(metadata.st_mode) or not 22 <= metadata.st_size <= MAX_ARCHIVE_BYTES:
        raise ArtifactError("input is not a bounded regular ZIP")
    if source.read(4) != b"PK\x03\x04":
        raise ArtifactError("expected a plain staged ZIP (no leading program data)")
    tail_size = min(metadata.st_size, 22 + 0xFFFF)
    source.seek(-tail_size, os.SEEK_END)
    tail = source.read(tail_size)
    eocd = tail.rfind(b"PK\x05\x06")
    if eocd < 0 or len(tail) - eocd < 22 or len(tail) - eocd != 22 + struct.unpack_from("<H", tail, eocd + 20)[0]:
        raise ArtifactError("missing or malformed ZIP end record")
    end = zipfile._EndRecData(source)
    if end is None:
        raise ArtifactError("missing ZIP end record")
    count = end[zipfile._ECD_ENTRIES_TOTAL]
    central_size = end[zipfile._ECD_SIZE]
    central_offset = end[zipfile._ECD_OFFSET]
    end_offset = end[zipfile._ECD_LOCATION]
    if (
        end[zipfile._ECD_DISK_NUMBER] or end[zipfile._ECD_DISK_START]
        or count != end[zipfile._ECD_ENTRIES_THIS_DISK]
        or not 1 <= count <= MAX_ENTRIES
        or not (46 * count <= central_size <= MAX_CENTRAL_BYTES)
        or central_offset + central_size != end_offset
    ):
        raise ArtifactError("invalid or oversized ZIP central directory")
    return count


def _check_extra(extra: bytes) -> None:
    # ZIP64 and timestamp records are benign but never interpreted for paths.
    while extra:
        if len(extra) < 4:
            raise ArtifactError("malformed ZIP metadata")
        _, n = struct.unpack_from("<HH", extra)
        if n > len(extra) - 4:
            raise ArtifactError("malformed ZIP metadata")
        extra = extra[n + 4:]


def _local_header(archive: zipfile.ZipFile, entry: zipfile.ZipInfo) -> None:
    # ZipFile.open checks CRC, member overlap and name; compare the duplicate
    # local type/flags as well rather than accepting contradictory headers.
    stream = archive.fp
    offset = entry.header_offset
    if not 0 <= offset <= archive.start_dir - 30:
        raise ArtifactError("invalid local ZIP header offset")
    stream.seek(offset)
    header = stream.read(30)
    if len(header) != 30 or header[:4] != b"PK\x03\x04":
        raise ArtifactError("invalid local ZIP header")
    _version, flags, method = struct.unpack_from("<HHH", header, 4)
    name_size, extra_size = struct.unpack_from("<HH", header, 26)
    if (
        flags != entry.flag_bits or method != entry.compress_type
        or offset + 30 + name_size + extra_size + entry.compress_size > archive.start_dir
        or stream.read(name_size) != entry.filename.encode("ascii")
    ):
        raise ArtifactError("local/central ZIP header mismatch")
    _check_extra(stream.read(extra_size))


def _inspect(archive: zipfile.ZipFile, count: int) -> dict[str, zipfile.ZipInfo]:
    entries = archive.infolist()
    if len(entries) != count:
        raise ArtifactError("ZIP record count mismatch")
    names: dict[str, tuple[str, bool]] = {}
    explicit: set[str] = set()
    files: dict[str, zipfile.ZipInfo] = {}
    total = 0
    for entry in entries:
        _check_extra(entry.extra)
        if entry.orig_filename != entry.filename or "\x00" in entry.orig_filename:
            raise ArtifactError("ZIP member name normalization is forbidden")
        directory = entry.is_dir()
        name = _path(entry.filename[:-1] if directory else entry.filename)
        mode = stat.S_IFMT(entry.external_attr >> 16)
        dos_flags = entry.external_attr & 0xFFFF
        if (
            entry.create_system not in (0, 3)
            or mode not in (0, stat.S_IFDIR if directory else stat.S_IFREG)
            or dos_flags & 0x400  # Windows FILE_ATTRIBUTE_REPARSE_POINT
            or (not directory and dos_flags & 0x10)
            or entry.flag_bits & ~(0x000E | 0x0800)  # compression flags, descriptor, UTF-8 only
            or entry.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
            or not 0 <= entry.file_size <= MAX_FILE_BYTES
            or not 0 <= entry.compress_size <= MAX_ARCHIVE_BYTES
            or (directory and entry.file_size != 0)
        ):
            raise ArtifactError(f"unsupported ZIP member {name!r}")
        key = name.lower()
        if key in explicit:
            raise ArtifactError(f"duplicate or case-colliding ZIP member {name!r}")
        explicit.add(key)
        parts = name.split("/")
        for i in range(1, len(parts) + 1):
            spelling = "/".join(parts[:i])
            candidate = (spelling, directory or i < len(parts))
            folded = spelling.lower()
            if names.setdefault(folded, candidate) != candidate:
                raise ArtifactError(f"ZIP spelling/ancestor conflict {name!r}")
        if len(names) > MAX_PREFIXES:
            raise ArtifactError("ZIP exceeds directory prefix limit")
        _local_header(archive, entry)
        if not directory:
            files[key] = entry
            total += entry.file_size
            if len(files) > MAX_FILES or total > MAX_TOTAL_BYTES:
                raise ArtifactError("ZIP exceeds inventory limits")
        else:
            _read_member(archive, entry)
    if not files:
        raise ArtifactError("empty staged Windows inventory")
    return files


def _read_member(archive: zipfile.ZipFile, info: zipfile.ZipInfo, out: BinaryIO | None = None) -> tuple[int, str]:
    size = 0
    digest = hashlib.sha256()
    with archive.open(info, "r") as stream:
        while chunk := stream.read(CHUNK):
            size += len(chunk)
            if size > info.file_size or size > MAX_FILE_BYTES:
                raise ArtifactError(f"ZIP member exceeds declared size {info.filename!r}")
            digest.update(chunk)
            if out is not None:
                out.write(chunk)
    if size != info.file_size:
        raise ArtifactError(f"ZIP member size mismatch {info.filename!r}")
    return size, digest.hexdigest()


def _inventory(archive: zipfile.ZipFile, files: dict[str, zipfile.ZipInfo]) -> dict[str, dict]:
    result = {}
    for key, info in sorted(files.items()):
        size, digest = _read_member(archive, info)
        result[key] = {"path": info.filename, "size": size, "sha256": digest}
    return result


def _inventory_digest(files: dict[str, dict]) -> str:
    digest = hashlib.sha256(b"trenvoq.windows.inventory.v1\n")
    for _, row in sorted(files.items()):
        digest.update(f"{row['path']}\t{row['size']}\t{row['sha256']}\n".encode("ascii"))
    return digest.hexdigest()


def _describe_file(path: Path) -> dict[str, int | str]:
    with path.open("rb") as stream:
        return {"size": path.stat().st_size, "sha256": hashlib.file_digest(stream, "sha256").hexdigest()}


def _write_json(path: Path, payload: dict) -> None:
    path.write_text(
        json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8", newline="\n",
    )


def _write_feed(staging: Path, overlay: Path, descriptor: dict, base: dict[str, dict]) -> None:
    summary = descriptor["overlay"]
    url = f"{FEED_ROOT}{descriptor['target_version']}/{FEED_OVERLAY_NAME}"
    parts = []
    whole = hashlib.sha256()
    total = 0
    with overlay.open("rb") as source:
        # Split the exact ZIP bytes, not logical files. Every part of an eligible
        # feed is independently bounded and verified, including one-part feeds.
        while total < summary["size"]:
            if len(parts) >= FEED_MAX_PARTS:
                raise ArtifactError("too many component feed parts")
            name = f"{FEED_OVERLAY_NAME}.chunk-{len(parts):03d}"
            size = min(FEED_PART_BYTES, summary["size"] - total)
            left = size
            digest = hashlib.sha256()
            with (staging / name).open("xb") as output:
                while left:
                    data = source.read(min(left, CHUNK))
                    if not data:
                        raise ArtifactError("component overlay truncated while splitting")
                    output.write(data)
                    digest.update(data)
                    whole.update(data)
                    left -= len(data)
            total += size
            parts.append({
                "name": name, "url": f"{url}.chunk-{len(parts):03d}",
                "size": size, "sha256": digest.hexdigest(),
            })
        if source.read(1) or whole.hexdigest() != summary["sha256"]:
            raise ArtifactError("component overlay changed while splitting")
    if not parts or _inventory_digest(base) != descriptor["base_inventory_sha256"]:
        raise ArtifactError("invalid component feed inventory")
    _write_json(staging / "component-feed.unsigned.json", {
        "descriptor": descriptor,
        "asset": {"url": url, **summary, "parts": parts},
        "base_files": [base[key] for key in sorted(base)],
    })


def build_component_artifact(
    base_zip: Path, target_zip: Path, output: Path, *,
    base_version: str, target_version: str, base_commit: str, target_commit: str,
    component_feed: bool = False,
) -> dict:
    """Write unsigned artifacts in a new output directory.

    Default: overlay.zip and descriptor.unsigned.json. Feed mode: canonical
    GitHub overlay filename, matching chunk files, descriptor.unsigned.json
    and component-feed.unsigned.json; the latter is a manifest item, not a
    replacement for the release manifest or signature.
    """
    if (
        not VERSION.fullmatch(base_version) or not VERSION.fullmatch(target_version)
        or tuple(map(int, target_version.split("."))) <= tuple(map(int, base_version.split(".")))
        or not COMMIT.fullmatch(base_commit) or not COMMIT.fullmatch(target_commit)
    ):
        raise ArtifactError("expected forward four-part versions and exact lowercase 40-hex commits")
    if os.path.lexists(output):
        raise ArtifactError("output directory already exists")
    staging = Path(tempfile.mkdtemp(prefix=".component-", dir=output.parent))
    try:
        with base_zip.open("rb") as base_stream, target_zip.open("rb") as target_stream:
            base_count, target_count = _zip_preflight(base_stream), _zip_preflight(target_stream)
            with zipfile.ZipFile(base_stream) as base, zipfile.ZipFile(target_stream) as target:
                old_info, new_info = _inspect(base, base_count), _inspect(target, target_count)
                old, new = _inventory(base, old_info), _inventory(target, new_info)
                if any(old[key]["path"] != new[key]["path"] for key in old.keys() & new.keys()):
                    raise ArtifactError("case-only file rename requires full update")
                changed = [key for key in sorted(new) if old.get(key) != new[key]]
                if not changed:
                    raise ArtifactError("empty overlay is not supported by planner v1")
                payload = staging / (FEED_OVERLAY_NAME if component_feed else "overlay.zip")
                with zipfile.ZipFile(payload, "w", allowZip64=True) as overlay:
                    for key in changed:
                        info = zipfile.ZipInfo(new[key]["path"], (1980, 1, 1, 0, 0, 0))
                        info.create_system = 3
                        info.external_attr = (stat.S_IFREG | 0o644) << 16
                        info.compress_type = zipfile.ZIP_DEFLATED
                        info.file_size = new[key]["size"]
                        with overlay.open(info, "w", force_zip64=info.file_size >= (1 << 30)) as writer:
                            size, digest = _read_member(target, new_info[key], writer)
                        if (size, digest) != (new[key]["size"], new[key]["sha256"]):
                            raise ArtifactError("target staging changed while building overlay")
        summary = _describe_file(payload)
        if not 0 < summary["size"] <= MAX_TOTAL_BYTES:
            raise ArtifactError("overlay exceeds planner size limit")
        descriptor = {
            "schema": SCHEMA, "base_version": base_version, "target_version": target_version,
            "target_commit": target_commit, "base_inventory_sha256": _inventory_digest(old),
            "target_inventory_sha256": _inventory_digest(new),
            "files": [new[key] for key in sorted(new)], "overlay": summary,
        }
        _write_json(staging / "descriptor.unsigned.json", descriptor)
        if component_feed:
            _write_feed(staging, payload, descriptor, old)
        staging.rename(output)
        return descriptor
    except (OSError, zipfile.BadZipFile, EOFError, NotImplementedError, RuntimeError, zlib.error, struct.error) as exc:
        raise ArtifactError(f"invalid staged ZIP or output: {exc}") from exc
    finally:
        if staging.exists():
            shutil.rmtree(staging)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("base-zip", "target-zip", "output"):
        parser.add_argument("--" + name, required=True, type=Path)
    for name in ("base-version", "target-version", "base-commit", "target-commit"):
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--component-feed", action="store_true",
                        help="also build the unsigned resumable GitHub transport wrapper and chunks")
    args = parser.parse_args()
    try:
        build_component_artifact(**vars(args))
    except (ArtifactError, OSError) as exc:
        parser.exit(2, f"component artifact not built: {exc}\n")


if __name__ == "__main__":
    main()
