"""Safety checks for the offline MediaWiki passage-rendering candidate."""

from __future__ import annotations

import importlib.util
from pathlib import Path
import unittest


MODULE_PATH = Path(__file__).resolve().parents[1] / "tools" / "knowledge_pack" / "render_article_passages.py"
SPEC = importlib.util.spec_from_file_location("render_article_passages", MODULE_PATH)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class RenderArticlePassagesTests(unittest.TestCase):
    def test_preserves_measurement_and_provenance_without_markup(self) -> None:
        record = {
            "id": "synthetic:ice", "title": "Лёд", "source_url": "https://example.invalid/ice",
            "source_version": "synthetic", "license": "CC BY-SA 4.0",
            "attribution": "Synthetic contributors", "verification_status": "source",
            "provenance": {"fixture": True},
            "content": (
                "{{Вещество|изображение=ice.jpg|хим. формула=H2O|плотность=0,9167"
                "|температура плавления=0<ref name='measurement'/>}}\n"
                "'''Лёд''' — [[вода]] в твёрдом состоянии."
                "<ref>служебная ссылка {{Wayback|url=http://example.invalid}} </ref> "
                "[[Файл:ice.jpg|thumb|служебная подпись]] "
                "Его плотность меньше плотности жидкой воды.\n\n"
                "[[Категория:Вода]] Второй абзац. "
                "{{книга|название=Справочник|год=2001|страницы=12|номер=4|издательство=Тест}}"
            ),
        }
        rendered = MODULE.render_record(record, max_chars=100)
        body = " ".join(rendered["passages"])
        self.assertEqual(record["id"], rendered["id"])
        self.assertEqual(record["source_url"], rendered["source_url"])
        self.assertEqual(record["provenance"], rendered["provenance"])
        self.assertIn("Лёд — вода", body)
        self.assertIn("меньше плотности", body)
        self.assertNotIn("служебная ссылка", body)
        self.assertNotIn("служебная подпись", body)
        self.assertNotIn("Категория", body)
        self.assertTrue(any(f["field"] == "плотность" and f["value"] == "0,9167" for f in rendered["infobox_facts"]))
        self.assertTrue(all(f["template"] == "Вещество" for f in rendered["infobox_facts"]))
        self.assertTrue(all(len(p) <= 100 for p in rendered["passages"]))

    def test_rejects_invalid_records_and_limits(self) -> None:
        with self.assertRaises(ValueError):
            MODULE.render_record({"title": "", "content": "some content"})
        with self.assertRaises(ValueError):
            MODULE.render_record({"title": "Тест", "content": "Данные"}, max_chars=79)

    def test_nested_media_links_do_not_abort_or_leak_caption(self) -> None:
        record = {
            "id": "synthetic:nested-media", "title": "Тест",
            "content": "Начало [[Файл:outer.jpg|thumb|[[Файл:Votic people.svg|справа|20px]]]] конец.",
        }
        rendered = MODULE.render_record(record)
        self.assertEqual(["Начало конец."], rendered["passages"])

    def test_missing_build_dependency_fails_closed(self) -> None:
        parser = MODULE.mwparserfromhell
        try:
            MODULE.mwparserfromhell = None
            with self.assertRaisesRegex(RuntimeError, "mwparserfromhell is required"):
                MODULE.render_record({"title": "Тест", "content": "Данные"})
        finally:
            MODULE.mwparserfromhell = parser


if __name__ == "__main__":
    unittest.main()
