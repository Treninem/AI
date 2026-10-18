"""Source-preview contract using public excerpts, including false queries."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.knowledge_pack.article_evidence_index import build_index
from tools.knowledge_pack.neutral_source_preview import (
    NOTICE, _is_unsolicited_historical_speculation,
    prepare_indexed_source_preview, prepare_source_preview,
)


FIXTURE = Path(__file__).resolve().parents[1] / "benchmarks" / "knowledge" / "fixtures" / "evidence_entailment_third_set.json"


class SourcePreviewTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.fixture = json.loads(FIXTURE.read_text(encoding="utf-8"))

    def test_wrong_questions_remain_plain_unverified_quotes(self) -> None:
        cases = {case["id"]: case for case in self.fixture["cases"]}
        for case_id, required_text in (("salt_above_fresh", "пресная вода плавает"),
                                       ("mercury_hottest", "Венера")):
            with self.subTest(case=case_id):
                preview = prepare_source_preview(cases[case_id]["query"], self.fixture["articles"])
                self.assertIsNotNone(preview)
                self.assertEqual("unknown", preview["verification"])
                self.assertEqual(NOTICE, preview["notice"])
                self.assertIn(required_text, preview["excerpt_plain_text"])
                self.assertTrue(preview["source_url"].startswith("https://"))
                self.assertNotIn("answer", preview)

    def test_requires_attributed_exact_source_quote(self) -> None:
        article = {"title": "Марс", "source_url": "https://example.org/mars",
                   "attribution": "Public source", "license": "Public-domain test",
                   "passages": ["Марс имеет два естественных спутника: Фобос и Деймос."]}
        question = "Марс имеет два естественных спутника?"
        self.assertIsNotNone(prepare_source_preview(question, [article]))
        for key, value in (("source_url", "http://example.org/mars"),
                           ("source_url", "https://invalid@example.org/mars"),
                           ("attribution", ""), ("license", "")):
            altered = dict(article, **{key: value})
            self.assertIsNone(prepare_source_preview(question, [altered]))

    def test_rejects_unbounded_candidate_input(self) -> None:
        with self.assertRaises(ValueError):
            prepare_source_preview("Марс имеет два спутника?", ({} for _ in range(65)))

    def test_question_specific_term_blocks_unrelated_quote(self) -> None:
        base = {"title": "Вода", "source_url": "https://example.org/water",
                "attribution": "Public test source", "license": "Public-domain test"}
        question = "Есть ли запах у чистой воды при нормальных условиях?"
        conductivity = dict(base, passages=[
            "При нормальных условиях очень чистая вода имеет низкую электропроводность."])
        self.assertIsNone(prepare_source_preview(question, [conductivity]))
        odor = dict(base, passages=[
            "При нормальных условиях чистая вода не имеет запаха и вкуса."])
        preview = prepare_source_preview("Чистая вода при нормальных условиях не имеет запаха?", [odor])
        self.assertIsNotNone(preview)
        self.assertEqual("unknown", preview["verification"])
        self.assertIn("запаха", preview["excerpt_plain_text"])

    def test_qualifier_stays_with_its_noun_in_source_quote(self) -> None:
        mars = {"title": "Марс", "source_url": "https://example.org/mars",
                "attribution": "Public test source", "license": "Public-domain test",
                "passages": ["Разломы привели к эрозии вследствие высвобождения "
                             "подземных вод и затоплению жидкой лавой."]}
        question = "Почему на Марсе есть жидкая вода?"
        self.assertIsNone(prepare_source_preview(question, [mars]))
        mars["passages"] = ["Жидкая вода на Марсе может существовать "
                            "временно вследствие высокого содержания солей."]
        preview = prepare_source_preview(question, [mars])
        self.assertIsNotNone(preview)
        self.assertEqual("unknown", preview["verification"])

    def test_old_interpretation_is_not_previewed_as_present_fact(self) -> None:
        mars = {"title": "Марс", "source_url": "https://example.org/mars",
                "attribution": "Public test source", "license": "Public-domain test",
                "passages": ["Тёмные линии на Марсе интерпретировались некоторыми "
                             "наблюдателями как каналы для жидкой воды."]}
        self.assertIsNone(prepare_source_preview("Есть ли жидкая вода на Марсе?", [mars]))
        self.assertFalse(_is_unsolicited_historical_speculation(
            "Как раньше интерпретировали каналы на Марсе?", mars["passages"][0]))

    def test_indexed_quote_is_checked_against_read_only_source_row(self) -> None:
        article = {"id": "mars-public", "title": "Марс", "source_url": "https://example.org/mars",
                   "attribution": "Public source", "license": "Public-domain test",
                   "passages": ["Марс имеет два естественных спутника: Фобос и Деймос."]}
        with tempfile.TemporaryDirectory(dir=FIXTURE.parents[3] / ".ci") as directory:
            db_path = Path(directory) / "preview.sqlite3"
            build_index(db_path, [article])
            question = "Марс имеет два естественных спутника?"
            preview = prepare_indexed_source_preview(question, db_path)
            self.assertIsNotNone(preview)
            self.assertEqual("unknown", preview["verification"])
            forged = {"id": article["id"], "title": article["title"],
                      "source_url": article["source_url"], "attribution": article["attribution"],
                      "license": article["license"], "excerpt": "Марс имеет три спутника."}
            with patch("tools.knowledge_pack.neutral_source_preview.select_indexed_evidence",
                       return_value=forged):
                self.assertIsNone(prepare_indexed_source_preview(question, db_path))


if __name__ == "__main__":
    unittest.main()
