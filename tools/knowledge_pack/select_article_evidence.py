"""Conservative, offline evidence selection from rendered MediaWiki articles.

This build-only experiment does not answer a question.  It returns one bounded
source excerpt, or None when the supplied articles do not support the query.
"""

from __future__ import annotations

import re
from typing import Any, Iterable


_WORD = re.compile(r"[а-яёa-z0-9]+", re.I)
_SENTENCE = re.compile(r"(?<=[.!?])\s+(?=[А-ЯЁA-Z])")
_STOP = {"почему", "какие", "какой", "какая", "какое", "есть", "ли", "это", "чем",
         "при", "для", "или", "что", "как", "где", "когда", "сколько", "его", "она",
         "оно", "они", "был", "была", "были", "будет", "можно", "также",
         "назови", "одним", "предложением"}
_ASSERTION_FILLER = {"имеет", "является", "находится"}
_SAME_DIRECTION = re.compile(r"\b(?:том\s+же|одном|одинаковом)\s+направлен", re.I)
_OPPOSITE_DIRECTION = re.compile(r"\bпротивоположн[а-я]*\s+направлен|"
                                 r"\bнаправлен[а-я]*,?\s+противоположн", re.I)
_POLARITY_PATTERNS = {
    "density": {
        "low": (r"\bменее\s+плот(?:н|ен)", r"\bменьш[а-я]*(?:\s+по)?\s+плотност"),
        "high": (r"\bболее\s+плот(?:н|ен)", r"\bплотнее\b",
                 r"\bбольш[а-я]*(?:\s+по)?\s+плотност"),
    },
    "floating": {
        "up": (r"\bплава[а-я]*\b", r"\bдерж[а-я]*\s+на\s+поверхност"),
        "down": (r"\bтон[а-я]*\b", r"\bпогружа[а-я]*\b"),
    },
    "conductivity": {
        "low": (r"\bнизк[а-я]*\s+электропроводност", r"\bплохо\s+провод[а-я]*\s+электр"),
        "high": (r"\bвысок[а-я]*\s+электропроводност", r"\bхорошо\s+провод[а-я]*\s+электр"),
    },
}
_NAV = ("примечания", "ссылки", "литература", "см. также", "библиография")
_LESS = {"менее", "меньше", "меньшей", "меньшую", "ниже", "низкая", "низкой"}
_MORE = {"более", "больше", "большей", "большую", "выше", "высокая", "высокой"}
_MEASURE = {"температура", "плотность", "масса", "длина", "высота", "скорость"}
_COUNTS = {
    "один": 1, "одна": 1, "одно": 1, "одного": 1,
    "два": 2, "две": 2, "двух": 2,
    "три": 3, "трех": 3, "трёх": 3,
    "четыре": 4, "четырех": 4, "четырёх": 4,
    "пять": 5, "шесть": 6, "семь": 7, "восемь": 8, "девять": 9, "десять": 10,
}
_RELATION_VERBS = ("поглощ", "выдел", "производ", "превращ", "увелич", "уменьш")
_EXTREME_PRESSURE = re.compile(r"(?:высок|низк)[а-я]*\s+давлен", re.I)
_CAUSE = re.compile(r"(?:из-за|вследствие|благодаря|по причине|обусловлен[а-я]*|"
                    r"привод[а-я]*\s+к|объясня[а-я]*|связан[а-я]*\s+с)", re.I)
_NEGATED_RELATION = re.compile(r"\b(?:без|не)\s+(?:выдел|поглощ|производ|превращ|увелич|уменьш)[а-я]*", re.I)
_NEGATED_POSSESSION = re.compile(r"\bне\s+име[а-я]*", re.I)
_SOLAR_DISTANCE_ORDINAL = re.compile(
    r"\b([а-я]+)(?:\s+планета)?\s+по\s+(?:удаленности|отдаленности)\s+от\s+солнц[а-я]*", re.I)
_ORDINAL_ROOTS = ("перв", "втор", "треть", "четверт", "пят", "шест", "седьм", "восьм", "девят", "десят")


def _words(value: str) -> list[str]:
    return [w.replace("ё", "е") for w in _WORD.findall(value.casefold())]


def _related(left: str, right: str) -> bool:
    if left == right:
        return True
    if (left in _LESS and right in _LESS) or (left in _MORE and right in _MORE):
        return True
    # Common final case vowels allow Марс/Марса and вода/воды while an exact
    # stem comparison keeps вода distinct from водород.
    endings = ("ами", "ями", "ого", "ему", "а", "ы", "е", "у", "и", "я")
    def stem(word: str) -> str:
        for ending in endings:
            if len(word) - len(ending) >= 3 and word.endswith(ending):
                return word[:-len(ending)]
        return word
    if stem(left) == stem(right):
        return True
    if len(left) >= 6 and len(right) >= 6 and left[:4] == right[:4]:
        adjective_endings = ("ая", "ой", "ый", "ий", "ое", "ого", "ому")
        if left.endswith(adjective_endings) and right.endswith(adjective_endings):
            return True
    # A five-letter shared prefix handles common inflections without matching
    # short false friends such as вода and водород.
    return len(left) >= 5 and len(right) >= 5 and left[:5] == right[:5]


def _matches(term: str, words: Iterable[str]) -> bool:
    return any(_related(term, word) for word in words)


def _explicit_polarities(value: str) -> dict[str, set[str]]:
    normalized = value.casefold().replace("ё", "е")
    return {axis: {polarity for polarity, patterns in alternatives.items()
                   if any(re.search(pattern, normalized) for pattern in patterns)}
            for axis, alternatives in _POLARITY_PATTERNS.items()}


def _contradicts_explicit_relation(query: dict[str, set[str]], snippet: str) -> bool:
    found = _explicit_polarities(snippet)
    # An explicit comparative/floating/conductivity assertion needs the same
    # single polarity in the source. Mixed or absent source polarity abstains.
    return any(requested and (len(requested) != 1 or found[axis] != requested)
               for axis, requested in query.items())


def _title_in_query(title: str, query_words: list[str]) -> bool:
    title_words = [w for w in _words(title) if len(w) >= 3]
    return bool(title_words) and all(_matches(word, query_words) for word in title_words)


def _anchors(query_words: list[str], title: str) -> list[str]:
    title_words = _words(title)
    return list(dict.fromkeys(w for w in query_words if w not in _STOP
                              and (len(w) >= 3 or w.isdecimal()) and not _matches(w, title_words)))


def _score(text: str, anchors: list[str]) -> tuple[int, int]:
    words = _words(text)
    matched = sum(_matches(anchor, words) for anchor in anchors)
    numeric = sum(anchor.isdecimal() and anchor in words for anchor in anchors)
    return matched, numeric


def _supports_gas_relation(query_words: list[str], snippet_words: list[str]) -> bool:
    """Keep absorb/emit attached to the named gas in one local clause."""
    relation = next((root for root in ("поглощ", "выдел")
                     if any(word.startswith(root) for word in query_words)), "")
    gas = "углекисл" if any(word.startswith("углекисл") for word in query_words) else (
        "кислород" if any(word.startswith("кислород") for word in query_words) else "")
    if not relation or not gas:
        return True
    for index, word in enumerate(snippet_words):
        if not word.startswith(relation):
            continue
        clause: list[str] = []
        for next_word in snippet_words[index + 1:index + 8]:
            if any(next_word.startswith(root) for root in _RELATION_VERBS):
                break
            clause.append(next_word)
        if gas == "углекисл":
            if any(w.startswith("углекисл") for w in clause) and any(w.startswith("газ") for w in clause):
                return True
        elif any(w.startswith("кислород") for w in clause):
            return True
    return False


def _supports_solar_distance_ordinal(query_words: list[str], snippet: str) -> bool:
    """Do not confuse a planet's distance rank with its size rank."""
    if not (_matches("планета", query_words) and _matches("солнце", query_words)):
        return True
    requested = next((root for root in _ORDINAL_ROOTS
                      if any(word.startswith(root) for word in query_words)), "")
    if not requested:
        return True
    match = _SOLAR_DISTANCE_ORDINAL.search(snippet.casefold().replace("ё", "е"))
    return bool(match and match.group(1).startswith(requested))


def select_evidence(query: str, articles: Iterable[dict[str, Any]],
                    max_chars: int = 700) -> dict[str, Any] | None:
    """Select one short source excerpt only when explicit query terms support it.

    The caller supplies article candidates; this does not replace a full-pack
    index. No generated answer or claim of entailment is implied by a match.
    """
    if max_chars < 120 or max_chars > 1800:
        raise ValueError("max_chars must be between 120 and 1800")
    query_words = _words(query)
    if not query_words:
        return None
    asks_why = "почему" in query_words
    query_polarities = _explicit_polarities(query)
    # Token overlap cannot establish an exclusive claim. A source saying
    # "only a part" must never support "only in Eastern Europe".
    if "только" in query_words:
        return None
    # A token-overlap selector cannot prove who absorbs and who emits when a
    # question asserts two relations. Keep this case for a future verifier.
    if sum(any(word.startswith(root) for word in query_words) for root in _RELATION_VERBS) >= 2:
        return None
    query_counts = {_COUNTS[word] for word in query_words if word in _COUNTS}
    best: tuple[tuple[int, int, int, int], dict[str, Any]] | None = None
    for article in articles:
        title = article.get("title")
        if not isinstance(title, str) or not _title_in_query(title, query_words):
            continue
        # Generic copula/possession verbs cannot stand in for the fact being
        # asked about (for example, "has" must not replace "has an odor").
        anchors = [word for word in _anchors(query_words, title)
                   if word not in _ASSERTION_FILLER]
        if len(anchors) < 2:
            continue
        required = max(2, min(3, len(anchors)))
        numeric_anchors = {w for w in anchors if w.isdecimal()}
        negated_query = "не" in query_words
        asks_less = any(w in _LESS for w in query_words)
        asks_more = any(w in _MORE for w in query_words)
        asks_measurement = any(_matches(m, query_words) for m in _MEASURE)
        asks_temperature = _matches("температура", query_words)
        candidates: list[tuple[str, str]] = []
        for passage in article.get("passages", []):
            if not isinstance(passage, str):
                continue
            for sentence in _SENTENCE.split(passage):
                candidates.append((sentence.strip(), "passage"))
        for fact in article.get("infobox_facts", []):
            if isinstance(fact, dict):
                candidates.append((f"{fact.get('field', '')}: {fact.get('value', '')}", "infobox"))
        for snippet, kind in candidates:
            if not snippet or len(snippet) > max_chars or any(snippet.casefold().startswith(n) for n in _NAV):
                continue
            if _SAME_DIRECTION.search(query) and _OPPOSITE_DIRECTION.search(snippet):
                continue
            if _contradicts_explicit_relation(query_polarities, snippet):
                continue
            # A sentence that merely repeats the observation can explain a
            # consequence of it, not its cause. For why-questions require an
            # explicit causal construction before offering even an excerpt.
            if asks_why and not _CAUSE.search(snippet):
                continue
            if asks_why and kind == "passage" and len(re.findall(r"\d+(?:[.,]\d+)?", snippet)) >= 8:
                # A flattened table can absorb a later causal sentence while
                # losing which numbers belong to which row.
                continue
            if negated_query and "не" not in _words(snippet):
                continue
            if not negated_query and _NEGATED_RELATION.search(snippet):
                continue
            if not negated_query and _NEGATED_POSSESSION.search(snippet):
                continue
            if _EXTREME_PRESSURE.search(snippet) and not any(w.startswith("давлен") for w in query_words):
                continue
            if asks_temperature and not (any(char.isdigit() for char in snippet) and
                                         ("°" in snippet or re.search(r"\bK\b", snippet))):
                continue
            if asks_temperature and kind == "passage" and len(re.findall(r"\d+(?:[.,]\d+)?", snippet)) > 2:
                # A flattened table with many values has lost row/column
                # alignment, so no single temperature is safely attributable.
                continue
            snippet_words = _words(snippet)
            if not _supports_gas_relation(query_words, snippet_words):
                continue
            if not _supports_solar_distance_ordinal(query_words, snippet):
                continue
            if query_counts and not query_counts.issubset({_COUNTS[w] for w in snippet_words if w in _COUNTS}):
                continue
            if (asks_less and any(w in _MORE for w in snippet_words)) or (
                asks_more and any(w in _LESS for w in snippet_words)
            ):
                continue
            score_text = re.sub(r"^темп\.", "температура", snippet, flags=re.I) if kind == "infobox" else snippet
            matched, numeric = _score(score_text, anchors)
            if matched < required or (numeric_anchors and numeric != len(numeric_anchors)):
                continue
            if query_counts and matched < len(anchors):
                # A count next to a related noun is not proof that the count
                # describes the relation asserted by the entire question.
                continue
            # Prefer answer-dense, short excerpts; a title match alone never
            # scores as evidence. Ties retain input order for reproducibility.
            measurement_fact = int(asks_measurement and kind == "infobox" and any(c.isdigit() for c in snippet))
            ranking = (matched, numeric, measurement_fact, -len(snippet))
            if best is None or ranking > best[0]:
                best = (ranking, {
                    "id": article.get("id"), "title": title,
                    "source_url": article.get("source_url"),
                    "license": article.get("license"),
                    "attribution": article.get("attribution"),
                    "provenance": article.get("provenance"),
                    "kind": kind, "excerpt": snippet,
                    "matched_terms": matched,
                })
    return best[1] if best else None
