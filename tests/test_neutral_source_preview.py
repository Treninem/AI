"""Source-preview contract using public excerpts, including false queries."""

from __future__ import annotations

import json
import unittest
from pathlib import Path

from tools.knowledge_pack.neutral_source_preview import NOTICE, prepare_source_preview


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


if __name__ == "__main__":
    unittest.main()
