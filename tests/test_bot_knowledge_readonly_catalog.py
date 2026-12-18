import importlib.util
import json
from pathlib import Path

import pytest

MODULE = Path(__file__).resolve().parents[1] / "tools/knowledge_pack/fetch_bot_knowledge.py"
spec = importlib.util.spec_from_file_location("public_catalog", MODULE)
code = importlib.util.module_from_spec(spec)
assert spec.loader
spec.loader.exec_module(code)


def fixture(path="packs/ru/help.json"):
    payload = b'{"value":"reviewed"}'
    meta = json.dumps({"schema_version": 1, "packs": [{"path": path, "sha256": code.digest(payload)}]}).encode()
    return {"manifest.json": meta, path: payload}, code.digest(meta)


def test_verifies_and_refuses_to_replace_cache(tmp_path):
    inputs, pinned = fixture()
    target = tmp_path / "cached"
    assert code.stage(inputs.__getitem__, target, pinned) == 1
    assert (target / "packs/ru/help.json").read_bytes() == inputs["packs/ru/help.json"]
    with pytest.raises(FileExistsError):
        code.stage(inputs.__getitem__, target, pinned)


def test_failed_digest_is_not_published(tmp_path):
    inputs, pinned = fixture()
    inputs["packs/ru/help.json"] = b'{"value":"changed"}'
    target = tmp_path / "missing"
    with pytest.raises(ValueError, match="SHA-256"):
        code.stage(inputs.__getitem__, target, pinned)
    assert list(tmp_path.iterdir()) == []


@pytest.mark.parametrize("path", ["packs/ru/../../evil.json", "https://example.com/file", "packs/unknown/file.json"])
def test_rejects_all_unapproved_paths_before_fetch(path):
    inputs, pinned = fixture(path)
    checked = []
    def fetch(relative):
        checked.append(relative)
        return inputs[relative]
    with pytest.raises(ValueError, match="путь"):
        list(code.verify(fetch, pinned))
    assert checked == ["manifest.json"]


def test_offline_audit_rechecks_without_writes(tmp_path, monkeypatch, capsys):
    inputs, pinned = fixture()
    target = tmp_path / "cache"
    code.stage(inputs.__getitem__, target, pinned)
    before = {p.relative_to(target): (p.read_bytes(), p.stat().st_mtime_ns)
              for p in target.rglob("*") if p.is_file()}
    audit = code.audit_local
    monkeypatch.setattr(code, "audit_local", lambda path: audit(path, pinned))
    monkeypatch.setattr(code, "read_remote", lambda path: pytest.fail("Unexpected network read"))
    monkeypatch.setattr("sys.argv", ["catalog", "--check-only", str(target)])
    assert code.main() == 0
    assert "Сверено 1 пакетов" in capsys.readouterr().out
    assert before == {p.relative_to(target): (p.read_bytes(), p.stat().st_mtime_ns)
                      for p in target.rglob("*") if p.is_file()}


@pytest.mark.parametrize("change", ["changed", "missing", "extra"])
def test_offline_audit_rejects_changed_cache(tmp_path, change):
    inputs, pinned = fixture()
    target = tmp_path / "cache"
    code.stage(inputs.__getitem__, target, pinned)
    pack = target / "packs/ru/help.json"
    if change == "changed":
        pack.write_bytes(b'{"value":"changed"}')
        error = ValueError
    elif change == "missing":
        pack.unlink()
        error = FileNotFoundError
    else:
        (pack.parent / "not_in_manifest.json").write_text("{}")
        error = ValueError
    with pytest.raises(error):
        code.audit_local(target, pinned)
