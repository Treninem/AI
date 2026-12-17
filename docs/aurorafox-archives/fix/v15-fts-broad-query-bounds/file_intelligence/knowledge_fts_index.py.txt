"""Optional Windows Knowledge JSONL index candidate.

This module never changes the source JSONL. Callers must fall back to the
canonical KnowledgeStore scan when the index is absent, stale, or unsupported.
"""

from __future__ import annotations

import argparse
from contextlib import closing
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import tempfile


class IndexUnavailable(Exception):
    """The canonical scan must be used for this request."""


def _sample_digest(source: Path) -> str:
    """Cheap change detector; app-owned writes must also invalidate the index."""
    size = source.stat().st_size
    digest = hashlib.sha256()
    with source.open("rb") as handle:
        for position in (0, max(0, size // 2 - 2048), max(0, size - 4096)):
            handle.seek(position)
            digest.update(handle.read(4096))
    return digest.hexdigest()


def _source_state(source: Path) -> tuple[int, int, str, str, str]:
    before = source.stat()
    sample = _sample_digest(source)
    after = source.stat()
    if (before.st_size, before.st_mtime_ns, before.st_dev, before.st_ino) != (
        after.st_size, after.st_mtime_ns, after.st_dev, after.st_ino
    ):
        raise IndexUnavailable("SOURCE_CHANGED")
    return after.st_size, after.st_mtime_ns, sample, str(after.st_dev), str(after.st_ino)


def _check_cancel(cancel_file: Path | None) -> None:
    if cancel_file is not None and cancel_file.exists():
        raise IndexUnavailable("BUILD_CANCELLED")


def build(source: Path, index: Path, cancel_file: Path | None = None) -> int:
    """Build in the target directory, then publish a complete SQLite file."""
    source = source.resolve(strict=True)
    index = index.resolve()
    if source == index:
        raise ValueError("source and index must differ")
    index.parent.mkdir(parents=True, exist_ok=True)
    expected = _source_state(source)
    # The temporary SQLite file must fit beside the existing index. Refuse to
    # start when space is low, leaving the previous published index untouched.
    required_free = expected[0] + 256 * 1024 * 1024
    if shutil.disk_usage(index.parent).free < required_free:
        raise IndexUnavailable("INSUFFICIENT_DISK_SPACE")
    _check_cancel(cancel_file)
    job_suffix = cancel_file.stem + "." if cancel_file is not None else ""
    descriptor, temporary = tempfile.mkstemp(prefix=index.name + "." + job_suffix, suffix=".building", dir=index.parent)
    os.close(descriptor)
    temporary_path = Path(temporary)
    try:
        with closing(sqlite3.connect(temporary_path)) as db:
            db.execute("CREATE VIRTUAL TABLE chunks USING fts5(text, tokenize='trigram', content='', detail=none)")
            db.execute("CREATE VIRTUAL TABLE metadata_terms USING fts5(value, tokenize='trigram', content='', detail=none)")
            db.execute("CREATE TABLE locations(rowid INTEGER PRIMARY KEY, byte_offset INTEGER NOT NULL, source_lower TEXT NOT NULL, kind_lower TEXT NOT NULL)")
            db.execute("CREATE TABLE source_state(path TEXT NOT NULL, size INTEGER NOT NULL, mtime_ns INTEGER NOT NULL, sample_sha256 TEXT NOT NULL, device TEXT NOT NULL, file_id TEXT NOT NULL)")
            count = 0
            line_number = 0
            with source.open("rb") as handle:
                while line := handle.readline():
                    if line_number % 1024 == 0:
                        _check_cancel(cancel_file)
                    line_number += 1
                    offset = handle.tell() - len(line)
                    try:
                        item = json.loads(line)
                    except (UnicodeDecodeError, json.JSONDecodeError):
                        continue
                    if not isinstance(item, dict) or not isinstance(item.get("text"), str):
                        continue
                    count += 1
                    db.execute("INSERT INTO chunks(rowid,text) VALUES(?,?)", (count, item["text"]))
                    source_lower = str(item.get("source", "")).lower()
                    kind_lower = str(item.get("kind", "")).lower()
                    db.execute("INSERT INTO metadata_terms(rowid,value) VALUES(?,?)", (count, source_lower + "\n" + kind_lower))
                    db.execute(
                        "INSERT INTO locations(rowid,byte_offset,source_lower,kind_lower) VALUES(?,?,?,?)",
                        (count, offset, source_lower, kind_lower),
                    )
            if _source_state(source) != expected:
                raise IndexUnavailable("SOURCE_CHANGED")
            _check_cancel(cancel_file)
            db.execute(
                "INSERT INTO source_state(path,size,mtime_ns,sample_sha256,device,file_id) VALUES(?,?,?,?,?,?)",
                (str(source), *expected),
            )
            db.commit()
            if db.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
                raise IndexUnavailable("INDEX_INTEGRITY")
        if _source_state(source) != expected:
            raise IndexUnavailable("SOURCE_CHANGED")
        _check_cancel(cancel_file)
        os.replace(temporary_path, index)
        return count
    finally:
        temporary_path.unlink(missing_ok=True)


def _fts_term(term: str) -> str:
    trigrams = dict.fromkeys(term[pos:pos + 3] for pos in range(len(term) - 2))
    return "(" + " AND ".join('"' + trigram.replace('"', '""') + '"' for trigram in trigrams) + ")"


def search(source: Path, index: Path, query: str, limit: int = 2) -> list[dict]:
    source = source.resolve(strict=True)
    if limit < 1 or limit > 256:
        raise ValueError("limit outside supported range")
    normalized = query.lower().strip()
    terms = [term for term in normalized.split(" ") if len(term) >= 2]
    if not terms or any(len(term) < 3 for term in terms):
        raise IndexUnavailable("SHORT_QUERY")
    before = _source_state(source)
    try:
        with closing(sqlite3.connect(index.resolve().as_uri() + "?mode=ro", uri=True)) as db:
            state = db.execute("SELECT path,size,mtime_ns,sample_sha256,device,file_id FROM source_state").fetchone()
            if state != (str(source), *before):
                raise IndexUnavailable("STALE_INDEX")
            match = " OR ".join(_fts_term(term) for term in terms)
            ranked: dict[int, tuple[int, int, dict | None]] = {}

            def offer(rowid: int, score: int, offset: int, item: dict | None) -> None:
                if score <= 0:
                    return
                previous = ranked.get(rowid)
                if previous is not None:
                    # A text hit supersedes its metadata-only score.
                    if score >= previous[0]:
                        ranked[rowid] = (score, offset, item)
                    return
                if len(ranked) < limit:
                    ranked[rowid] = (score, offset, item)
                    return
                worst = min(ranked, key=lambda candidate: (ranked[candidate][0], -candidate))
                if (score, -rowid) > (ranked[worst][0], -worst):
                    del ranked[worst]
                    ranked[rowid] = (score, offset, item)

            # Iterate the FTS cursors. A common word can match most of a full
            # pack; materializing its rows and parsed documents scales memory
            # with the corpus even when the caller asks for only two results.
            for rowid, offset, source_name, kind in db.execute(
                "SELECT metadata_terms.rowid,locations.byte_offset,locations.source_lower,locations.kind_lower "
                "FROM metadata_terms JOIN locations ON locations.rowid=metadata_terms.rowid "
                "WHERE metadata_terms MATCH ?",
                (match,),
            ):
                score = sum((1 if term in source_name else 0) + (1 if term in kind else 0) for term in terms)
                offer(rowid, score, offset, None)

            with source.open("rb") as handle:
                for rowid, offset in db.execute(
                    "SELECT chunks.rowid,locations.byte_offset FROM chunks "
                    "JOIN locations ON locations.rowid=chunks.rowid WHERE chunks MATCH ?",
                    (match,),
                ):
                    handle.seek(offset)
                    try:
                        item = json.loads(handle.readline())
                    except (UnicodeDecodeError, json.JSONDecodeError) as error:
                        raise IndexUnavailable("SOURCE_CHANGED") from error
                    if not isinstance(item, dict):
                        raise IndexUnavailable("SOURCE_CHANGED")
                    text = str(item.get("text", "")).lower()
                    source_name = str(item.get("source", "")).lower()
                    kind = str(item.get("kind", "")).lower()
                    score = (5 if normalized in text else 0) + sum(
                        (2 if term in text else 0) + (1 if term in source_name else 0) + (1 if term in kind else 0)
                        for term in terms
                    )
                    offer(rowid, score, offset, item)

                results: list[dict] = []
                for rowid in sorted(ranked, key=lambda candidate: (-ranked[candidate][0], candidate)):
                    _, offset, item = ranked[rowid]
                    if item is None:
                        handle.seek(offset)
                        try:
                            item = json.loads(handle.readline())
                        except (UnicodeDecodeError, json.JSONDecodeError) as error:
                            raise IndexUnavailable("SOURCE_CHANGED") from error
                        if not isinstance(item, dict):
                            raise IndexUnavailable("SOURCE_CHANGED")
                    results.append(item)
    except sqlite3.Error as error:
        raise IndexUnavailable("INDEX_UNAVAILABLE") from error
    if _source_state(source) != before:
        raise IndexUnavailable("SOURCE_CHANGED")
    return results


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("build", "search"))
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--index", required=True, type=Path)
    parser.add_argument("--query", default="")
    parser.add_argument("--limit", type=int, default=2)
    parser.add_argument("--cancel-file", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "build":
            print(json.dumps({"ok": True, "indexed_rows": build(args.source, args.index, args.cancel_file)}))
        else:
            # ASCII escapes survive Windows console code pages; Godot JSON
            # decoding restores the original Unicode document text.
            print(json.dumps({"ok": True, "results": search(args.source, args.index, args.query, args.limit)}))
        return 0
    except (IndexUnavailable, OSError, ValueError, sqlite3.Error) as error:
        print(json.dumps({"ok": False, "error": str(error) if isinstance(error, IndexUnavailable) else "INDEX_UNAVAILABLE"}))
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
