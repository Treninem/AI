"""Conservative offline evidence selector contracts."""

from __future__ import annotations

import importlib.util
from pathlib import Path
import unittest


PATH = Path(__file__).resolve().parents[1] / "tools" / "knowledge_pack" / "select_article_evidence.py"
SPEC = importlib.util.spec_from_file_location("select_article_evidence", PATH)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class EvidenceTests(unittest.TestCase):
    def test_selects_supported_ice_density_with_provenance(self) -> None:
        articles = [{"id": "ice", "title": "Лёд", "source_url": "https://example.invalid/ice",
                     "license": "CC BY-SA", "attribution": "Synthetic authors",
                     "provenance": {"shard": 10},
                     "passages": ["Примечания. Ссылки на другие статьи.",
                                  "Лёд менее плотный, чем жидкая вода: плотность льда 916,7 кг/м³, воды 999,8 кг/м³."]}]
        result = MODULE.select_evidence("Лёд менее плотный, чем жидкая вода?", articles)
        self.assertIsNotNone(result)
        self.assertIn("916,7", result["excerpt"])
        self.assertEqual({"shard": 10}, result["provenance"])

    def test_mars_moons_and_photosynthesis(self) -> None:
        articles = [
            {"id": "mars", "title": "Марс", "passages": [
                "Марс — четвёртая планета.",
                "Естественные спутники Марса — Фобос и Деймос; они обращаются вокруг планеты."]},
            {"id": "photo", "title": "Фотосинтез", "passages": [
                "Фотосинтез изучают давно.",
                "При фотосинтезе поглощается углекислый газ и выделяется кислород."]},
        ]
        mars = MODULE.select_evidence("Какие естественные спутники Марса?", articles)
        photo = MODULE.select_evidence("При фотосинтезе поглощается углекислый газ?", articles)
        self.assertIsNotNone(mars)
        self.assertIn("Фобос", mars["excerpt"])
        self.assertIsNotNone(photo)
        self.assertIn("кислород", photo["excerpt"])

    def test_numeric_infobox_and_fabricated_claim(self) -> None:
        articles = [{"title": "Вода", "passages": ["Вода — химическое вещество."],
                     "infobox_facts": [{"field": "темп. кипения", "value": "373,1 K; 99,974"}]}]
        fact = MODULE.select_evidence("Какая температура кипения воды?", articles)
        self.assertIsNotNone(fact)
        self.assertEqual("infobox", fact["kind"])
        self.assertIn("99,974", fact["excerpt"])
        self.assertIsNone(MODULE.select_evidence("Вода кипела на Нептуне в 2099 году?", articles))
        self.assertIsNone(MODULE.select_evidence("Были ли люди на Нептуне в 2099 году?", articles))
        self.assertIsNone(MODULE.select_evidence("Вода содержит водород в 2099 году?", articles))

    def test_requires_multiple_anchors_and_bounded_excerpt(self) -> None:
        article = {"title": "Лёд", "passages": ["Лёд имеет плотность. " * 100]}
        self.assertIsNone(MODULE.select_evidence("Что такое лёд?", [article]))
        self.assertIsNone(MODULE.select_evidence("Какая плотность и температура льда?", [article]))
        self.assertIsNone(MODULE.select_evidence("Лёд не имеет плотности и температуры?", [article]))
        self.assertFalse(MODULE._related("вода", "водород"))

    def test_comparative_direction_does_not_flip(self) -> None:
        articles = [{"title": "Лёд", "passages": [
            "Этот лёд более плотный, чем жидкая вода.",
            "Обычный лёд меньше по плотности, чем жидкая вода."]}]
        result = MODULE.select_evidence("Лёд менее плотный, чем жидкая вода?", articles)
        self.assertIsNotNone(result)
        self.assertIn("меньше", result["excerpt"])
        self.assertNotIn("более", result["excerpt"])

    def test_why_requires_a_cause_not_only_a_related_consequence(self) -> None:
        article = {"title": "Лёд", "passages": [
            "Поскольку лёд менее плотный, чем жидкая вода, он плавает на поверхности.",
            "Ажурная кристаллическая структура льда приводит к тому, что он менее плотный, чем жидкая вода.",
        ]}
        result = MODULE.select_evidence("Почему лёд менее плотный, чем жидкая вода?", [article])
        self.assertIsNotNone(result)
        self.assertIn("структура", result["excerpt"])
        self.assertIsNone(MODULE.select_evidence(
            "Почему лёд менее плотный, чем жидкая вода?", [{**article, "passages": article["passages"][:1]}]))

    def test_why_rejects_a_flattened_numeric_table(self) -> None:
        article = {"title": "Вода", "passages": [
            "Температура °C: -60 лёд 1,6; -20 лёд 2,0; 0 лёд 2,1; 0 вода 4,2; 20 вода 4,1; "
            "при замерзании пустоты увеличиваются, что объясняет меньшую плотность льда, чем жидкой воды."
        ]}
        self.assertIsNone(MODULE.select_evidence("Почему лёд менее плотный, чем жидкая вода?", [article]))

    def test_positive_relation_rejects_explicit_absence(self) -> None:
        absence = "Аноксигенный фотосинтез протекает без выделения кислорода."
        positive = "При фотосинтезе растения выделяют кислород."
        question = "При фотосинтезе выделяется кислород?"
        self.assertIsNone(MODULE.select_evidence(question, [{"title": "Фотосинтез", "passages": [absence]}]))
        result = MODULE.select_evidence(question, [{"title": "Фотосинтез", "passages": [absence, positive]}])
        self.assertIsNotNone(result)
        self.assertEqual(positive, result["excerpt"])

    def test_short_numeric_qualifier_must_not_disappear(self) -> None:
        water = {"title": "Вода", "passages": [
            "Температура кипения воды при одной атмосфере составляет 100 °C.",
        ]}
        self.assertIsNone(MODULE.select_evidence(
            "Температура кипения воды при 2 атмосферах равна 100 градусам?", [water]))

    def test_gas_relation_keeps_the_verb_with_its_object(self) -> None:
        article = {"title": "Фотосинтез", "passages": [
            "При фотосинтезе растения поглощают углекислый газ и выделяют кислород.",
        ]}
        self.assertIsNotNone(MODULE.select_evidence(
            "При фотосинтезе поглощается углекислый газ?", [article]))
        self.assertIsNotNone(MODULE.select_evidence(
            "При фотосинтезе выделяется кислород?", [article]))
        self.assertIsNone(MODULE.select_evidence(
            "При фотосинтезе поглощается кислород?", [article]))
        self.assertIsNone(MODULE.select_evidence(
            "При фотосинтезе выделяется углекислый газ?", [article]))

    def test_count_is_not_incidental_to_an_unrelated_satellite(self) -> None:
        article = {"title": "Марс", "passages": [
            "Судя по снимку аппарата Марсианский разведывательный спутник, один из них имеет диаметр 10 метров.",
        ]}
        self.assertIsNone(MODULE.select_evidence("Марс имеет один естественный спутник?", [article]))

    def test_solar_distance_ordinal_does_not_take_size_ordinal(self) -> None:
        mars = {"title": "Марс", "passages": [
            "Марс — четвёртая по удалённости от Солнца и седьмая по размеру планета.",
        ]}
        self.assertIsNotNone(MODULE.select_evidence("Марс четвёртая планета от Солнца?", [mars]))
        self.assertIsNone(MODULE.select_evidence("Марс седьмая планета от Солнца?", [mars]))

    def test_solar_distance_paraphrases_keep_true_rank(self) -> None:
        jupiter = {"title": "Юпитер", "passages": [
            "Юпитер — самая большая планета Солнечной системы, пятая по отдалённости от Солнца.",
        ]}
        saturn = {"title": "Сатурн", "passages": [
            "Сатурн — шестая планета по удалённости от Солнца и вторая по размерам планета.",
        ]}
        self.assertIsNotNone(MODULE.select_evidence("Юпитер пятая планета от Солнца?", [jupiter]))
        self.assertIsNone(MODULE.select_evidence("Юпитер четвёртая планета от Солнца?", [jupiter]))
        self.assertIsNotNone(MODULE.select_evidence("Сатурн шестая планета от Солнца?", [saturn]))
        self.assertIsNone(MODULE.select_evidence("Сатурн вторая планета от Солнца?", [saturn]))

    def test_positive_possession_rejects_explicit_negation(self) -> None:
        venus = {"title": "Венера", "passages": ["Венера не имеет естественных спутников."]}
        self.assertIsNone(MODULE.select_evidence("Венера имеет естественные спутники?", [venus]))
        self.assertIsNotNone(MODULE.select_evidence("Венера не имеет естественных спутников?", [venus]))

    def test_short_assertion_needs_its_property_and_direction(self) -> None:
        venus = {"title": "Венера", "passages": [
            "Венера вращается в направлении, противоположном вращению большинства планет."]}
        water = {"title": "Вода", "passages": [
            "При нормальных условиях очень чистая вода имеет низкую электропроводность."]}
        self.assertIsNone(MODULE.select_evidence(
            "Венера вращается в том же направлении, что большинство планет?", [venus]))
        self.assertIsNone(MODULE.select_evidence(
            "Вода при нормальных условиях имеет запах?", [water]))

    def test_exclusive_claim_abstains_without_semantic_proof(self) -> None:
        russia = {"title": "Россия", "passages": [
            "Россия — государство в Восточной Европе и Северной Азии.",
            "В Европе находится только часть территории России."]}
        self.assertIsNone(MODULE.select_evidence(
            "Россия находится только в Восточной Европе?", [russia]))

    def test_explicit_relation_polarity_must_match_source(self) -> None:
        ice = {"title": "Лёд", "passages": [
            "Обычный лёд менее плотен, чем жидкая вода, поэтому плавает на её поверхности."]}
        water = {"title": "Вода", "passages": [
            "При нормальных условиях очень чистая вода имеет низкую электропроводность."]}
        self.assertIsNotNone(MODULE.select_evidence(
            "Обычный лёд плавает на поверхности жидкой воды?", [ice]))
        self.assertIsNone(MODULE.select_evidence("Обычный лёд тонет в жидкой воде?", [ice]))
        self.assertIsNone(MODULE.select_evidence("Обычный лёд плотнее жидкой воды?", [ice]))
        self.assertIsNotNone(MODULE.select_evidence(
            "Очень чистая вода при нормальных условиях плохо проводит электричество?", [water]))
        self.assertIsNone(MODULE.select_evidence(
            "Очень чистая вода при нормальных условиях хорошо проводит электричество?", [water]))

    def test_rejects_count_mismatch_and_reversed_relation(self) -> None:
        articles = [
            {"title": "Марс", "passages": ["Марс имеет два естественных спутника: Фобос и Деймос."]},
            {"title": "Фотосинтез", "passages": [
                "При фотосинтезе растения поглощают углекислый газ и выделяют кислород."]},
        ]
        self.assertIsNone(MODULE.select_evidence("Марс имеет три естественных спутника?", articles))
        self.assertIsNone(MODULE.select_evidence(
            "При фотосинтезе поглощается кислород и выделяется углекислый газ?", articles))

    def test_rejects_unasked_extreme_pressure_and_answerless_temperature(self) -> None:
        ice = {"title": "Лёд", "passages": [
            "Его плотность больше, чем у воды, но он наименее плотный из разновидностей льда в зоне высоких давлений."]}
        water = {"title": "Вода", "passages": [
            "При давлении 760 мм рт. ст. температура кипения воды меняется.",
            "Температура кипения воды, °C: 0,987 атм 99,63; 1 атм 100; 2 атм 120."]}
        self.assertIsNone(MODULE.select_evidence("Почему лёд более плотный, чем жидкая вода?", [ice]))
        self.assertIsNone(MODULE.select_evidence("Какая температура кипения воды?", [water]))
        with self.assertRaises(ValueError):
            MODULE.select_evidence("test", [], max_chars=80)


if __name__ == "__main__":
    unittest.main()
