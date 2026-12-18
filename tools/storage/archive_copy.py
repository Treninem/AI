#!/usr/bin/env python3
"""Create or restore verified cold copies. Never modify a live TRENVOQ profile."""
from __future__ import annotations

import argparse
import gzip
import hashlib
import json
import os
import re
import stat
import tempfile
from pathlib import Path
from typing import BinaryIO

BUFFER_BYTES = 1024 * 1024


def copy_hashed(source: BinaryIO, target: BinaryIO | None = None,
                limit: int | None = None) -> tuple[str, int]:
    digest = hashlib.sha256()
    size = 0
    while block := source.read(BUFFER_BYTES):
        size += len(block)
        if limit is not None and size > limit:
            raise ValueError("Restored file exceeds its declared size")
        digest.update(block)
        if target is not None:
            target.write(block)
    return digest.hexdigest(), size


def fingerprint(info: os.stat_result) -> tuple[int, int, int, int]:
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns


def create_archive(source: Path, destination: Path) -> dict:
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    expected = source.stat()
    if not stat.S_ISREG(expected.st_mode):
        raise ValueError("The input must be a regular file")
    with tempfile.NamedTemporaryFile(dir=destination.parent, prefix=".archive-", delete=False) as f:
        staged = Path(f.name)
    try:
        with source.open("rb") as original, staged.open("wb") as package:
            if fingerprint(os.fstat(original.fileno())) != fingerprint(expected):
                raise ValueError("Source changed before compression")
            with gzip.GzipFile(filename="", fileobj=package, mode="wb", mtime=0) as writer:
                signature = copy_hashed(original, writer, expected.st_size)
            package.flush()
            os.fsync(package.fileno())
            if fingerprint(os.fstat(original.fileno())) != fingerprint(expected):
                raise ValueError("Source changed during compression")
        with gzip.open(staged, "rb") as reader:
            if copy_hashed(reader, limit=expected.st_size) != signature:
                raise ValueError("Archive verification failed")
        if fingerprint(source.stat()) != fingerprint(expected) or signature[1] != expected.st_size:
            raise ValueError("Source changed during verification")
        # Same-directory, no-clobber publication. Never replace an existing file.
        os.link(staged, destination)
        return {"sha256": signature[0], "bytes": signature[1], "archive_bytes": staged.stat().st_size}
    finally:
        staged.unlink(missing_ok=True)


def restore_archive(source: Path, destination: Path, expected_sha: str,
                    expected_bytes: int) -> dict:
    if not re.fullmatch(r"[a-f0-9]{64}", expected_sha) or expected_bytes < 0:
        raise ValueError("Expected SHA-256 or size is invalid")
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    if not stat.S_ISREG(source.stat().st_mode):
        raise ValueError("The archive must be a regular file")
    with tempfile.NamedTemporaryFile(dir=destination.parent, prefix=".restore-", delete=False) as f:
        staged = Path(f.name)
    try:
        with gzip.open(source, "rb") as reader, staged.open("wb") as writer:
            if copy_hashed(reader, writer, expected_bytes) != (expected_sha, expected_bytes):
                raise ValueError("Archive does not match expected SHA-256 and size")
            writer.flush()
            os.fsync(writer.fileno())
        os.link(staged, destination)
        return {"sha256": expected_sha, "bytes": expected_bytes}
    finally:
        staged.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    for name in ("create", "restore"):
        command = sub.add_parser(name)
        command.add_argument("source", type=Path)
        command.add_argument("destination", type=Path)
        if name == "restore":
            command.add_argument("--sha256", required=True)
            command.add_argument("--bytes", required=True, type=int)
    args = parser.parse_args()
    try:
        result = create_archive(args.source, args.destination) if args.action == "create" else restore_archive(
            args.source, args.destination, args.sha256, args.bytes)
    except (OSError, EOFError, ValueError) as error:
        parser.exit(2, f"{error}\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
