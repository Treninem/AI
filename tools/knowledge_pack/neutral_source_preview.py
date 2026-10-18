"""Build-only, non-answering preview of a short attributed source excerpt.

This does not establish that the source supports the question. In particular,
the lexical selector can return a passage that contradicts the question.
Consumers must render the excerpt as untrusted, selectable plain text.
"""

from __future__ import annotations

from itertools import islice
from typing import Any, Iterable
from urllib.parse import urlsplit

from .select_article_evidence import select_evidence


NOTICE = "Найден фрагмент источника. Он может не подтверждать формулировку вопроса."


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
            return {
                "kind": "source_preview", "verification": "unknown",
                "notice": NOTICE, "excerpt_plain_text": excerpt,
                "source_title": title, "source_url": url,
                "attribution": attribution, "license": license_name,
            }
    return None
