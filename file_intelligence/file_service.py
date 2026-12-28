from __future__ import annotations

import base64
import codecs
import hashlib
import io
import json
import logging
import math
import os
import stat
import subprocess
import tarfile
import tempfile
import threading
import time
import zipfile
from pathlib import Path
from typing import Any
from xml.etree import ElementTree as ET

import requests
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

from extended_formats import analyze_epub, analyze_rar

from local_ocr import health as local_ocr_health
from local_ocr import recognize_image as local_ocr_image

HOST = os.getenv("AURORAFOX_FILES_HOST", "127.0.0.1")
PORT = int(
    os.getenv("AURORAFOX_LOCAL_SERVICES_PORT")
    or os.getenv("AURORAFOX_FILES_PORT")
    or os.getenv("AURORAFOX_API_PORT")
    or "8767"
)
OLLAMA_URL = os.getenv("OLLAMA_URL", "http://127.0.0.1:11434").rstrip("/")
VISION_MODEL = os.getenv("AURORAFOX_VISION_MODEL", "qwen3-vl:8b")
VOICE_URL = os.getenv("AURORAFOX_VOICE_URL", "http://127.0.0.1:8765").rstrip("/")
USER_ROOT = Path(os.getenv("AURORAFOX_USER_DIR", str(Path.home() / ".aurorafox"))).resolve()
# Diagnostic source generation, captured once before accepting requests.
# A matching digest is not process authentication or proof of ownership.
try:
    _STARTUP_SOURCE_SHA256 = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
except OSError:
    _STARTUP_SOURCE_SHA256 = ""
CACHE_DIR = USER_ROOT / "file_cache"
LOG_DIR = USER_ROOT / "logs"
CACHE_DIR.mkdir(parents=True, exist_ok=True)
LOG_DIR.mkdir(parents=True, exist_ok=True)

def _operational_budget_from_env(name: str, default: int) -> int:
    try:
        value = int(os.getenv(name, str(default)))
    except ValueError:
        raise ValueError(f"{name} must be a nonnegative integer") from None
    if value < 0:
        raise ValueError(f"{name} must be a nonnegative integer")
    return value


PATH_MAX_CHARS = max(1, int(os.getenv("AURORAFOX_FILE_PATH_MAX_CHARS", "8192")))
QUESTION_MAX_CHARS = max(1, int(os.getenv("AURORAFOX_FILE_QUESTION_MAX_CHARS", "12000")))
QUERY_MAX_CHARS = max(1, int(os.getenv("AURORAFOX_FILE_QUERY_MAX_CHARS", "1000")))
CACHE_MAX_BYTES = _operational_budget_from_env("AURORAFOX_FILE_CACHE_MAX_BYTES", 536870912)
VISION_TIMEOUT_SECONDS = _operational_budget_from_env("AURORAFOX_FILE_VISION_TIMEOUT_SECONDS", 180) or None
OLLAMA_HEALTH_TIMEOUT_MS = _operational_budget_from_env("AURORAFOX_FILE_OLLAMA_HEALTH_TIMEOUT_MS", 1500)
VOICE_HEALTH_TIMEOUT_MS = _operational_budget_from_env("AURORAFOX_FILE_VOICE_HEALTH_TIMEOUT_MS", 1500)
STT_TIMEOUT_SECONDS = _operational_budget_from_env("AURORAFOX_FILE_STT_TIMEOUT_SECONDS", 300) or None
VIDEO_TIMEOUT_SECONDS = _operational_budget_from_env("AURORAFOX_FILE_VIDEO_TIMEOUT_SECONDS", 240) or None
VIDEO_MAX_FRAMES = max(1, int(os.getenv("AURORAFOX_FILE_VIDEO_MAX_FRAMES", "8")))
VIDEO_FRAME_INTERVAL_SECONDS = max(1, int(os.getenv("AURORAFOX_FILE_VIDEO_FRAME_INTERVAL_SECONDS", "30")))
VIDEO_FRAME_MAX_WIDTH = max(1, int(os.getenv("AURORAFOX_FILE_VIDEO_FRAME_MAX_WIDTH", "1280")))
VISION_IMAGE_MAX_WIDTH = max(1, int(os.getenv("AURORAFOX_FILE_VISION_IMAGE_MAX_WIDTH", "2048")))

MAX_FILE_BYTES = int(os.getenv("AURORAFOX_FILE_MAX_BYTES", str(1024 * 1024 * 1024)))
MAX_TEXT_CHARS = int(os.getenv("AURORAFOX_FILE_MAX_TEXT", "160000"))
MAX_REQUEST_TEXT_CHARS = max(MAX_TEXT_CHARS, int(os.getenv("AURORAFOX_FILE_REQUEST_MAX_TEXT", "500000")))
MAX_ARCHIVE_ENTRIES = int(os.getenv("AURORAFOX_ARCHIVE_MAX_ENTRIES", "5000"))
MAX_ARCHIVE_EXPANDED = int(os.getenv("AURORAFOX_ARCHIVE_MAX_EXPANDED", str(512 * 1024 * 1024)))
MAX_ARCHIVE_TEXT_MEMBER_BYTES = int(os.getenv("AURORAFOX_ARCHIVE_TEXT_MEMBER_MAX", str(8 * 1024 * 1024)))
MAX_ARCHIVE_TEXT_TOTAL_BYTES = int(os.getenv("AURORAFOX_ARCHIVE_TEXT_TOTAL_MAX", str(32 * 1024 * 1024)))
MAX_ARCHIVE_LISTING_CHARS = max(0, int(os.getenv("AURORAFOX_ARCHIVE_LISTING_MAX_CHARS", "40000")))
ARCHIVE_LISTING_PERCENT = min(100, max(0, int(os.getenv("AURORAFOX_ARCHIVE_LISTING_PERCENT", "25"))))
MAX_SPREADSHEET_CELLS = max(1, int(os.getenv("AURORAFOX_FILE_SPREADSHEET_MAX_CELLS", "50000")))
MAX_XLS_ROWS = max(1, int(os.getenv("AURORAFOX_FILE_XLS_MAX_ROWS", "10000")))
MAX_TREE_ITEMS = max(1, int(os.getenv("AURORAFOX_FILE_TREE_MAX_ITEMS", "5000")))
MAX_CACHE_SEARCH_RESULTS = max(1, int(os.getenv("AURORAFOX_FILE_SEARCH_MAX_RESULTS", "100")))
MAX_CACHE_EXCERPT_CHARS = max(1, int(os.getenv("AURORAFOX_FILE_SEARCH_EXCERPT_CHARS", "1200")))
MAX_PDF_BYTES = int(os.getenv("AURORAFOX_OCR_MAX_PDF_BYTES", str(256 * 1024 * 1024)))
MAX_PDF_PAGES = int(os.getenv("AURORAFOX_OCR_MAX_PDF_PAGES", "1000"))
MAX_OCR_PAGES = int(os.getenv("AURORAFOX_OCR_MAX_PAGES", "500"))
MAX_PDF_RENDER_PIXELS = int(os.getenv("AURORAFOX_OCR_MAX_RENDER_PIXELS", str(8_000_000)))
MAX_PDF_RENDER_SCALE_PERCENT = _operational_budget_from_env("AURORAFOX_OCR_MAX_RENDER_SCALE_PERCENT", 200)

logging.basicConfig(filename=LOG_DIR / "aurora_files.log", level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s", encoding="utf-8")
log = logging.getLogger("aurora_files")
app = FastAPI(title="AuroraFox File Intelligence", version="1.2.0")


class AnalyzeRequest(BaseModel):
    path: str = Field(min_length=1, max_length=PATH_MAX_CHARS)
    question: str = Field(default="", max_length=QUESTION_MAX_CHARS)
    visual: bool = True
    max_chars: int = Field(default=MAX_TEXT_CHARS, ge=1, le=MAX_REQUEST_TEXT_CHARS)


class TreeRequest(BaseModel):
    path: str = Field(min_length=1, max_length=PATH_MAX_CHARS)
    max_items: int = Field(default=min(2000, MAX_TREE_ITEMS), ge=1, le=MAX_TREE_ITEMS)


class CacheSearchRequest(BaseModel):
    query: str = Field(min_length=1, max_length=QUERY_MAX_CHARS)
    limit: int = Field(default=min(20, MAX_CACHE_SEARCH_RESULTS), ge=1, le=MAX_CACHE_SEARCH_RESULTS)


TEXT_EXT = {
    ".txt", ".md", ".json", ".jsonl", ".ndjson", ".csv", ".tsv", ".gd", ".py", ".js", ".ts", ".tsx", ".jsx", ".html", ".css",
    ".scss", ".xml", ".yaml", ".yml", ".toml", ".ini", ".cfg", ".log", ".shader", ".glsl", ".cpp", ".c",
    ".h", ".hpp", ".cs", ".java", ".kt", ".rs", ".go", ".php", ".rb", ".lua", ".swift", ".dart", ".sql",
    ".sh", ".ps1", ".r", ".jl", ".ex", ".exs",
}
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif", ".tif", ".tiff"}
AUDIO_EXT = {".wav", ".mp3", ".ogg", ".flac", ".m4a", ".aac", ".opus"}
VIDEO_EXT = {".mp4", ".mkv", ".webm", ".mov", ".avi", ".m4v"}
ARCHIVE_EXT = {".zip", ".7z", ".tar", ".gz", ".tgz", ".bz2", ".tbz2", ".xz", ".txz"}


def _safe_file(path: str) -> Path:
    try:
        p = Path(path).expanduser().resolve(strict=True)
    except Exception as exc:
        raise HTTPException(404, "Файл не найден.") from exc
    if not p.is_file():
        raise HTTPException(400, "Выбранный путь не является файлом.")
    size = p.stat().st_size
    if size > MAX_FILE_BYTES:
        raise HTTPException(413, f"Файл превышает допустимый размер: {size} байт.")
    return p


def _safe_dir(path: str) -> Path:
    try:
        p = Path(path).expanduser().resolve(strict=True)
    except Exception as exc:
        raise HTTPException(404, "Папка не найдена.") from exc
    if not p.is_dir():
        raise HTTPException(400, "Выбранный путь не является папкой.")
    return p


def _cache_key(path: Path, question: str, visual: bool, max_chars: int) -> str:
    st = path.stat()
    from extended_formats import MAX_EPUB_CHAPTERS, MAX_EMBEDDED_TEXT_BYTES, MAX_ARCHIVE_TEXT_ENTRIES
    extraction_policy = (MAX_PDF_BYTES, MAX_PDF_PAGES, MAX_OCR_PAGES, MAX_PDF_RENDER_PIXELS, MAX_PDF_RENDER_SCALE_PERCENT, MAX_EPUB_CHAPTERS, MAX_EMBEDDED_TEXT_BYTES, MAX_ARCHIVE_TEXT_ENTRIES, VIDEO_MAX_FRAMES, VIDEO_FRAME_INTERVAL_SECONDS, VIDEO_FRAME_MAX_WIDTH, VISION_IMAGE_MAX_WIDTH)
    raw = f"{extraction_policy}|{path}|{st.st_size}|{st.st_mtime_ns}|{question}|{visual}|{max_chars}|{MAX_SPREADSHEET_CELLS}|{MAX_XLS_ROWS}|{MAX_ARCHIVE_ENTRIES}|{MAX_ARCHIVE_EXPANDED}|{MAX_ARCHIVE_TEXT_MEMBER_BYTES}|{MAX_ARCHIVE_TEXT_TOTAL_BYTES}|{MAX_ARCHIVE_LISTING_CHARS}|{ARCHIVE_LISTING_PERCENT}|v5-owner-archive-budgets"
    return hashlib.sha256(raw.encode("utf-8", errors="replace")).hexdigest()


def _cache_get(key: str, path: Path, max_chars: int) -> dict[str, Any] | None:
    p = CACHE_DIR / f"{key}.json"
    try:
        if not p.is_file(): return None
        data = json.loads(p.read_text(encoding="utf-8"))
        # The cache is derived data, not a successful parser result by itself.
        # Ignore incomplete or incompatible entries and regenerate from source.
        if not isinstance(data, dict) or data.get("ok") is not True:
            return None
        if data.get("path") != str(path) or data.get("name") != path.name:
            return None
        kind, content, metadata = data.get("kind"), data.get("content"), data.get("metadata")
        warnings, duration = data.get("warnings"), data.get("elapsed_ms")
        if not isinstance(kind, str) or not kind or not isinstance(content, str) or len(content) > max_chars:
            return None
        if not isinstance(metadata, dict) or not isinstance(warnings, list) or not all(isinstance(item, str) for item in warnings):
            return None
        if type(data.get("truncated")) is not bool or type(data.get("cached")) is not bool or type(duration) is not int or duration < 0:
            return None
        p.touch()
        return data
    except Exception: return None


def _cache_put(key: str, payload: dict[str, Any]) -> None:
    target = CACHE_DIR / f"{key}.json"
    target.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    _trim_cache(CACHE_MAX_BYTES)


def _trim_cache(limit: int) -> None:
    if limit == 0:
        return
    files = sorted(CACHE_DIR.glob("*.json"), key=lambda p: p.stat().st_mtime)
    total = sum(p.stat().st_size for p in files)
    while files and total > limit:
        p = files.pop(0); total -= p.stat().st_size; p.unlink(missing_ok=True)


def _truncate(text: str, limit: int) -> tuple[str, bool]:
    if len(text) <= limit: return text, False
    marker = "\n\n[Обрезано AuroraFox: достигнут лимит контекста]"
    if limit <= len(marker): return text[:max(0, limit)], True
    return text[:limit - len(marker)] + marker, True


def _read_text(path: Path) -> tuple[str, str]:
    raw = path.read_bytes()
    for enc in ("utf-8-sig", "utf-8", "cp1251", "utf-16", "latin-1"):
        try: return raw.decode(enc), enc
        except UnicodeDecodeError: continue
    return raw.decode("utf-8", errors="replace"), "utf-8-replace"


def _read_text_prefix(path: Path, keep_chars: int) -> tuple[str, str]:
    # Validate the selected encoding over the entire input: a late invalid
    # byte must still select the same fallback as the legacy full-file decoder.
    # Retain only the prefix required by the output/binary detection policy.
    with path.open("rb") as stream:
        for encoding in ("utf-8-sig", "utf-8", "cp1251", "utf-16", "latin-1"):
            stream.seek(0)
            decoder_encoding = encoding
            if encoding == "utf-8-sig":
                # The incremental utf-8-sig decoder can silently discard
                # an incomplete BOM at EOF; emulate bytes.decode exactly.
                if stream.read(3) != codecs.BOM_UTF8:
                    stream.seek(0)
                decoder_encoding = "utf-8"
            elif encoding == "utf-16":
                bom = stream.read(2)
                stream.seek(0)
                if bom not in (codecs.BOM_UTF16_LE, codecs.BOM_UTF16_BE):
                    # bytes.decode("utf-16") accepts BOM-less native-endian
                    # input, whereas its incremental decoder requires a BOM.
                    decoder_encoding = "utf-16-le" if codecs.BOM_UTF16 == codecs.BOM_UTF16_LE else "utf-16-be"
            decoder = codecs.getincrementaldecoder(decoder_encoding)(errors="strict")
            kept = io.StringIO()
            remaining = max(0, keep_chars)
            try:
                while True:
                    chunk = stream.read(65536)
                    decoded = decoder.decode(chunk, final=not chunk)
                    if remaining:
                        prefix = decoded[:remaining]
                        kept.write(prefix)
                        remaining -= len(prefix)
                    if not chunk:
                        return kept.getvalue(), encoding
            except UnicodeDecodeError:
                continue
    raise AssertionError("latin-1 accepts every byte")


def _text_from_docx(path: Path) -> tuple[str, dict[str, Any]]:
    from docx import Document
    doc = Document(str(path)); parts: list[str] = [p.text for p in doc.paragraphs if p.text.strip()]; tables = 0
    for table in doc.tables:
        tables += 1
        for row in table.rows: parts.append(" | ".join(cell.text.strip() for cell in row.cells))
    return "\n".join(parts), {"paragraphs": len(doc.paragraphs), "tables": tables}


def _text_from_docx_prefix(path: Path, keep_chars: int) -> tuple[str, dict[str, Any]]:
    """Retain the requested prefix while visiting every legacy text item."""
    from docx import Document
    doc = Document(str(path))
    parts: list[str] = []
    remaining = max(0, keep_chars)
    seen = False

    def append(value: str) -> None:
        nonlocal remaining, seen
        if seen and remaining:
            parts.append("\n")
            remaining -= 1
        seen = True
        if remaining and value:
            piece = value[:remaining]
            parts.append(piece)
            remaining -= len(piece)

    paragraphs = doc.paragraphs
    for paragraph in paragraphs:
        value = paragraph.text
        if value.strip():
            append(value)
    tables = 0
    for table in doc.tables:
        tables += 1
        for row in table.rows:
            append(" | ".join(cell.text.strip() for cell in row.cells))
    return "".join(parts), {"paragraphs": len(paragraphs), "tables": tables}


class _SpreadsheetText:
    """Retain the exact joined-text prefix needed by the outer truncation."""
    def __init__(self, keep_chars: int | None):
        self._out = io.StringIO()
        self._remaining = keep_chars
        self._has_part = False

    def _write(self, value: str) -> None:
        if self._remaining is None:
            self._out.write(value)
        elif self._remaining > 0:
            kept = value[:self._remaining]
            self._out.write(kept)
            self._remaining -= len(kept)

    def _begin_part(self) -> None:
        if self._has_part:
            self._write("\n")
        self._has_part = True

    def append(self, value: str) -> None:
        self._begin_part()
        self._write(value)

    def append_row(self, values: list[str]) -> None:
        self._begin_part()
        if self._remaining is None:
            self._write("\t".join(values))
            return
        for index, value in enumerate(values):
            if self._remaining == 0:
                break
            if index:
                self._write("\t")
            self._write(value)

    def getvalue(self) -> str:
        return self._out.getvalue()


def _text_from_xlsx(path: Path, keep_chars: int | None = None) -> tuple[str, dict[str, Any]]:
    from openpyxl import load_workbook
    wb = load_workbook(filename=str(path), read_only=True, data_only=True)
    parts = _SpreadsheetText(keep_chars); sheets = []; cells = 0; truncated = False
    try:
        for ws in wb.worksheets:
            parts.append(f"\n### Лист: {ws.title}"); rows = 0
            for row in ws.iter_rows(values_only=True):
                values = ["" if v is None else str(v) for v in row]
                if not any(values): continue
                remaining = MAX_SPREADSHEET_CELLS - cells
                if remaining <= 0:
                    truncated = True; break
                kept = values[:remaining]
                parts.append_row(kept); rows += 1; cells += len(kept)
                if len(kept) < len(values):
                    truncated = True; break
            sheets.append({"name": ws.title, "rows_read": rows})
            if truncated: break
    finally: wb.close()
    if truncated: parts.append(f"[Таблица обрезана: предел владельца {MAX_SPREADSHEET_CELLS} ячеек]")
    return parts.getvalue(), {"sheets": sheets, "cells_read": cells,
                              "cell_budget": MAX_SPREADSHEET_CELLS, "output_truncated": truncated,
                              "truncation_reasons": ["spreadsheet_cells"] if truncated else []}


def _text_from_xls(path: Path, keep_chars: int | None = None) -> tuple[str, dict[str, Any]]:
    import xlrd
    book = xlrd.open_workbook(str(path), on_demand=True)
    parts = _SpreadsheetText(keep_chars); sheets = []; cells = 0; reasons = []
    try:
        for sheet in book.sheets():
            parts.append(f"\n### Лист: {sheet.name}"); rows_read = 0
            for r in range(min(sheet.nrows, MAX_XLS_ROWS)):
                values = [str(sheet.cell_value(r, c)) for c in range(sheet.ncols)]
                if not any(values):
                    rows_read += 1; continue
                remaining = MAX_SPREADSHEET_CELLS - cells
                if remaining <= 0:
                    if "spreadsheet_cells" not in reasons: reasons.append("spreadsheet_cells")
                    break
                kept = values[:remaining]
                parts.append_row(kept); cells += len(kept); rows_read += 1
                if len(kept) < len(values):
                    if "spreadsheet_cells" not in reasons: reasons.append("spreadsheet_cells")
                    break
            if sheet.nrows > MAX_XLS_ROWS and "xls_rows" not in reasons: reasons.append("xls_rows")
            sheets.append({"name": sheet.name, "rows": sheet.nrows, "cols": sheet.ncols, "rows_read": rows_read})
            if "spreadsheet_cells" in reasons: break
    finally: book.release_resources()
    if reasons: parts.append(f"[Таблица обрезана: пределы владельца {MAX_SPREADSHEET_CELLS} ячеек, {MAX_XLS_ROWS} строк XLS на лист]")
    return parts.getvalue(), {"sheets": sheets, "cells_read": cells,
                              "cell_budget": MAX_SPREADSHEET_CELLS, "xls_row_budget": MAX_XLS_ROWS,
                              "output_truncated": bool(reasons), "truncation_reasons": reasons}


def _text_from_pptx(path: Path) -> tuple[str, dict[str, Any]]:
    from pptx import Presentation
    prs = Presentation(str(path)); parts: list[str] = []
    for idx, slide in enumerate(prs.slides, start=1):
        slide_parts = []
        for shape in slide.shapes:
            if getattr(shape, "has_text_frame", False) and shape.text.strip(): slide_parts.append(shape.text.strip())
            if getattr(shape, "has_table", False):
                for row in shape.table.rows: slide_parts.append(" | ".join(cell.text.strip() for cell in row.cells))
        if slide_parts: parts.append(f"\n### Слайд {idx}\n" + "\n".join(slide_parts))
    return "\n".join(parts), {"slides": len(prs.slides)}


def _text_from_pptx_prefix(path: Path, keep_chars: int) -> tuple[str, dict[str, Any]]:
    """Retain the legacy presentation text prefix while visiting every item."""
    from pptx import Presentation
    prs = Presentation(str(path))
    out = _SpreadsheetText(max(0, keep_chars))
    for idx, slide in enumerate(prs.slides, start=1):
        started = False

        def append(value: str) -> None:
            nonlocal started
            if not started:
                out.append(f"\n### Слайд {idx}")
                started = True
            out.append(value)

        for shape in slide.shapes:
            if getattr(shape, "has_text_frame", False):
                value = shape.text.strip()
                if value:
                    append(value)
            if getattr(shape, "has_table", False):
                for row in shape.table.rows:
                    append(" | ".join(cell.text.strip() for cell in row.cells))
    return out.getvalue(), {"slides": len(prs.slides)}


def _text_from_open_document(path: Path) -> tuple[str, dict[str, Any]]:
    if not zipfile.is_zipfile(path): raise ValueError("Invalid OpenDocument container")
    with zipfile.ZipFile(path) as zf: raw = zf.read("content.xml")
    root = ET.fromstring(raw); chunks = [elem.text.strip() for elem in root.iter() if elem.text and elem.text.strip()]
    return "\n".join(chunks), {"xml_nodes": sum(1 for _ in root.iter())}


def _text_from_open_document_stream(path: Path, keep_chars: int) -> tuple[str, dict[str, Any]]:
    """Retain the visible prefix while validating and counting the whole XML."""
    if not zipfile.is_zipfile(path): raise ValueError("Invalid OpenDocument container")
    parts: list[str] = []
    stack = []
    emitted = 0
    used = 0
    count = 0
    with zipfile.ZipFile(path) as zf, zf.open("content.xml") as stream:
        for event, elem in ET.iterparse(stream, events=("start", "end")):
            if event == "start":
                stack.append(elem)
                count += 1
                continue
            # At the first descendant end, every ancestor's direct text is
            # complete. Emit in preorder (Element.iter), ignoring child tails
            # exactly as the legacy extractor does.
            for index in range(emitted, len(stack)):
                if used >= keep_chars: break
                direct = stack[index].text
                chunk = direct.strip() if direct else ""
                if chunk:
                    if parts:
                        parts.append("\n")
                        used += 1
                    if used < keep_chars:
                        prefix = chunk[:keep_chars - used]
                        parts.append(prefix)
                        used += len(prefix)
            emitted = len(stack) - 1
            stack.pop()
            # Detach completed siblings; clear() alone retains empty nodes in
            # the parent's child list. Continue to EOF, including error/CRC checks.
            if stack:
                stack[-1].remove(elem)
            elem.clear()
    return "".join(parts), {"xml_nodes": count}


def _usable_pdf_text(text: str) -> bool:
    compact = "".join(ch for ch in text if not ch.isspace())
    return len(compact) >= 12 and sum(1 for ch in compact if ch.isalnum()) >= 4


def _pdf_render_scale(width: float, height: float, pixel_budget: int, scale_percent: int = 200) -> float:
    if not (math.isfinite(width) and math.isfinite(height) and width > 0 and height > 0 and pixel_budget >= 1):
        raise ValueError("PDF page has invalid dimensions or local OCR pixel budget")
    if not isinstance(scale_percent, int) or scale_percent < 0:
        raise ValueError("PDF render scale percent must be a nonnegative integer")
    # PDFium allocates ceil(width * scale) by ceil(height * scale), not the
    # continuous page area. Bound that allocation before invoking native code.
    pixel_scale = math.sqrt(pixel_budget) / math.sqrt(width) / math.sqrt(height)
    scale = pixel_scale if scale_percent == 0 else min(scale_percent / 100.0, pixel_scale)
    while scale > 0:
        pixels_w, pixels_h = math.ceil(width * scale), math.ceil(height * scale)
        if pixels_w < 1 or pixels_h < 1:
            break
        if pixels_w * pixels_h <= pixel_budget:
            return scale
        scale *= 0.5
    raise ValueError("PDF page render scale is not representable within local OCR pixel budget")


def _render_pdf_page(pdf: Any, index: int):
    page = pdf[index]
    try:
        width, height = page.get_size()
        width = float(width); height = float(height)
        scale = _pdf_render_scale(width, height, MAX_PDF_RENDER_PIXELS, MAX_PDF_RENDER_SCALE_PERCENT)
        bitmap = page.render(scale=scale)
        try: return bitmap.to_pil().copy()
        finally: bitmap.close()
    finally: page.close()


def _append_pdf_page(out: io.StringIO, page_no: int, text: str, limit: int) -> bool:
    prefix = "\n\n" if out.tell() else ""
    block = f"{prefix}### Страница {page_no}\n{text}"
    remaining = max(0, limit - out.tell())
    if remaining <= 0:
        return False
    if len(block) <= remaining:
        out.write(block)
        return True
    out.write(block[:remaining])
    return False


class _FileUserLimit(ValueError):
    def __init__(self, diagnostic: str, public_message: str):
        super().__init__(diagnostic)
        self.public_message = public_message


def _pdf_extract(path: Path, visual: bool, question: str, max_chars: int = MAX_TEXT_CHARS) -> tuple[str, dict[str, Any], list[str]]:
    del visual, question
    from pypdf import PdfReader
    if path.stat().st_size > MAX_PDF_BYTES: raise _FileUserLimit(f"PDF exceeds local OCR limit of {MAX_PDF_BYTES} bytes", f"PDF превышает установленный предел: {MAX_PDF_BYTES} байт.")
    reader = PdfReader(str(path), strict=False); page_count = len(reader.pages)
    if page_count > MAX_PDF_PAGES: raise _FileUserLimit(f"PDF has {page_count} pages; limit is {MAX_PDF_PAGES}", f"В PDF {page_count} страниц; установленный предел — {MAX_PDF_PAGES}.")
    output_limit = max(1, int(max_chars))
    warnings: list[str] = []; out = io.StringIO(); page_sources: list[dict[str, Any]] = []
    ocr_status = local_ocr_health(); pdfium_doc = None; ocr_pages = text_pages = empty_pages = failed_ocr_pages = 0
    pages_processed = 0; output_truncated = False; ocr_limit_reached = False
    try:
        for idx, page in enumerate(reader.pages):
            if out.tell() >= output_limit:
                output_truncated = True
                break
            page_no = idx + 1; pages_processed = page_no
            try: layer_text = (page.extract_text() or "").strip()
            except Exception as exc: layer_text = ""; warnings.append(f"Страница {page_no}: ошибка text layer: {exc}")
            if _usable_pdf_text(layer_text):
                text_pages += 1
                complete = _append_pdf_page(out, page_no, layer_text, output_limit)
                page_sources.append({"page": page_no, "source": "text_layer", "chars": len(layer_text), "stored_chars": min(len(layer_text), max(0, output_limit - out.tell() + min(len(layer_text), output_limit)))})
                if not complete:
                    output_truncated = True
                    break
                continue
            if ocr_pages >= MAX_OCR_PAGES:
                ocr_limit_reached = True
                empty_pages += int(not bool(layer_text)); page_sources.append({"page": page_no, "source": "ocr_limit", "chars": len(layer_text)})
                if layer_text and not _append_pdf_page(out, page_no, layer_text, output_limit):
                    output_truncated = True
                    break
                continue
            if not bool(ocr_status.get("available", False)):
                failed_ocr_pages += 1; empty_pages += int(not bool(layer_text)); page_sources.append({"page": page_no, "source": "ocr_unavailable", "chars": len(layer_text)})
                if layer_text and not _append_pdf_page(out, page_no, layer_text, output_limit):
                    output_truncated = True
                    break
                continue
            ocr_pages += 1
            try:
                if pdfium_doc is None:
                    import pypdfium2 as pdfium
                    pdfium_doc = pdfium.PdfDocument(str(path))
                image = _render_pdf_page(pdfium_doc, idx)
                try: result = local_ocr_image(image, page_number=page_no)
                finally: image.close()
                ocr_text = str(result.get("text", "")).strip() if result.get("ok") else ""
                if ocr_text:
                    complete = _append_pdf_page(out, page_no, ocr_text, output_limit)
                    page_sources.append({"page": page_no, "source": "ocr", "chars": len(ocr_text)})
                    if not complete:
                        output_truncated = True
                        break
                elif layer_text:
                    complete = _append_pdf_page(out, page_no, layer_text, output_limit)
                    page_sources.append({"page": page_no, "source": "text_layer_sparse", "chars": len(layer_text)})
                    if not complete:
                        output_truncated = True
                        break
                else:
                    empty_pages += 1
                    if result.get("ok"): page_sources.append({"page": page_no, "source": "empty", "chars": 0})
                    else: failed_ocr_pages += 1; page_sources.append({"page": page_no, "source": "ocr_error", "chars": 0, "error": str(result.get("error", ""))[:500]})
            except Exception as exc:
                failed_ocr_pages += 1; empty_pages += int(not bool(layer_text)); page_sources.append({"page": page_no, "source": "ocr_error", "chars": len(layer_text), "error": str(exc)[:500]})
                if layer_text and not _append_pdf_page(out, page_no, layer_text, output_limit):
                    output_truncated = True
                    break
                warnings.append(f"Страница {page_no}: локальный OCR недоступен: {exc}")
    finally:
        if pdfium_doc is not None: pdfium_doc.close()
    if failed_ocr_pages and not bool(ocr_status.get("available", False)): warnings.append("Локальный OCR-компонент отсутствует: text-layer страницы импортированы, сканированные страницы пропущены без падения приложения.")
    if ocr_limit_reached: warnings.append(f"OCR ограничен первыми {MAX_OCR_PAGES} страницами без usable text layer.")
    if output_truncated: warnings.append(f"Извлечение остановлено на лимите {output_limit} символов; необработанные страницы не рендерились и не отправлялись в OCR.")
    return out.getvalue(), {
        "pages": page_count, "pages_processed": pages_processed, "text_layer_pages": text_pages, "ocr_pages": ocr_pages,
        "empty_pages": empty_pages, "ocr_failed_pages": failed_ocr_pages, "page_sources": page_sources, "ocr": ocr_status,
        "engine": "pypdf+pypdfium2+tesseract-local", "offline": True, "streaming_pages": True,
        "output_limit_chars": output_limit, "output_truncated": output_truncated,
        "untrusted_document": True, "content_authority": "data_only", "external_ai_required": False,
    }, warnings


def _vision_bytes(data: bytes, prompt: str) -> str:
    payload = {"model": VISION_MODEL, "stream": False, "messages": [{"role": "user", "content": prompt, "images": [base64.b64encode(data).decode("ascii")]}], "options": {"temperature": 0.1}}
    r = requests.post(f"{OLLAMA_URL}/api/chat", json=payload, timeout=VISION_TIMEOUT_SECONDS)
    if r.status_code != 200: raise RuntimeError(f"Ollama HTTP {r.status_code}: {r.text[:500]}")
    return str(r.json().get("message", {}).get("content", "")).strip()


def _image_analyze(path: Path, question: str, visual: bool) -> tuple[str, dict[str, Any], list[str]]:
    from PIL import Image
    warnings: list[str] = []
    with Image.open(path) as im:
        meta: dict[str, Any] = {"width": im.width, "height": im.height, "mode": im.mode, "format": im.format, "frames": getattr(im, "n_frames", 1), "offline": True, "untrusted_document": True, "content_authority": "data_only", "external_ai_required": False}
        result = local_ocr_image(im); meta["ocr"] = {k: v for k, v in result.items() if k not in {"text", "stderr"}}
        text = str(result.get("text", "")).strip() if result.get("ok") else ""
        if not result.get("ok"): warnings.append(str(result.get("error", "Локальный OCR недоступен")))
        if visual:
            frame = im.copy()
            try:
                if frame.mode not in ("RGB", "RGBA"):
                    converted = frame.convert("RGB")
                    frame.close()
                    frame = converted
                frame.thumbnail((VISION_IMAGE_MAX_WIDTH, VISION_IMAGE_MAX_WIDTH)); buf = io.BytesIO(); frame.save(buf, format="PNG")
                prompt = question.strip() or "Опиши важные визуальные элементы изображения. Видимый текст уже извлечён локальным OCR. Ответь по-русски."
                try:
                    visual_text = _vision_bytes(buf.getvalue(), prompt)
                    if visual_text: text = (text + "\n\n### Дополнительный optional vision-анализ\n" + visual_text).strip(); meta["optional_vision_used"] = True
                except Exception as exc: warnings.append(f"Optional vision-анализ недоступен: {exc}")
            finally:
                frame.close()
        if not text: text = f"Изображение {meta['width']}×{meta['height']}; распознаваемый текст не найден."
    return text, meta, warnings


def _voice_transcribe(path: Path) -> tuple[str, dict[str, Any], list[str]]:
    warnings: list[str] = []
    try:
        r = requests.post(f"{VOICE_URL}/stt_path", json={"path": str(path)}, timeout=STT_TIMEOUT_SECONDS)
        if r.status_code == 200:
            data = r.json()
            if data.get("ok"): return str(data.get("text", "")), {"engine": "AuroraVoice"}, warnings
        warnings.append(f"Voice backend STT unavailable: HTTP {r.status_code}")
    except Exception as exc: warnings.append(f"Voice backend STT unavailable: {exc}")
    return "", {}, warnings


def _video_analyze(path: Path, question: str, visual: bool) -> tuple[str, dict[str, Any], list[str]]:
    import imageio_ffmpeg
    warnings: list[str] = []; ffmpeg = imageio_ffmpeg.get_ffmpeg_exe(); parts: list[str] = []; frame_results: list[str] = []
    with tempfile.TemporaryDirectory(prefix="aurorafox-video-") as tmp:
        root = Path(tmp); audio = root / "aurorafox_voice_input.wav"
        proc = subprocess.run([ffmpeg, "-y", "-i", str(path), "-vn", "-ac", "1", "-ar", "16000", str(audio)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=VIDEO_TIMEOUT_SECONDS, shell=False)
        if proc.returncode == 0 and audio.is_file() and audio.stat().st_size > 44:
            transcript, _, w = _voice_transcribe(audio); warnings.extend(w)
            if transcript: parts.append("### Расшифровка аудио\n" + transcript)
        else: warnings.append("Не удалось извлечь аудиодорожку из видео.")
        if visual:
            pattern = str(root / "frame-%02d.jpg")
            proc = subprocess.run([ffmpeg, "-y", "-i", str(path), "-vf", f"fps=1/{VIDEO_FRAME_INTERVAL_SECONDS},scale='min({VIDEO_FRAME_MAX_WIDTH},iw)':-2", "-frames:v", str(VIDEO_MAX_FRAMES), pattern], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=VIDEO_TIMEOUT_SECONDS, shell=False)
            if proc.returncode == 0:
                prompt = question.strip() or "Опиши, что происходит на этом кадре видео, и прочитай важный видимый текст. Ответь по-русски."
                for frame in sorted(root.glob("frame-*.jpg"))[:VIDEO_MAX_FRAMES]:
                    try:
                        result = _vision_bytes(frame.read_bytes(), prompt)
                        if result: frame_results.append(f"{frame.stem}: {result}")
                    except Exception as exc: warnings.append(f"Vision-анализ кадра недоступен: {exc}"); break
    if frame_results: parts.append("### Выбранные кадры\n" + "\n".join(frame_results))
    return "\n\n".join(parts), {"frames_analyzed": len(frame_results)}, warnings


def _archive_member_path(name: str) -> tuple[str, bool]:
    normalized = name.replace("\\", "/")
    member = Path(normalized)
    drive_like = len(normalized) >= 2 and normalized[1] == ":"
    unsafe = member.is_absolute() or drive_like or ".." in member.parts
    return normalized, unsafe


def _decode_archive_text(data: bytes) -> tuple[str, str]:
    for encoding in ("utf-8-sig", "utf-8", "cp1251", "utf-16", "latin-1"):
        try:
            return data.decode(encoding), encoding
        except UnicodeDecodeError:
            continue
    return data.decode("utf-8", errors="replace"), "utf-8-replace"


def _clip_archive_text(text: str, limit: int) -> tuple[str, bool]:
    if len(text) <= limit:
        return text, False
    if limit <= 0:
        return "", True
    marker = "\n[Архивный текст обрезан по безопасному лимиту]"
    if limit <= len(marker):
        return text[:limit], True
    return text[: limit - len(marker)] + marker, True


def _archive_listing(path: Path, max_chars: int = MAX_TEXT_CHARS) -> tuple[str, dict[str, Any], list[str]]:
    warnings: list[str] = []; entries: list[dict[str, Any]] = []; total = 0
    def add(name: str, size: int, is_dir: bool = False) -> None:
        nonlocal total
        normalized, unsafe = _archive_member_path(name)
        entries.append({"path": normalized, "size": int(size), "dir": is_dir, "unsafe": unsafe})
        if not is_dir: total += max(0, int(size))
    suffix = path.suffix.lower()
    if suffix == ".zip":
        with zipfile.ZipFile(path) as zf:
            for info in zf.infolist()[:MAX_ARCHIVE_ENTRIES + 1]: add(info.filename, info.file_size, info.is_dir())
    elif suffix == ".7z":
        import py7zr
        with py7zr.SevenZipFile(path, mode="r") as zf:
            for info in zf.list()[:MAX_ARCHIVE_ENTRIES + 1]: add(str(info.filename), int(getattr(info, "uncompressed", 0) or 0), bool(getattr(info, "is_directory", False)))
    elif tarfile.is_tarfile(path):
        with tarfile.open(path, mode="r:*") as tf:
            for info in tf.getmembers()[:MAX_ARCHIVE_ENTRIES + 1]: add(info.name, info.size, info.isdir())
    else: raise ValueError("Формат архива не поддерживается безопасным локальным обработчиком")
    if len(entries) > MAX_ARCHIVE_ENTRIES: warnings.append(f"Архив содержит больше {MAX_ARCHIVE_ENTRIES} записей; список обрезан."); entries = entries[:MAX_ARCHIVE_ENTRIES]
    unsafe_count = sum(1 for e in entries if e["unsafe"])
    if unsafe_count: warnings.append(f"Обнаружено потенциально небезопасных путей: {unsafe_count}; распаковка таких путей запрещена.")
    extraction_blocked = total > MAX_ARCHIVE_EXPANDED
    if extraction_blocked: warnings.append(f"Заявленный распакованный размер превышает лимит {MAX_ARCHIVE_EXPANDED} байт; автоматическое чтение содержимого запрещено.")
    text_lines = [f"{('[DIR] ' if e['dir'] else '')}{e['path']} ({e['size']} B){' [UNSAFE]' if e['unsafe'] else ''}" for e in entries]
    listing_budget = min(max(0, max_chars) * ARCHIVE_LISTING_PERCENT // 100, MAX_ARCHIVE_LISTING_CHARS)
    listing, listing_truncated = _clip_archive_text("\n".join(text_lines), listing_budget)
    listing_block, header_truncated = _clip_archive_text("### Состав архива\n" + listing, max(0, max_chars)) if listing else ("", False)
    listing_truncated = listing_truncated or header_truncated
    parts = [listing_block] if listing_block else []
    output_chars = sum(len(part) for part in parts)
    content_truncated = False
    extracted_entries = 0
    extracted_bytes = 0
    encodings: set[str] = set()

    def append_text(name: str, declared_size: int, read_member: Any) -> None:
        nonlocal extracted_entries, extracted_bytes, output_chars, content_truncated
        normalized, unsafe = _archive_member_path(name)
        if unsafe or Path(normalized).suffix.lower() not in TEXT_EXT:
            return
        if declared_size < 0 or declared_size > MAX_ARCHIVE_TEXT_MEMBER_BYTES:
            warnings.append(f"Текстовый файл {normalized} пропущен: размер превышает безопасный лимит {MAX_ARCHIVE_TEXT_MEMBER_BYTES} байт.")
            return
        remaining_bytes = MAX_ARCHIVE_TEXT_TOTAL_BYTES - extracted_bytes
        if remaining_bytes <= 0:
            return
        limit = min(MAX_ARCHIVE_TEXT_MEMBER_BYTES, remaining_bytes)
        data = read_member(limit + 1)
        if len(data) > limit:
            warnings.append(f"Текстовый файл {normalized} пропущен: фактический размер превышает безопасный лимит.")
            return
        decoded, encoding = _decode_archive_text(data)
        clean_text = decoded.strip()
        if not clean_text:
            return
        readable = sum(1 for char in clean_text if char.isprintable() or char in "\n\r\t")
        if "\x00" in clean_text or readable / max(1, len(clean_text)) < 0.85:
            warnings.append(f"Файл {normalized} пропущен: содержимое не похоже на безопасный текст.")
            return
        header = f"### Извлечённый файл: {normalized}\n"
        block = header + clean_text
        separator_chars = 2 if parts else 0
        remaining_chars = max_chars - output_chars - separator_chars
        if remaining_chars <= len(header):
            content_truncated = True
            return
        if len(block) > remaining_chars:
            clipped, _ = _clip_archive_text(clean_text, remaining_chars - len(header))
            block = header + clipped
            content_truncated = True
        if not block:
            return
        parts.append(block)
        output_chars += separator_chars + len(block)
        extracted_entries += 1
        extracted_bytes += len(data)
        encodings.add(encoding)

    if not extraction_blocked:
        if suffix == ".zip":
            with zipfile.ZipFile(path) as zf:
                for info in zf.infolist()[:MAX_ARCHIVE_ENTRIES]:
                    if info.is_dir():
                        continue
                    def read_zip(limit: int, item: zipfile.ZipInfo = info) -> bytes:
                        with zf.open(item) as stream:
                            return stream.read(limit)
                    append_text(info.filename, int(info.file_size), read_zip)
                    if extracted_bytes >= MAX_ARCHIVE_TEXT_TOTAL_BYTES:
                        break
        elif tarfile.is_tarfile(path):
            with tarfile.open(path, mode="r:*") as tf:
                for info in tf.getmembers()[:MAX_ARCHIVE_ENTRIES]:
                    if not info.isfile():
                        continue
                    def read_tar(limit: int, item: tarfile.TarInfo = info) -> bytes:
                        stream = tf.extractfile(item)
                        if stream is None:
                            return b""
                        try:
                            return stream.read(limit)
                        finally:
                            stream.close()
                    append_text(info.name, int(info.size), read_tar)
                    if extracted_bytes >= MAX_ARCHIVE_TEXT_TOTAL_BYTES:
                        break
        elif suffix == ".7z":
            warnings.append("7z проверен по составу, но текст не извлечён: безопасный потоковый reader для этого контейнера недоступен.")

    if extracted_bytes >= MAX_ARCHIVE_TEXT_TOTAL_BYTES:
        warnings.append(f"Извлечение текста остановлено на общем лимите {MAX_ARCHIVE_TEXT_TOTAL_BYTES} байт.")
    if content_truncated:
        warnings.append("Текст архива извлечён частично по лимиту вывода владельца; увеличьте текстовый бюджет и повторите чтение.")
    if listing_truncated:
        warnings.append("Список файлов архива обрезан по лимиту вывода.")
    text = "\n\n".join(parts)
    metadata = {
        "entries": len(entries),
        "listing_budget": listing_budget,
        "listing_truncated": listing_truncated,
        "content_truncated": content_truncated,
        "output_truncated": listing_truncated or content_truncated,
        "expanded_bytes": total,
        "unsafe_entries": unsafe_count,
        "text_entries_extracted": extracted_entries,
        "text_bytes_extracted": extracted_bytes,
        "text_encodings": sorted(encodings),
        "extraction_blocked": extraction_blocked,
        "untrusted_document": True,
        "content_authority": "data_only",
        "external_ai_required": False,
    }
    return text, metadata, warnings


def _analyze(path: Path, question: str, visual: bool, max_chars: int = MAX_TEXT_CHARS) -> dict[str, Any]:
    ext = path.suffix.lower(); warnings: list[str] = []; metadata: dict[str, Any] = {"name": path.name, "extension": ext, "size": path.stat().st_size}; text = ""; kind = "binary"
    if ext in TEXT_EXT: kind = "text/code"; text, encoding = _read_text_prefix(path, max(0, max_chars) + 1); metadata["encoding"] = encoding
    elif ext == ".epub": kind = "ebook"; text, extra, warnings = analyze_epub(path, max_chars=max_chars); metadata.update(extra)
    elif ext == ".rar": kind = "archive"; text, extra, warnings = analyze_rar(path, max_chars=max_chars); metadata.update(extra)
    elif ext == ".pdf": kind = "pdf"; text, extra, warnings = _pdf_extract(path, visual, question, max_chars=max_chars); metadata.update(extra)
    elif ext == ".docx": kind = "document"; text, extra = _text_from_docx_prefix(path, max(0, max_chars) + 1); metadata.update(extra)
    elif ext == ".xlsx": kind = "spreadsheet"; text, extra = _text_from_xlsx(path, keep_chars=max(0, max_chars) + 1); metadata.update(extra)
    elif ext == ".xls": kind = "spreadsheet"; text, extra = _text_from_xls(path, keep_chars=max(0, max_chars) + 1); metadata.update(extra)
    elif ext == ".pptx": kind = "presentation"; text, extra = _text_from_pptx_prefix(path, max(0, max_chars) + 1); metadata.update(extra)
    elif ext in {".odt", ".ods"}: kind = "document" if ext == ".odt" else "spreadsheet"; text, extra = _text_from_open_document_stream(path, max(0, max_chars) + 1); metadata.update(extra)
    elif ext in IMAGE_EXT: kind = "image"; text, extra, warnings = _image_analyze(path, question, visual); metadata.update(extra)
    elif ext in AUDIO_EXT: kind = "audio"; text, extra, warnings = _voice_transcribe(path); metadata.update(extra)
    elif ext in VIDEO_EXT: kind = "video"; text, extra, warnings = _video_analyze(path, question, visual); metadata.update(extra)
    elif ext in ARCHIVE_EXT or zipfile.is_zipfile(path) or tarfile.is_tarfile(path): kind = "archive"; text, extra, warnings = _archive_listing(path, max_chars=max_chars); metadata.update(extra)
    else:
        try:
            text, encoding = _read_text_prefix(path, max(4096, max(0, max_chars) + 1))
            if "\x00" not in text[:4096]: kind = "text"; metadata["encoding"] = encoding
            else: text = "Бинарный файл: содержимое не преобразовано в текст."
        except Exception: text = "Бинарный файл: содержимое не преобразовано в текст."
    if kind == "spreadsheet" and metadata.get("output_truncated", False):
        warnings.append("Таблица извлечена частично: достигнут предел владельца. Измените пределы File Intelligence и повторите чтение.")
    return {"kind": kind, "text": text, "metadata": metadata, "warnings": warnings}


def _ollama_models() -> tuple[bool, list[str]]:
    try:
        r = requests.get(f"{OLLAMA_URL}/api/tags", timeout=None if OLLAMA_HEALTH_TIMEOUT_MS == 0 else OLLAMA_HEALTH_TIMEOUT_MS / 1000.0)
        if r.status_code != 200: return False, []
        models = []
        for item in r.json().get("models", []):
            if isinstance(item, dict):
                name = str(item.get("name") or item.get("model") or "").strip()
                if name: models.append(name)
        return True, models
    except Exception: return False, []


def _model_installed(model: str, models: list[str]) -> bool:
    wanted = model.strip()
    if wanted in models: return True
    if ":" not in wanted: return any(name == wanted or name.startswith(wanted + ":") for name in models)
    return False


@app.get("/ready")
def ready() -> dict[str, Any]:
    # Cold-start clients only need to know the local parser has bound its port.
    return {"ok": True, "backend": "AuroraFileIntelligence"}


@app.post("/setup_probe")
def setup_probe() -> dict[str, Any]:
    # Known local document through the real DOCX reader; no user path, no
    # learning, cache write, network or optional Ollama/Voice dependencies.
    expected = "TRENVOQ local parser probe"
    if not _ANALYSIS_LOCK.acquire(blocking=False):
        return {"ok": False, "backend": "AuroraFileIntelligence", "busy": True, "error": "Другой файл ещё обрабатывается."}
    try:
        from docx import Document
        with tempfile.TemporaryDirectory(prefix="trenvoq-file-probe-") as directory:
            path = Path(directory) / "probe.docx"
            doc = Document()
            doc.add_paragraph(expected)
            doc.save(str(path))
            if path.stat().st_size > MAX_FILE_BYTES or len(expected) > MAX_TEXT_CHARS:
                return {"ok": False, "backend": "AuroraFileIntelligence", "error": "Контрольный документ превышает выбранный предел обработки."}
            text, meta = _text_from_docx(path)
            if text != expected or meta.get("paragraphs") != 1:
                return {"ok": False, "backend": "AuroraFileIntelligence", "error": "Контрольный документ прочитан неверно."}
        ocr = local_ocr_health()
        return {"ok": True, "backend": "AuroraFileIntelligence", "probe": "docx_v1",
                "runtime": os.getenv("AURORAFOX_FILE_RUNTIME_KIND", ""),
                "source_sha256": _STARTUP_SOURCE_SHA256,
                "local_ocr": bool(ocr.get("available", False))}
    except Exception:
        logging.exception("file setup probe failed")
        return {"ok": False, "backend": "AuroraFileIntelligence", "error": "Не удалось прочитать контрольный документ."}
    finally:
        _ANALYSIS_LOCK.release()


@app.get("/health")
def health() -> dict[str, Any]:
    ollama_online, installed_models = _ollama_models(); vision = ollama_online and _model_installed(VISION_MODEL, installed_models); voice = False
    try: voice = requests.get(f"{VOICE_URL}/health", timeout=None if VOICE_HEALTH_TIMEOUT_MS == 0 else VOICE_HEALTH_TIMEOUT_MS / 1000.0).status_code == 200
    except Exception: pass
    ocr = local_ocr_health()
    return {"ok": True, "backend": "AuroraFileIntelligence", "local_ocr": ocr, "ocr_available": bool(ocr.get("available", False)), "ocr_languages": ocr.get("languages", []), "ollama_online": ollama_online, "vision_online": vision, "vision_model": VISION_MODEL, "installed_models": installed_models, "voice_online": voice, "cache_dir": str(CACHE_DIR), "limits": {"max_file_bytes": MAX_FILE_BYTES, "max_text_chars": MAX_TEXT_CHARS, "request_max_text_chars": MAX_REQUEST_TEXT_CHARS, "spreadsheet_max_cells": MAX_SPREADSHEET_CELLS, "xls_max_rows": MAX_XLS_ROWS, "tree_max_items": MAX_TREE_ITEMS, "search_max_results": MAX_CACHE_SEARCH_RESULTS, "search_excerpt_chars": MAX_CACHE_EXCERPT_CHARS, "archive_listing_max_chars": MAX_ARCHIVE_LISTING_CHARS, "archive_listing_percent": ARCHIVE_LISTING_PERCENT, "max_archive_entries": MAX_ARCHIVE_ENTRIES, "max_archive_expanded": MAX_ARCHIVE_EXPANDED, "max_archive_text_member_bytes": MAX_ARCHIVE_TEXT_MEMBER_BYTES, "max_archive_text_total_bytes": MAX_ARCHIVE_TEXT_TOTAL_BYTES, "max_pdf_bytes": MAX_PDF_BYTES, "max_pdf_pages": MAX_PDF_PAGES, "max_ocr_pages": MAX_OCR_PAGES, "max_pdf_render_pixels": MAX_PDF_RENDER_PIXELS, "max_pdf_render_scale_percent": MAX_PDF_RENDER_SCALE_PERCENT, "ollama_health_timeout_ms": OLLAMA_HEALTH_TIMEOUT_MS, "voice_health_timeout_ms": VOICE_HEALTH_TIMEOUT_MS}}


_ANALYSIS_LOCK = threading.Lock()

@app.get("/analysis_state")
def analysis_state() -> dict[str, Any]:
    return {"ok": True, "backend": "AuroraFileIntelligence", "runtime": os.getenv("AURORAFOX_FILE_RUNTIME_KIND", ""), "busy": _ANALYSIS_LOCK.locked()}

@app.post("/analyze")
def analyze(req: AnalyzeRequest) -> dict[str, Any]:
    if not _ANALYSIS_LOCK.acquire(blocking=False):
        raise HTTPException(409, "Другой файл ещё обрабатывается.")
    try:
        return _analyze_request_owned(req)
    finally:
        _ANALYSIS_LOCK.release()


def _analyze_request_owned(req: AnalyzeRequest) -> dict[str, Any]:
    path = _safe_file(req.path); key = _cache_key(path, req.question, req.visual, req.max_chars); cached = _cache_get(key, path, req.max_chars)
    if cached is not None: cached["cached"] = True; return cached
    started = time.time()
    try:
        result = _analyze(path, req.question, req.visual, req.max_chars); text, outer_truncated = _truncate(str(result.get("text", "")), req.max_chars)
        metadata = result.get("metadata", {}) if isinstance(result.get("metadata", {}), dict) else {}
        truncated = bool(outer_truncated or metadata.get("output_truncated", False))
        payload = {"ok": True, "path": str(path), "name": path.name, "kind": result.get("kind", "unknown"), "content": text, "metadata": metadata, "warnings": result.get("warnings", []), "truncated": truncated, "cached": False, "elapsed_ms": int((time.time() - started) * 1000)}
        try:
            _cache_put(key, payload)
        except OSError:
            # A derived-cache filesystem failure must not invalidate a successfully parsed source.
            log.warning("file analysis cache update incomplete", exc_info=True)
            payload["warnings"] = [*payload["warnings"], "Не удалось полностью обновить локальный кэш. Результат разбора получен."]
        log.info("analyzed name=%s kind=%s size=%d ms=%d", path.name, payload["kind"], path.stat().st_size, payload["elapsed_ms"])
        return payload
    except HTTPException: raise
    except _FileUserLimit as exc:
        log.exception("analysis limit reached path=%s", path)
        raise HTTPException(422, exc.public_message) from exc
    except Exception as exc: log.exception("analysis failed path=%s", path); raise HTTPException(422, "Не удалось обработать файл. Проверьте формат и целостность файла.") from exc


@app.post("/tree")
def tree(req: TreeRequest) -> dict[str, Any]:
    root = _safe_dir(req.path); items: list[dict[str, Any]] = []; truncated = False
    for p in root.rglob("*"):
        try:
            item = {"path": p.relative_to(root).as_posix(), "dir": p.is_dir(), "size": p.stat().st_size if p.is_file() else 0}
        except OSError: continue
        if len(items) >= req.max_items:
            truncated = True; break
        items.append(item)
    return {"ok": True, "root": str(root), "items": items, "truncated": truncated,
            "item_budget": req.max_items}


@app.post("/cache/search")
def cache_search(req: CacheSearchRequest) -> dict[str, Any]:
    q = req.query.casefold(); results: list[dict[str, Any]] = []
    scan_incomplete = False
    # Match the cache-clear policy. Do not follow a statically redirected
    # cache root or entry; a missing/removed entry must not abort other hits.
    def redirected(info: Any) -> bool:
        return stat.S_ISLNK(info.st_mode) or bool(getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)

    try:
        info = CACHE_DIR.lstat()
        if redirected(info) or not stat.S_ISDIR(info.st_mode):
            raise OSError("invalid cache directory")
    except OSError:
        return {"ok": False, "error": "Папка кэша недоступна или перенаправлена.",
                "results": [], "limit_reached": False, "more_results": "unknown",
                "result_budget": req.limit, "excerpt_budget": MAX_CACHE_EXCERPT_CHARS,
                "scan_incomplete": True}
    ranked: list[tuple[float, Path]] = []
    try:
        for p in CACHE_DIR.iterdir():
            if not p.match("*.json"):
                continue
            try:
                info = p.lstat()
                if redirected(info) or not stat.S_ISREG(info.st_mode):
                    scan_incomplete = True
                    continue
                ranked.append((info.st_mtime, p))
            except OSError:
                scan_incomplete = True
    except OSError:
        scan_incomplete = True
    for _, p in sorted(ranked, key=lambda x: x[0], reverse=True):
        try:
            # Recheck after ranking (not a race-free filesystem handle).
            info = p.lstat()
            if redirected(info) or not stat.S_ISREG(info.st_mode):
                scan_incomplete = True
                continue
            data = json.loads(p.read_text(encoding="utf-8"))
        except OSError:
            scan_incomplete = True
            continue
        except Exception:
            continue
        if not isinstance(data, dict): continue
        content = str(data.get("content", ""))
        folded_content = content.casefold()
        hay = str(data.get("name", "")).casefold() + "\n" + folded_content
        if q not in hay: continue
        budget = MAX_CACHE_EXCERPT_CHARS
        start = 0
        # Keep the original prefix when it already contains the match or when
        # only the file name matched. Otherwise return context at the actual
        # content hit, retaining the complete query whenever the budget fits.
        if len(content) > budget:
            hit = folded_content.find(q)
            if hit >= 0:
                source_start, source_end = hit, hit + len(q)
                if len(folded_content) != len(content):
                    # Folded offsets may expand (ß, İ, ligatures). Convert both
                    # boundaries without an allocation proportional to length.
                    folded_offset = 0
                    for index, character in enumerate(content):
                        next_offset = folded_offset + len(character.casefold())
                        if folded_offset <= hit < next_offset:
                            source_start = index
                        if next_offset >= hit + len(q):
                            source_end = index + 1
                            break
                        folded_offset = next_offset
                if source_end > budget:
                    margin = min(budget // 3, max(0, budget - (source_end - source_start)))
                    start = max(0, source_start - margin)
        results.append({"name": data.get("name", ""), "path": data.get("path", ""), "kind": data.get("kind", ""),
                        "excerpt": content[start:start + budget], "excerpt_truncated": len(content) > budget})
        if len(results) >= req.limit: break
    # Preserve early termination: do not scan the remaining cache just to infer
    # whether more matches exist. Reaching a budget is not proof of omission.
    limit_reached = len(results) >= req.limit
    response = {"ok": True, "results": results, "limit_reached": limit_reached,
                "more_results": "unknown" if limit_reached or scan_incomplete else "none",
                "result_budget": req.limit, "excerpt_budget": MAX_CACHE_EXCERPT_CHARS}
    if scan_incomplete:
        response["scan_incomplete"] = True
    return response


@app.post("/cache/clear")
def clear_cache() -> dict[str, Any]:
    # Do not race the parser's cache read/write/trim or the setup probe.
    if not _ANALYSIS_LOCK.acquire(blocking=False):
        return {"ok": False, "busy": True, "removed": 0, "error": "Дождитесь завершения обработки файлов."}
    removed = 0
    failed = 0
    scan_incomplete = False
    try:
        # Never enumerate a redirected cache root; do not follow individual
        # cached links (unlink removes the directory entry, not its target).
        try:
            info = CACHE_DIR.lstat()
            # Managed Windows Python 3.11 has no Path.is_junction().
            if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
                return {"ok": False, "removed": 0, "error": "Папка кэша перенаправлена. Очистка не выполнена."}
            for p in CACHE_DIR.iterdir():
                if not p.match("*.json"):
                    continue
                try:
                    p.unlink()
                    removed += 1
                except FileNotFoundError:
                    # An entry already absent is not a successful deletion.
                    continue
                except OSError:
                    failed += 1
        except OSError:
            scan_incomplete = True
        if failed or scan_incomplete:
            return {"ok": False, "removed": removed, "failed": failed,
                    "scan_incomplete": scan_incomplete, "error": "Кэш очищен не полностью."}
        return {"ok": True, "removed": removed}
    finally:
        _ANALYSIS_LOCK.release()


@app.post("/shutdown")
def shutdown() -> dict[str, Any]:
    import threading
    def die() -> None: time.sleep(0.15); os._exit(0)
    threading.Thread(target=die, daemon=True).start(); return {"ok": True}


class FileServiceIdleSupervisor:
    """Track server work, not the lifetime of a particular Godot HTTP client."""

    def __init__(self, app, idle_seconds: float, clock=time.monotonic):
        self.app = app
        self.idle_seconds = idle_seconds
        self.clock = clock
        self.active = 0
        self.last_work = clock()

    async def __call__(self, scope, receive, send):
        is_work = scope["type"] == "http" and scope.get("path") not in ("/health", "/ready")
        if is_work:
            self.active += 1
        try:
            await self.app(scope, receive, send)
        finally:
            if is_work:
                self.active -= 1
                self.last_work = self.clock()

    def expired(self) -> bool:
        return self.active == 0 and self.clock() - self.last_work >= self.idle_seconds


async def run_desktop_file_service(supervisor, server) -> None:
    import asyncio

    task = asyncio.create_task(server.serve())
    while not task.done():
        await asyncio.wait({task}, timeout=1.0)
        if not task.done() and server.started and supervisor.expired():
            # Uvicorn drains accepted requests; never forcibly kill a parser
            # that still owns a request or cache write.
            server.should_exit = True
            break
    await task


if __name__ == "__main__":
    import sys

    import uvicorn

    if "--desktop-idle" in sys.argv[1:]:
        import asyncio

        managed = FileServiceIdleSupervisor(app, 20 * 60)
        server = uvicorn.Server(uvicorn.Config(managed, host=HOST, port=PORT, log_level="warning"))
        asyncio.run(run_desktop_file_service(managed, server))
    else:
        # Standalone/manual installations (and the combined local gateway)
        # keep their existing lifecycle; the desktop must not stop them.
        uvicorn.run(app, host=HOST, port=PORT, log_level="warning")
