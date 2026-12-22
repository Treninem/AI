"""Generate one pinned Windows 1.5.0.4 offer from the exact tested EXE."""
from pathlib import Path
import hashlib, json, shutil, stat, sys, zipfile

def digest(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def verify(condition, message):
    if not condition: raise SystemExit(message)

src, spec, out = map(Path, sys.argv[1:])
verify(digest(spec) == "c5b8a44c7226515f4e67679613e14ddc38cafdcadbeb03137cba28e1128acbb4", "reviewed offer template mismatch")
verify(src.stat().st_size == 107710344 and digest(src) == "3bb536dc6be8c0544b371221fee59edbc6fe19fcf9ebe8c36371b3bbe8ec8ebe", "qualified Windows executable mismatch")
out.mkdir()
name = "TRENVOQ-AI-Windows-components.zip"
base = "https://github.com/Treninem/AI/releases/download/v1.5.0.5/"
p = out / name
meta = zipfile.ZipInfo("AuroraFox.exe", (1980, 1, 1, 0, 0, 0))
meta.create_system = 3
meta.external_attr = (stat.S_IFREG | 0o644) << 16
meta.compress_type = zipfile.ZIP_DEFLATED
meta.file_size = src.stat().st_size
with zipfile.ZipFile(p, "x") as archive, archive.open(meta, "w") as w, src.open("rb") as r:
    shutil.copyfileobj(r, w)
with zipfile.ZipFile(p) as archive:
    verify(archive.namelist() == ["AuroraFox.exe"], "unexpected archive entries")
    with archive.open("AuroraFox.exe") as r:
        verify(hashlib.file_digest(r, "sha256").hexdigest() == digest(src), "overlay changes executable")
size, sha = p.stat().st_size, digest(p)
verify(0 < size < 55_000_000, "component overlay exceeds allowed size")
chunk = name + ".chunk-000"
shutil.copyfile(p, out / chunk)
verify(digest(out / chunk) == sha, "chunk bytes differ")
offer = json.loads(spec.read_bytes())
component = offer["windows_components"]
component["asset"] = {"url": base+name, "size": size, "sha256": sha,
                      "parts": [{"name": chunk, "url": base+chunk, "size": size, "sha256": sha}]}
component["descriptor"]["overlay"] = {"size": size, "sha256": sha}
verify(set(offer) == {"version", "channel", "windows_components"} and offer["version"] == "1.5.0.5" and offer["channel"] == "stable" and component["descriptor"]["base_version"] == "1.5.0.4", "offer scope mismatch")
(out / "update.json").write_text(json.dumps(offer, indent=2) + "\n", encoding="utf-8")
print("QUALIFIED_SCOPE_WINDOWS_04_ONLY", size, sha)
