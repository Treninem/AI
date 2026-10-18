"""Build-only, non-answering preview of a short attributed source excerpt.

This does not establish that the source supports the question. In particular,
the lexical selector can return a passage that contradicts the question.
Consumers must render the excerpt as untrusted, selectable plain text.
"""

from __future__ import annotations

import json
import re
import sqlite3
from contextlib import closing
from itertools import islice
from pathlib import Path
from typing import Any, Iterable
from urllib.parse import urlsplit

from .article_evidence_index import select_indexed_evidence
from .select_article_evidence import (
    _ASSERTION_FILLER, _anchors, _matches, _related, _words, select_evidence,
)


NOTICE = "Найден фрагмент источника. Он может не подтверждать формулировку вопроса."
_HISTORICAL_QUERY = re.compile(r"\b(?:раньше|ранее|истор\w*|в прошлом|считали|полагали|интерпретировали)\b", re.I)
_PAST_SPECULATION = re.compile(r"\b(?:интерпретиров\w*|предполагал\w*|считалось|полагал\w*)\b", re.I)


def _is_unsolicited_historical_speculation(query: str, excerpt: str) -> bool:
    """Do not present an old interpretation as evidence for a current question.

    This is a conservative preview filter, not a statement that the source is
    false or that any remaining quote verifies the question.
    """
    return bool(_PAST_SPECULATION.search(excerpt) and not _HISTORICAL_QUERY.search(query))


def _keeps_qualified_nouns_together(anchors: list[str], words: list[str]) -> bool:
    """Avoid binding a question's adjective to a different source noun.

    This is a narrow relevance check, not a grammar parser or truth verifier.
    A quoted phrase may inflect, but its qualifier and noun must stay adjacent.
    """
    adjective_endings = ("ая", "яя", "ое", "ее", "ый", "ий", "ой", "ые", "ие",
                         "ого", "его", "ому", "ему", "ую", "юю", "ых", "их")
    for qualifier, noun in zip(anchors, anchors[1:]):
        if not qualifier.endswith(adjective_endings) or noun.endswith(adjective_endings):
            continue
        if not any(_related(qualifier, word) and _related(noun, words[index + 1])
                   for index, word in enumerate(words[:-1])):
            return False
    return True


def _covers_question_terms(query: str, title: str, excerpt: str) -> bool:
    """Prefer abstention when a quote misses too much of the question.

    This checks relevance only. It cannot establish support, negation, or
    whether a relation is in the right direction.
    """
    anchors = [word for word in _anchors(_words(query), title)
               if word not in _ASSERTION_FILLER]
    if len(anchors) < 2:
        return False
    words = _words(excerpt)
    # The leading content term is often the actual subject of a question.
    # Without it, generic context words can make an unrelated quote look close.
    if not _matches(anchors[0], words):
        return False
    matched = sum(_matches(anchor, words) for anchor in anchors)
    return (matched * 3 >= len(anchors) * 2
            and _keeps_qualified_nouns_together(anchors, words)
            and not _is_unsolicited_historical_speculation(query, excerpt))


def _plain_preview(evidence: dict[str, Any], max_chars: int) -> dict[str, Any] | None:
    excerpt = evidence["excerpt"]
    url = evidence.get("source_url")
    title = evidence.get("title")
    attribution = evidence.get("attribution")
    license_name = evidence.get("license")
    if not all(isinstance(value, str) and value.strip()
               for value in (excerpt, url, title, attribution, license_name)):
        return None
    parsed = urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
        return None
    if len(excerpt) > max_chars or any(ord(char) < 32 and char not in "\n\t" for char in excerpt):
        return None
    return {
        "kind": "source_preview", "verification": "unknown",
        "notice": NOTICE, "excerpt_plain_text": excerpt,
        "source_title": title, "source_url": url,
        "attribution": attribution, "license": license_name,
    }


def prepare_source_preview(query: str, articles: Iterable[dict[str, Any]],
                           max_chars: int = 500) -> dict[str, Any] | None:
    """Return plain source data with explicit uncertainty, or abstain.

    Callers must supply at most 64 already shortlisted articles. This bounded
    interface must not scan or materialize a full Knowledge pack.
    """
    if not 120 <= max_chars <= 700:
        raise ValueError("max_chars must be between 120 and 700")
    candidates = list(islice(articles, 65))
    if len(candidates) > 64:
        raise ValueError("source preview requires at most 64 shortlisted articles")
    evidence = select_evidence(query, candidates, max_chars=max_chars)
    if evidence is None:
        return None
    preview = _plain_preview(evidence, max_chars)
    if preview is None:
        return None
    excerpt = evidence["excerpt"]
    title, url = evidence["title"], evidence["source_url"]
    if not _covers_question_terms(query, title, excerpt):
        return None
    attribution, license_name = evidence["attribution"], evidence["license"]
    # The selector is a locator, not a trusted narrator. Validate the exact
    # quote against the supplied record before allowing a preview.
    for article in candidates:
        if (article.get("title") != title or article.get("source_url") != url
                or article.get("attribution") != attribution
                or article.get("license") != license_name):
            continue
        passages = [passage for passage in article.get("passages", [])
                    if isinstance(passage, str)]
        facts = [f"{fact.get('field', '')}: {fact.get('value', '')}"
                 for fact in article.get("infobox_facts", []) if isinstance(fact, dict)]
        if any(excerpt in passage for passage in passages + facts):
            return preview
    return None


def prepare_indexed_source_preview(query: str, path: Path,
                                   max_chars: int = 500) -> dict[str, Any] | None:
    """Read a bounded indexed candidate and verify its quote in the same DB."""
    if not 120 <= max_chars <= 700:
        raise ValueError("max_chars must be between 120 and 700")
    path = Path(path).resolve()
    evidence = select_indexed_evidence(query, path, max_chars=max_chars)
    if evidence is None:
        return None
    preview = _plain_preview(evidence, max_chars)
    if preview is None or not isinstance(evidence.get("id"), str):
        return None
    if not _covers_question_terms(query, evidence["title"], evidence["excerpt"]):
        return None
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
        row = db.execute("SELECT metadata FROM article WHERE id=?", (evidence["id"],)).fetchone()
        if row is None:
            return None
        metadata = json.loads(row[0])
        if any(metadata.get(key) != evidence.get(key)
               for key in ("title", "source_url", "attribution", "license")):
            return None
        excerpt = evidence["excerpt"]
        if db.execute("SELECT 1 FROM sentence WHERE article_id=? AND kind='passage' "
                      "AND instr(content, ?) > 0 LIMIT 1", (evidence["id"], excerpt)).fetchone():
            return preview
        for (content,) in db.execute("SELECT content FROM sentence WHERE article_id=? "
                                     "AND kind='infobox'", (evidence["id"],)):
            fact = json.loads(content)
            if excerpt in f"{fact.get('field', '')}: {fact.get('value', '')}":
                return preview
    return None
