from pathlib import Path

import pytest

from tools.storage.archive_copy import create_archive, restore_archive


def test_verified_round_trip_compresses_but_does_not_change_original(tmp_path: Path):
    original = tmp_path / "chat.jsonl"
    archive = tmp_path / "chat.jsonl.gz"
    second = tmp_path / "second.gz"
    restored = tmp_path / "restored.jsonl"
    body = ('{"role":"assistant","content":"Привет!\\nВторая строка."}\n' * 24000).encode()
    original.write_bytes(body)
    stats = create_archive(original, archive)
    assert stats["archive_bytes"] < stats["bytes"]
    assert original.read_bytes() == body
    assert create_archive(original, second) == stats
    assert second.read_bytes() == archive.read_bytes()
    restore_archive(archive, restored, stats["sha256"], stats["bytes"])
    assert restored.read_bytes() == body


def test_existing_file_not_overwritten(tmp_path: Path):
    original, archive = tmp_path / "src", tmp_path / "archive.gz"
    original.write_bytes(b"untouched")
    stats = create_archive(original, archive)
    before = archive.read_bytes()
    with pytest.raises(FileExistsError):
        create_archive(original, archive)
    with pytest.raises(FileExistsError):
        restore_archive(archive, original, stats["sha256"], stats["bytes"])
    assert original.read_bytes() == b"untouched"
    assert archive.read_bytes() == before


def test_restore_never_publishes_truncated_mismatched_or_oversized_data(tmp_path: Path):
    original, archive, restored = [tmp_path / name for name in ("src", "archive.gz", "restored")]
    original.write_bytes(b"data " * 1200)
    stats = create_archive(original, archive)
    with pytest.raises(ValueError):
        restore_archive(archive, restored, "0" * 64, stats["bytes"])
    with pytest.raises(ValueError):
        restore_archive(archive, restored, stats["sha256"], 10)
    archive.write_bytes(archive.read_bytes()[:-3])
    with pytest.raises(EOFError):
        restore_archive(archive, restored, stats["sha256"], stats["bytes"])
    assert not restored.exists()
    assert {path.name for path in tmp_path.iterdir()} == {"src", "archive.gz"}
