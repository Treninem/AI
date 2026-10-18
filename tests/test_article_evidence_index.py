"""Contracts for the disposable article-to-evidence shortlist."""

from __future__ import annotations

from contextlib import closing
from pathlib import Path
import sqlite3
import tempfile
import unittest

from tools.knowledge_pack.article_evidence_index import build_index, select_indexed_evidence

TEST_TMP_ROOT = Path(__file__).resolve().parents[1] / ".ci"


class ArticleEvidenceIndexTests(unittest.TestCase):
    def test_shortlist_keeps_source_and_rejects_false_count(self) -> None:
        with tempfile.TemporaryDirectory(dir=TEST_TMP_ROOT) as tmp:
            path = Path(tmp) / "articles.sqlite3"
            articles = [
                {"id": "mars", "title": "Марс", "source_url": "https://example.invalid/mars",
                 "provenance": {"revision": 1},
                 "passages": ["Марс имеет два естественных спутника: Фобос и Деймос."]},
                {"id": "water", "title": "Вода", "passages": ["Вода — вещество."]},
            ]
            self.assertEqual(2, build_index(path, articles))
            with closing(sqlite3.connect(path)) as db:
                bounds = db.execute("SELECT first_sentence_rowid, last_sentence_rowid "
                                    "FROM article WHERE id='mars'").fetchone()
                self.assertEqual((1, 1), bounds)
                self.assertEqual((2, 2), db.execute(
                    "SELECT first_sentence_rowid, last_sentence_rowid FROM article "
                    "WHERE id='water'").fetchone())
                plan = db.execute(
                    "EXPLAIN QUERY PLAN SELECT 1 FROM sentence "
                    "WHERE article_id=? AND kind='passage' "
                    "AND instr(content, ?) > 0 LIMIT 1",
                    ("mars", "Фобос"),
                ).fetchall()
                self.assertTrue(any("sentence_article_kind_lookup" in row[-1] for row in plan))
            answer = select_indexed_evidence("Какие естественные спутники Марса?", path)
            self.assertIsNotNone(answer)
            self.assertIn("Фобос", answer["excerpt"])
            self.assertEqual({"revision": 1}, answer["provenance"])
            relative = path.relative_to(Path.cwd())
            self.assertEqual(answer, select_indexed_evidence("Какие естественные спутники Марса?", relative))
            self.assertIsNone(select_indexed_evidence("Марс имеет три естественных спутника?", path))
            self.assertIsNone(select_indexed_evidence("Были ли люди на Нептуне в 2099 году?", path))
            with self.assertRaises(ValueError):
                build_index(path, [articles[0], {"title": "broken"}])
            self.assertIn("Фобос", select_indexed_evidence(
                "Какие естественные спутники Марса?", path)["excerpt"])

    def test_preserves_multi_topic_evidence_with_bounded_sentences(self) -> None:
        with tempfile.TemporaryDirectory(dir=TEST_TMP_ROOT) as tmp:
            path = Path(tmp) / "articles.sqlite3"
            build_index(path, [
                {"id": "ice", "title": "Лёд", "passages": [
                    "Лёд более плотный, чем вода, в зоне высоких давлений.",
                    "Ажурная структура обычного льда приводит к тому, что он менее плотный, чем жидкая вода." ]},
                {"id": "photo", "title": "Фотосинтез", "passages": [
                    "При фотосинтезе растения поглощают углекислый газ и выделяют кислород."]},
                {"id": "water", "title": "Вода", "infobox_facts": [
                    {"field": "темп. кипения", "value": "373,1 K; 99,974"}]},
            ])
            ice = select_indexed_evidence("Почему лёд менее плотный, чем жидкая вода?", path)
            self.assertIsNotNone(ice)
            self.assertIn("Ажурная", ice["excerpt"])
            self.assertIsNone(select_indexed_evidence("Почему лёд более плотный, чем жидкая вода?", path))
            water = select_indexed_evidence("Какая температура кипения воды?", path)
            self.assertIsNotNone(water)
            self.assertEqual("infobox", water["kind"])
            self.assertIsNone(select_indexed_evidence(
                "При фотосинтезе поглощается кислород и выделяется углекислый газ?", path))

    def test_article_id_guard_survives_an_overwide_rowid_range(self) -> None:
        with tempfile.TemporaryDirectory(dir=TEST_TMP_ROOT) as tmp:
            path = Path(tmp) / "articles.sqlite3"
            build_index(path, [
                {"id": "mars", "title": "Марс", "passages": [
                    "Марс имеет два естественных спутника: Фобос и Деймос."]},
                {"id": "other", "title": "Другая статья", "passages": [
                    "Марс имеет три естественных спутника: Фобос, Деймос и третий."]},
            ])
            with closing(sqlite3.connect(path)) as db:
                with db:
                    db.execute("UPDATE article SET last_sentence_rowid=2 WHERE id='mars'")
            result = select_indexed_evidence("Какие естественные спутники Марса?", path)
            self.assertIsNotNone(result)
            self.assertIn("два", result["excerpt"])
            self.assertNotIn("три", result["excerpt"])

    def test_missing_and_invalid_inputs_fail_closed(self) -> None:
        with tempfile.TemporaryDirectory(dir=TEST_TMP_ROOT) as tmp:
            path = Path(tmp) / "articles.sqlite3"
            with self.assertRaises(FileNotFoundError):
                select_indexed_evidence("Марс", path)
            with self.assertRaises(ValueError):
                build_index(path, [{"title": "Марс"}])
            self.assertFalse(path.exists())
            build_index(path, [{"id": "mars", "title": "Марс", "passages": []}])
            with closing(sqlite3.connect(path)) as db:
                self.assertEqual((None, None), db.execute(
                    "SELECT first_sentence_rowid, last_sentence_rowid FROM article").fetchone())
            with self.assertRaises(ValueError):
                select_indexed_evidence("Марс", path, max_candidates=0)

    def test_legacy_build_only_index_still_selects_without_bounds(self) -> None:
        with tempfile.TemporaryDirectory(dir=TEST_TMP_ROOT) as tmp:
            path = Path(tmp) / "legacy.sqlite3"
            with closing(sqlite3.connect(path)) as db:
                with db:
                    db.executescript("""
                        CREATE TABLE article(id TEXT PRIMARY KEY, title TEXT, metadata TEXT);
                        CREATE TABLE title_term(term TEXT, article_id TEXT);
                        CREATE TABLE sentence(article_id TEXT, kind TEXT, content TEXT);
                        CREATE VIRTUAL TABLE sentence_fts USING fts5(terms, content='');
                    """)
                    db.execute("INSERT INTO article VALUES (?, ?, ?)",
                               ("mars", "Марс", '{"title":"Марс","id":"mars"}'))
                    db.execute("INSERT INTO title_term VALUES (?, ?)", ("марс", "mars"))
                    cursor = db.execute("INSERT INTO sentence VALUES (?, ?, ?)",
                                        ("mars", "passage",
                                         "Марс имеет два естественных спутника: Фобос и Деймос."))
                    db.execute("INSERT INTO sentence_fts(rowid, terms) VALUES (?, ?)",
                               (cursor.lastrowid, "марс естествен спутник фобос деймос"))
            result = select_indexed_evidence("Какие естественные спутники Марса?", path)
            self.assertIsNotNone(result)
            self.assertIn("Фобос", result["excerpt"])


if __name__ == "__main__":
    unittest.main()
