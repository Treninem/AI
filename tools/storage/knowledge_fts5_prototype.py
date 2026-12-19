"""Offline evaluation only: FTS5 shortlist with canonical JSONL re-scoring."""
from __future__ import annotations

import hashlib
import heapq
import json
import os
from pathlib import Path
import sqlite3
import tempfile

LINE_MAX = 4 * 1024 * 1024
MAX_CANDIDATES = 2048
FIELDS = ("text", "source", "kind")
SCHEMA = "trenvoq-fts5-shortlist-v2"
MATCH_SAFE = frozenset(
    "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
    "абвгдеёжзийклмнопрстуфхцчшщъыьэюя"
    "«»—–…№"
)

class NeedScan(Exception):
    pass

def signature(st):
    return [st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns]

def rows(stream, bounded=False):
    while True:
        off = stream.tell()
        line = stream.readline(LINE_MAX + 1) if bounded else stream.readline()
        if not line:
            return
        if bounded and len(line) > LINE_MAX:
            raise NeedScan("record larger than prototype bound")
        if not line.strip():
            yield off, line, None
            continue
        try:
            row = json.loads(line.decode("utf-8"))
        except (UnicodeError, ValueError):
            if bounded:
                raise NeedScan("unsupported canonical file")
            row = None
        yield off, line, row if isinstance(row, dict) else None

def fields(row):
    values = tuple(row.get(k, "") for k in FIELDS)
    if any(not isinstance(x,str) or "\0" in x for x in values):
        raise NeedScan("noncanonical scored field")
    return tuple(x.lower() for x in values)

def match_safe(value):
    # Python and Godot do not have identical Unicode lowercase semantics.
    # Only use trigram exclusion for characters shared by the tested
    # normalization contract, not for arbitrary Unicode or whole graphemes.
    return value.isascii() or all(ch.isascii() or ch in MATCH_SAFE for ch in value)

def build(source, sidecar):
    source, sidecar = Path(source), Path(sidecar)
    if source.resolve() == sidecar.resolve() or sidecar.exists() or sidecar.is_symlink():
        raise FileExistsError("Use a new sidecar path; never replace the source or any existing file")
    fd, tmp = tempfile.mkstemp(prefix=".knowledge-index-", dir=sidecar.parent)
    os.close(fd)
    try:
        db = sqlite3.connect(tmp)
        try:
            db.executescript("""
              CREATE VIRTUAL TABLE idx USING fts5(text, source, kind, content='', tokenize='trigram case_sensitive 1');
              CREATE TABLE offsets(id INTEGER PRIMARY KEY, off INTEGER NOT NULL);
              CREATE TABLE always_include(id INTEGER PRIMARY KEY);
              CREATE TABLE provenance(json TEXT NOT NULL);
            """)
            digest = hashlib.sha256()
            count = 0
            with source.open("rb") as stream:
                sig = signature(os.fstat(stream.fileno()))
                for off, line, row in rows(stream, bounded=True):
                    digest.update(line)
                    if row is None:
                        if line.strip():
                            raise NeedScan("nonobject canonical line")
                        continue
                    count += 1
                    values = fields(row)
                    if all(match_safe(row.get(key, "")) for key in FIELDS):
                        db.execute("INSERT INTO idx(rowid,text,source,kind) VALUES (?,?,?,?)", (count,*values))
                    else:
                        db.execute("INSERT INTO always_include VALUES (?)", (count,))
                    db.execute("INSERT INTO offsets VALUES (?,?)", (count,off))
                if signature(os.fstat(stream.fileno())) != sig or signature(source.stat()) != sig:
                    raise NeedScan("source changed during build")
            db.execute("INSERT INTO provenance VALUES (?)", (json.dumps(
                {"schema": SCHEMA, "source": sig, "sha256": digest.hexdigest(), "records": count}),))
            db.commit()
        finally:
            db.close()
        os.link(tmp, sidecar)
        return count
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

def phrase_boundary(ch):
    return "a" <= ch <= "z" or "а" <= ch <= "я" or ch == "ё" or "0" <= ch <= "9" or ch == "_"

def contains_phrase(text, phrase):
    start = 0
    while (at := text.find(phrase,start)) != -1:
        tail = at + len(phrase)
        if (at == 0 or not phrase_boundary(text[at-1])) and (tail == len(text) or not phrase_boundary(text[tail])):
            return True
        start = at+1
    return False

def add(store, limit, value):
    if limit < 0:
        store.append(value)
    elif len(store) < limit:
        heapq.heappush(store,value)
    elif value[:2] > store[0][:2]:
        heapq.heapreplace(store,value)

def score(entries, query, terms, phrase, limit):
    preferred, hits = [], []
    count = 0
    max_phrase = min(limit,3) if limit > 0 else 3
    for off,row in entries:
        if row is None:
            continue
        count += 1
        try:
            text, source, kind = fields(row)
        except NeedScan:
            text, source, kind = (str(row.get(k,"")).lower() for k in FIELDS)
        score_value = 5 * (query in text)
        for t in terms:
            if len(t) >= 2:
                score_value += 2*(t in text) + (t in source) + (t in kind)
        if phrase and contains_phrase(text,phrase):
            add(preferred,max_phrase,(score_value,-off,row))
        if score_value:
            add(hits,limit,(score_value,-off,row))
    return [(x[0],x[2]) for x in sorted(preferred or hits,reverse=True)], count

def match_quote(token):
    return '"' + token.replace('"','""') + '"'

def indexed_offsets(db, terms, query, phrase, candidate_limit=MAX_CANDIDATES):
    needles = set(terms) | {query}
    if phrase:
        needles.add(phrase)
    if len(needles) > 48 or any(len(x)<3 or len(x)>256 or not match_safe(x) or any(ord(c)<32 for c in x) for x in needles):
        raise NeedScan("query outside exact trigram coverage")
    encoded = " OR ".join(match_quote(x) for x in sorted(needles))
    # Do not ORDER BY across an unbounded union: that would first
    # materialize the broad match we are trying to avoid. Collect one extra
    # offset to distinguish a complete candidate set from a truncated one.
    candidates = [off for (off,) in db.execute("""
        SELECT offsets.off FROM always_include JOIN offsets USING(id) LIMIT ?
    """, (candidate_limit + 1,))]
    if len(candidates) > candidate_limit:
        raise NeedScan("too many unconditionally included rows")
    remaining = candidate_limit - len(candidates)
    for (off,) in db.execute("""
        SELECT offsets.off FROM idx JOIN offsets ON offsets.id=idx.rowid
        WHERE idx MATCH ? LIMIT ?
    """, (encoded, remaining + 1)):
        candidates.append(off)
    if len(candidates) > candidate_limit:
        raise NeedScan("wide shortlist")
    # Offsets are authoritative source order, not FTS rank or SQL plan order.
    yield from ((off,) for off in sorted(candidates))


def search(source, query, limit=6, phrase="", sidecar=None):
    if not match_safe(query) or not match_safe(phrase):
        sidecar = None
    query, phrase = query.lower().strip(), phrase.lower().strip()
    if not query or limit==0 or limit < -1:
        return [],{"mode":"empty","rows_examined":0}
    source = Path(source)
    terms = [x for x in query.split(" ") if x]
    with source.open("rb") as stream:
        if sidecar is not None:
            try:
                db = sqlite3.connect(Path(sidecar).absolute().as_uri() + "?mode=ro", uri=True)
                try:
                    meta = json.loads(db.execute("SELECT json FROM provenance").fetchone()[0])
                    sig = signature(os.fstat(stream.fileno()))
                    if meta["schema"] != SCHEMA or meta["source"] != sig:
                        raise NeedScan("stale index")
                    count = meta["records"]
                    if type(count) is not int or count < 0:
                        raise NeedScan("invalid record count")
                    budget = min(MAX_CANDIDATES, max(64, count // 8))
                    def candidate_rows():
                        previous = -1
                        for (off,) in indexed_offsets(db,terms,query,phrase,budget):
                            if type(off) is not int or off <= previous or off >= sig[2]:
                                raise NeedScan("invalid or duplicate candidate offset")
                            stream.seek(off)
                            found = next(rows(stream,bounded=True), None)
                            if found is None or found[2] is None:
                                raise NeedScan("candidate has no canonical row")
                            previous = off
                            yield off, found[2]
                    result,count = score(candidate_rows(),query,terms,phrase,limit)
                    if signature(os.fstat(stream.fileno())) != sig or signature(source.stat()) != sig:
                        raise NeedScan("source changed during query")
                    return result,{"mode":"fts5","rows_examined":count}
                finally:
                    db.close()
            except (sqlite3.Error, NeedScan, TypeError, KeyError, ValueError, StopIteration, OSError):
                stream.seek(0)
        result,count = score(((off,row) for off,_,row in rows(stream)),query,terms,phrase,limit)
        return result,{"mode":"scan","rows_examined":count}
