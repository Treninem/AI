import json
import sqlite3

import pytest

from tools.storage.knowledge_fts5_prototype import build, indexed_offsets, search


def test_indexed_results_and_unicode_match_reference(tmp_path):
    source, sidecar = tmp_path / "copy.jsonl", tmp_path / "index.sqlite"
    rows = [
        {"id": 1, "text": "Полигонятор ФЁДОР алфа", "source": "docs/api", "kind": "факт"},
        {"id": 2, "text": "Полигонятор алфарий", "source": "", "kind": "факт"},
        {"id": 3, "text": 'Слышал «алфа» и "кавычки" в тесте', "source": "", "kind": "факт"},
    ]
    content = "\n".join(json.dumps(row, ensure_ascii=bool(i % 2)) for i, row in enumerate(rows)) + "\n"
    source.write_text(content, encoding="utf-8")
    try:
        assert build(source, sidecar) == 3
    except sqlite3.OperationalError as error:
        if "fts5" in str(error).lower() or "tokenizer" in str(error).lower():
            pytest.skip("SQLite build does not provide the optional FTS5 trigram prototype")
        raise
    before = sidecar.read_bytes()
    with pytest.raises(FileExistsError):
        build(source, sidecar)
    assert sidecar.read_bytes() == before and source.read_text(encoding="utf-8") == content
    for query, phrase, mode in [
        ("ПОЛИГОНЯТОР", "", "fts5"), ("ФЁДОР", "", "fts5"), ("алфа", "алфа", "fts5"),
        ("кавычки", "", "fts5"), ("docs/api", "", "fts5"), ("чужоймаркер", "", "fts5"),
        ("по алфа", "", "scan"),
    ]:
        expected, _ = search(source, query, phrase=phrase)
        actual, stats = search(source, query, phrase=phrase, sidecar=sidecar)
        assert actual == expected and stats["mode"] == mode
    with source.open("a", encoding="utf-8") as output:
        output.write(json.dumps({"id": 4, "text": "поздниймаркер"}) + "\n")
    for broken in (False, True):
        if broken:
            sidecar.write_bytes(b"invalid index")
        actual, stats = search(source, "поздниймаркер", sidecar=sidecar)
        assert actual[0][1]["id"] == 4 and stats["mode"] == "scan"


def test_unknown_unicode_rows_are_not_excluded_or_reordered(tmp_path):
    source, sidecar = tmp_path / "copy.jsonl", tmp_path / "index.sqlite"
    texts = ["ΑΘΗΝΑΣ", "словарь", "İSTANBUL", "СЛОВАРЬ «исходник»", "без совпадений"]
    source.write_text("".join(json.dumps({"text": text}, ensure_ascii=False) + "\n" for text in texts), encoding="utf-8")
    try:
        assert build(source, sidecar) == 5
    except sqlite3.OperationalError as error:
        if "fts5" in str(error).lower() or "tokenizer" in str(error).lower():
            pytest.skip("SQLite build does not provide the optional FTS5 trigram prototype")
        raise
    with sqlite3.connect(sidecar) as db, source.open("rb") as stream:
        def candidate_text(query):
            output = []
            for (off,) in indexed_offsets(db, [query], query, ""):
                stream.seek(off)
                output.append(json.loads(stream.readline())["text"])
            return output
        assert candidate_text("istanbul") == ["ΑΘΗΝΑΣ", "İSTANBUL"]
        assert candidate_text("словарь") == texts[:4]
    for query in ("αθηνασ", "ΑΘΗΝΑΣ", "İSTANBUL", "\u00a0словарь"):
        expected, _ = search(source, query)
        actual, stats = search(source, query, sidecar=sidecar)
        assert actual == expected and stats["mode"] == "scan"


@pytest.mark.parametrize("unsupported", [False, True])
def test_wide_candidates_switch_to_full_scan_before_scoring(tmp_path, unsupported):
    source, sidecar = tmp_path / "copy.jsonl", tmp_path / "index.sqlite"
    rows = [
        {"id": i, "text": ("π " if unsupported and i < 80 else "") + ("обычный" if i < 250 else "особенный")}
        for i in range(600)
    ]
    content = "".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows)
    source.write_text(content, encoding="utf-8")
    try:
        assert build(source, sidecar) == 600
    except sqlite3.OperationalError as error:
        if "fts5" in str(error).lower() or "tokenizer" in str(error).lower():
            pytest.skip("SQLite build does not provide the optional FTS5 trigram prototype")
        raise
    before = sidecar.read_bytes()
    for query in ("обычный", "отсутствующий"):
        actual, stats = search(source, query, sidecar=sidecar)
        expected, _ = search(source, query)
        assert actual == expected
        if query == "обычный" or unsupported:
            assert stats == {"mode": "scan", "rows_examined": len(rows)}
        else:
            assert stats == {"mode": "fts5", "rows_examined": 0}
    assert sidecar.read_bytes() == before and source.read_text(encoding="utf-8") == content


def test_invalid_candidate_offset_falls_back(tmp_path):
    source, sidecar = tmp_path / "copy.jsonl", tmp_path / "index.sqlite"
    source.write_text(json.dumps({"text": "совпадение"}) + "\n", encoding="utf-8")
    try:
        assert build(source, sidecar) == 1
    except sqlite3.OperationalError as error:
        if "fts5" in str(error).lower() or "tokenizer" in str(error).lower():
            pytest.skip("SQLite build does not provide the optional FTS5 trigram prototype")
        raise
    with sqlite3.connect(sidecar) as db:
        db.execute("UPDATE offsets SET off = ?", (source.stat().st_size,))
    expected, _ = search(source, "совпадение")
    actual, stats = search(source, "совпадение", sidecar=sidecar)
    assert actual == expected and stats["mode"] == "scan"
