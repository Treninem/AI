import json
import sqlite3

import pytest

from tools.storage.knowledge_fts5_prototype import build, search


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
