"""Render source-linked, readable passages from a MediaWiki pack record.

This is an offline preparation candidate. The original record stays authoritative;
callers must keep its ID, license, attribution and raw content available.
"""

from __future__ import annotations

import re
from typing import Any

try:
    import mwparserfromhell
except ImportError:  # Fail closed when the optional build dependency is absent.
    mwparserfromhell = None


_MEDIA_NAMESPACES = {"file", "image", "category", "файл", "изображение", "категория"}
_MEDIA_FIELDS = {"image", "file", "photo", "logo", "изображение", "файл", "фото", "логотип"}
_NON_CONTENT_TAGS = {"references", "gallery"}
_CITATION_TEMPLATES = {"книга", "статья", "cite web", "cite book", "citation", "sfn", "harv"}
_REF_TAG = re.compile(r"<ref\b[^>]*?/\s*>|<ref\b[^>]*>.*?</ref\s*>", re.I | re.S)


def _parser() -> Any:
    if mwparserfromhell is None:
        raise RuntimeError("mwparserfromhell is required to render MediaWiki records")
    return mwparserfromhell


def _plain(value: str) -> str:
    return _parser().parse(value).strip_code().strip()


def _infobox_facts(code: Any, max_facts: int = 64) -> list[dict[str, str]]:
    facts: list[dict[str, str]] = []
    # Infoboxes precede the article lead. Later top-level templates often
    # contain bibliography years/pages and must not become article facts.
    for node in list(code.nodes)[:32]:
        if not isinstance(node, _parser().nodes.Template):
            if "'''" in str(node) or (
                isinstance(node, _parser().nodes.Text) and len(str(node).strip()) >= 40
            ):
                break
            continue
        template = node
        # A short citation/formatting template is not an article infobox.
        if len(template.params) < 4:
            continue
        template_name = _plain(str(template.name))[:120]
        if template_name.casefold() in _CITATION_TEMPLATES:
            continue
        for param in template.params:
            if not param.showkey:
                continue
            field = _plain(str(param.name))[:120]
            value = _plain(str(param.value))[:240]
            if not field or not value or not any(char.isdigit() for char in value):
                continue
            if field.casefold() in _MEDIA_FIELDS or re.search(r"\.(?:svg|png|jpe?g|webp)\b", value, re.I):
                continue
            facts.append({"template": template_name, "field": field, "value": value})
            if len(facts) >= max_facts:
                return facts
    return facts


def _passages(text: str, max_chars: int) -> list[str]:
    if max_chars < 80:
        raise ValueError("max_chars must be at least 80")
    passages: list[str] = []
    current = ""
    for paragraph in re.split(r"\n\s*\n", text):
        paragraph = " ".join(paragraph.split())
        if not paragraph:
            continue
        # A long paragraph is split at sentence boundaries where possible.
        sentences = re.split(r"(?<=[.!?])\s+(?=[^\W\d_])", paragraph)
        for sentence in sentences:
            while len(sentence) > max_chars:
                if current:
                    passages.append(current)
                    current = ""
                split_at = sentence.rfind(" ", 0, max_chars + 1)
                if split_at < max_chars // 2:
                    split_at = max_chars
                passages.append(sentence[:split_at].strip())
                sentence = sentence[split_at:].strip()
            if not sentence:
                continue
            joined = f"{current} {sentence}" if current else sentence
            if len(joined) > max_chars and current:
                passages.append(current)
                current = sentence
            else:
                current = joined
        if current:
            passages.append(current)
            current = ""
    if current:
        passages.append(current)
    return passages


def render_record(record: dict[str, Any], max_chars: int = 1800) -> dict[str, Any]:
    """Return cleaned passages and separately retained infobox measurements.

    The result is not a replacement for the signed raw Knowledge Pack record.
    """
    parser = _parser()
    title = record.get("title")
    content = record.get("content")
    if not isinstance(title, str) or not title.strip() or not isinstance(content, str) or not content.strip():
        raise ValueError("MediaWiki record needs a nonempty title and content")
    # Remove citations before parsing. MediaWiki refs may nest templates and
    # links that cannot safely be removed as individual parsed child nodes.
    code = parser.parse(_REF_TAG.sub("", content))
    facts = _infobox_facts(code)
    for tag in list(code.filter_tags(recursive=True)):
        if str(tag.tag).strip().casefold() in _NON_CONTENT_TAGS:
            code.remove(tag, recursive=True)
    # The parser enumerates an outer file link before links nested inside its
    # caption. Remove children first so later nodes do not become detached.
    for link in reversed(list(code.filter_wikilinks(recursive=True))):
        namespace = str(link.title).split(":", 1)[0].strip().casefold()
        if namespace in _MEDIA_NAMESPACES:
            code.remove(link, recursive=True)
    body = code.strip_code()
    body = re.sub(r"\n{3,}", "\n\n", body).strip()
    return {
        "id": record.get("id"),
        "title": title.strip(),
        "source_url": record.get("source_url"),
        "source_version": record.get("source_version"),
        "license": record.get("license"),
        "attribution": record.get("attribution"),
        "verification_status": record.get("verification_status"),
        "provenance": record.get("provenance"),
        "infobox_facts": facts,
        "passages": _passages(body, max_chars),
    }
