"""Build-only disk-backed article shortlist for the offline evidence experiment.

This is not the product KnowledgeStore schema or a replacement for the signed
raw pack. It indexes already-rendered records in a disposable SQLite database.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import sqlite3
import tempfile
from contextlib import closing
from typing import Any, Iterable

from tools.knowledge_pack.select_article_evidence import (
    _LESS, _MORE, _SENTENCE, _anchors, _title_in_query, _words, select_evidence,
)


_ENDINGS = ("ами", "ями", "ого", "ему", "а", "ы", "е", "у", "и", "я")


def _key(word: str) -> str:
    for ending in _ENDINGS:
        if len(word) - len(ending) >= 3 and word.endswith(ending):
            return word[:-len(ending)]
    return word


def _term_keys(text: str) -> set[str]:
    keys: set[str] = set()
    for word in _words(text):
        if len(word) < 3 and not word.isdecimal():
            continue
        keys.add(_key(word))
        if len(word) >= 5:
            keys.add(word[:5])
        if word in _LESS:
            keys.add("cmp_less")
        if word in _MORE:
            keys.add("cmp_more")
        if word == "темп":
            keys.add("темпе")
    return keys


def build_index(path: Path, articles: Iterable[dict[str, Any]]) -> int:
    """Atomically publish title and sentence postings; return article count."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
    os.close(fd)
    count = 0
    try:
        with closing(sqlite3.connect(temporary)) as db:
            with db:
                db.executescript("""
                CREATE TABLE article (id TEXT PRIMARY KEY, title TEXT NOT NULL, metadata TEXT NOT NULL,
                    first_sentence_rowid INTEGER, last_sentence_rowid INTEGER);
                CREATE TABLE title_term (term TEXT NOT NULL, article_id TEXT NOT NULL);
                CREATE INDEX title_term_lookup ON title_term(term, article_id);
                CREATE TABLE sentence (article_id TEXT NOT NULL, kind TEXT NOT NULL, content TEXT NOT NULL);
                CREATE INDEX sentence_article_kind_lookup ON sentence(article_id, kind);
                CREATE VIRTUAL TABLE sentence_fts USING fts5(terms, content='');
                """)
                for article in articles:
                    article_id, title = article.get("id"), article.get("title")
                    if not isinstance(article_id, str) or not article_id or not isinstance(title, str) or not title:
                        raise ValueError("rendered article needs a stable id and title")
                    metadata = {k: v for k, v in article.items() if k not in {"passages", "infobox_facts"}}
                    db.execute("INSERT INTO article(id, title, metadata) VALUES (?, ?, ?)",
                               (article_id, title, json.dumps(metadata, ensure_ascii=False, separators=(",", ":"))))
                    first_sentence_rowid = None
                    last_sentence_rowid = None
                    db.executemany("INSERT INTO title_term VALUES (?, ?)",
                                   ((term, article_id) for term in sorted({_key(w) for w in _words(title)})))
                    for passage in article.get("passages", []):
                        if not isinstance(passage, str):
                            continue
                        for sentence in _SENTENCE.split(passage):
                            if sentence.strip():
                                cursor = db.execute("INSERT INTO sentence VALUES (?, ?, ?)",
                                                    (article_id, "passage", sentence.strip()))
                                if first_sentence_rowid is None:
                                    first_sentence_rowid = cursor.lastrowid
                                last_sentence_rowid = cursor.lastrowid
                                db.execute("INSERT INTO sentence_fts(rowid, terms) VALUES (?, ?)",
                                           (cursor.lastrowid, " ".join(sorted(_term_keys(sentence)))))
                    for fact in article.get("infobox_facts", []):
                        if not isinstance(fact, dict):
                            continue
                        cursor = db.execute("INSERT INTO sentence VALUES (?, ?, ?)",
                                            (article_id, "infobox", json.dumps(fact, ensure_ascii=False)))
                        if first_sentence_rowid is None:
                            first_sentence_rowid = cursor.lastrowid
                        last_sentence_rowid = cursor.lastrowid
                        fact_text = f"{fact.get('field', '')}: {fact.get('value', '')}"
                        db.execute("INSERT INTO sentence_fts(rowid, terms) VALUES (?, ?)",
                                   (cursor.lastrowid, " ".join(sorted(_term_keys(fact_text)))))
                    db.execute("UPDATE article SET first_sentence_rowid=?, last_sentence_rowid=? WHERE id=?",
                               (first_sentence_rowid, last_sentence_rowid, article_id))
                    count += 1
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return count


def select_indexed_evidence(query: str, path: Path, max_candidates: int = 16,
                            max_sentences: int = 64, max_chars: int = 700) -> dict[str, Any] | None:
    """Load only bounded title candidates, then apply the conservative selector."""
    if not 1 <= max_candidates <= 64:
        raise ValueError("max_candidates must be between 1 and 64")
    if not 1 <= max_sentences <= 512:
        raise ValueError("max_sentences must be between 1 and 512")
    path = Path(path).resolve()
    if not path.is_file():
        raise FileNotFoundError(path)
    query_words = _words(query)
    terms = sorted({_key(w) for w in query_words if len(w) >= 3 or w.isdecimal()})
    if not terms:
        return None
    placeholders = ",".join("?" for _ in terms)
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
        has_bounds = {row[1] for row in db.execute("PRAGMA table_info(article)")} >= {
            "first_sentence_rowid", "last_sentence_rowid"}
    bound_columns = ", a.first_sentence_rowid, a.last_sentence_rowid" if has_bounds else ""
    sql = f"""SELECT a.id, a.metadata{bound_columns} FROM title_term t JOIN article a ON a.id=t.article_id
              WHERE t.term IN ({placeholders}) GROUP BY a.id
              ORDER BY COUNT(DISTINCT t.term) DESC, LENGTH(a.title) ASC, a.id ASC
              LIMIT ?"""
    sentence_sql = """SELECT s.kind, s.content FROM sentence_fts
        JOIN sentence s ON s.rowid=sentence_fts.rowid
        WHERE sentence_fts MATCH ? AND s.article_id=? ORDER BY rank LIMIT ?"""
    bounded_sentence_sql = """SELECT s.kind, s.content FROM sentence_fts
        JOIN sentence s ON s.rowid=sentence_fts.rowid
        WHERE sentence_fts MATCH ? AND sentence_fts.rowid BETWEEN ? AND ?
        AND s.article_id=? ORDER BY rank LIMIT ?"""
    candidates = []
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
        for record in db.execute(sql, (*terms, max_candidates * 4)):
            article_id, metadata = record[:2]
            if has_bounds and (record[2] is None or record[3] is None):
                continue
            article = json.loads(metadata)
            if not _title_in_query(article["title"], query_words):
                continue
            article["passages"], article["infobox_facts"] = [], []
            anchors = _anchors(query_words, article["title"])
            sentence_terms = sorted(_term_keys(" ".join(anchors)))
            if not sentence_terms:
                continue
            sentence_match = " OR ".join(f'"{term}"' for term in sentence_terms)
            numeric_anchors = sorted({word for word in anchors if word.isdecimal()})
            if numeric_anchors:
                sentence_match = (f"({sentence_match}) AND " +
                                  " AND ".join(f'"{word}"' for word in numeric_anchors))
            sentence_query = bounded_sentence_sql if has_bounds else sentence_sql
            sentence_args = ((sentence_match, record[2], record[3], article_id, max_sentences)
                             if has_bounds else (sentence_match, article_id, max_sentences))
            for kind, content in db.execute(sentence_query, sentence_args):
                if kind == "infobox":
                    article["infobox_facts"].append(json.loads(content))
                else:
                    article["passages"].append(content)
            candidates.append(article)
            if len(candidates) >= max_candidates:
                break
    return select_evidence(query, candidates, max_chars=max_chars)
