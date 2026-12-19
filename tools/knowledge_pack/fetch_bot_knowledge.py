"""Read-only download/preflight for one explicitly approved public catalog snapshot.

The output is a verified staging directory, not an installed TRENVOQ knowledge
base. No material is executed, imported into memory, or uploaded.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import stat
import tempfile
from pathlib import Path
from typing import Callable
from urllib.request import HTTPRedirectHandler, Request, build_opener

REPO = "Treninem/Bot-Knowledge"
COMMIT = "4286695cd47f71b875fc24b350994afce02767d1"
MANIFEST_SHA = "7d9ab1ce0544585cd93ebbb90d618755d6b7251fea960fe246aad9a0e0c0b43c"
RAW = f"https://raw.githubusercontent.com/{REPO}/{COMMIT}/"
MAX_FILE = 3 * 1024 * 1024
MAX_TOTAL = 14 * 1024 * 1024
MAX_PACKS = 70
PACKAGE = re.compile(r"packs/ru/[a-z0-9_]+[.]json\Z")
SHA256 = re.compile(r"[0-9a-f]{64}\Z")


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):  # pragma: no cover - network boundary
        return None


def read_remote(relative: str) -> bytes:
    if relative != "manifest.json" and PACKAGE.fullmatch(relative) is None:
        raise ValueError("Разрешены только файлы утверждённого каталога.")
    request = Request(RAW + relative, headers={"User-Agent": "TRENVOQ-Knowledge-Preflight/1"})
    with build_opener(NoRedirect()).open(request, timeout=12) as response:
        return response.read(MAX_FILE + 1)


def digest(payload: bytes) -> str:
    return hashlib.sha256(payload).hexdigest()


def verify(read: Callable[[str], bytes], expected_manifest_sha: str = MANIFEST_SHA):
    raw = read("manifest.json")
    if len(raw) > MAX_FILE or digest(raw) != expected_manifest_sha:
        raise ValueError("Контрольная сумма манифеста не совпала с утверждённой.")
    manifest = json.loads(raw)
    if not isinstance(manifest, dict) or type(manifest.get("schema_version")) is not int or manifest["schema_version"] != 1:
        raise ValueError("Неподдерживаемая схема Bot-Knowledge.")
    rows = manifest.get("packs")
    if not isinstance(rows, list) or not 1 <= len(rows) <= MAX_PACKS:
        raise ValueError("Недопустимое число пакетов.")
    paths: set[str] = set()
    for row in rows:
        path = row.get("path") if isinstance(row, dict) else None
        sha = row.get("sha256") if isinstance(row, dict) else None
        if not isinstance(path, str) or not PACKAGE.fullmatch(path) or path in paths:
            raise ValueError("Недопустимый или повторный путь пакета.")
        if not isinstance(sha, str) or not SHA256.fullmatch(sha):
            raise ValueError("У пакета нет допустимой контрольной суммы.")
        paths.add(path)
    yield "manifest.json", raw
    total = len(raw)
    for row in rows:
        path = row["path"]
        body = read(path)
        total += len(body)
        if len(body) > MAX_FILE or total > MAX_TOTAL or digest(body) != row["sha256"]:
            raise ValueError(f"Недопустимый объём или неверный SHA-256: {path}")
        if not isinstance(json.loads(body), (dict, list)):
            raise ValueError(f"Неизвестный JSON-пакет: {path}")
        yield path, body


def stage(read: Callable[[str], bytes], output: Path, expected_manifest_sha: str = MANIFEST_SHA) -> int:
    output = output.absolute()
    if output.exists() or output.is_symlink():
        raise FileExistsError("Каталог уже существует; проверенный кэш не перезаписывается.")
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(tempfile.mkdtemp(prefix=".bot-knowledge-", dir=output.parent))
    # Exclusively reserve the name so no concurrent run can overwrite a cache.
    reservation = output.with_name(output.name + ".lock")
    try:
        reservation.mkdir()
    except Exception:
        shutil.rmtree(temporary)
        raise
    try:
        count = 0
        for relative, body in verify(read, expected_manifest_sha):
            target = temporary / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(body)
            count += 1
        if output.exists() or output.is_symlink():
            raise FileExistsError("Каталог появился во время загрузки.")
        temporary.rename(output)
        return count - 1
    finally:
        if temporary.exists():
            shutil.rmtree(temporary)
        reservation.rmdir()


def audit_local(directory: Path, expected_manifest_sha: str = MANIFEST_SHA) -> int:
    """Verify the exact staged tree without downloading, copying, or importing."""
    def expect_dir(path: Path) -> None:
        if not stat.S_ISDIR(path.lstat().st_mode):
            raise ValueError(f"Требуется обычный каталог: {path.name}")

    expect_dir(directory)
    expect_dir(directory / "packs")
    packs = directory / "packs" / "ru"
    expect_dir(packs)

    def read(relative: str) -> bytes:
        path = directory / relative
        if not stat.S_ISREG(path.lstat().st_mode):
            raise ValueError(f"Требуется обычный файл каталога: {relative}")
        with path.open("rb") as stream:
            return stream.read(MAX_FILE + 1)

    expected_packs = {
        Path(relative).name
        for relative, _ in verify(read, expected_manifest_sha)
        if relative != "manifest.json"
    }

    def check_members(path: Path, expected: set[str]) -> None:
        remaining = expected.copy()
        for entry in path.iterdir():
            if entry.name not in remaining:
                raise ValueError(f"Лишний файл или каталог: {entry.name}")
            remaining.remove(entry.name)
        if remaining:
            raise ValueError(f"В каталоге отсутствуют ожидаемые записи: {sorted(remaining)}")

    check_members(directory, {"manifest.json", "packs"})
    check_members(directory / "packs", {"ru"})
    check_members(packs, expected_packs)
    return len(expected_packs)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    mode = p.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check-only", type=Path, help="Сверить существующий каталог без записи и сети")
    mode.add_argument("--output", type=Path, help="Новый каталог для проверенных файлов")
    p.add_argument("--source-dir", type=Path, help="Проверить локальную копию вместо выхода в сеть")
    args = p.parse_args()
    if args.check_only is not None:
        if args.source_dir is not None:
            p.error("--source-dir используется только с --output")
        try:
            count = audit_local(args.check_only)
        except (OSError, ValueError) as exc:
            p.exit(2, message=f"Проверка каталога не прошла: {exc}\n")
        print(f"Сверено {count} пакетов из {REPO}@{COMMIT[:7]}. Каталог не менялся.")
        return 0
    if args.source_dir is None:
        reader = read_remote
    else:
        def reader(relative: str) -> bytes:
            with (args.source_dir / relative).open("rb") as stream:
                return stream.read(MAX_FILE + 1)
    try:
        count = stage(reader, args.output)
    except (OSError, ValueError) as exc:
        p.exit(2, message=f"Проверка каталога не прошла: {exc}\n")
    print(f"Проверено {count} пакетов из {REPO}@{COMMIT[:7]}. Данные сохранены без импорта.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
