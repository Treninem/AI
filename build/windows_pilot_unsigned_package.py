"""Assemble an unsigned EXE-only pilot against the verified Windows baseline."""
import hashlib
import json
import re
import subprocess
import sys
import zipfile
from pathlib import Path

base, target, scratch, out = map(Path, sys.argv[1:5])
commit = sys.argv[5]
app = "AuroraFox.exe"
model = "core_runtime/engine/aurorafox-core.gguf"
engine = "core_runtime/engine/llama-server.exe"
names = (app, engine, model)

def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

if (
    not re.fullmatch(r"[a-f0-9]{40}", commit)
    or sha(base / model) != "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"
    or sha(base / app) == sha(target)
):
    raise SystemExit("Unexpected baseline or identical target")
scratch.mkdir()
for label in ("base", "target"):
    with zipfile.ZipFile(scratch / (label + ".zip"), "x", zipfile.ZIP_STORED) as z:
        for name in names:
            z.write(target if label == "target" and name == app else base / name, name)
subprocess.run(
    [
        sys.executable, "build/windows_component_artifact.py",
        "--base-zip", str(scratch / "base.zip"), "--target-zip", str(scratch / "target.zip"),
        "--base-version", "1.5.0.4", "--target-version", "1.5.0.5",
        "--base-commit", "0e5e2e2ba187c961293822e8ff1248026f9e63f0",
        "--target-commit", commit, "--output", str(out), "--component-feed",
    ],
    check=True,
)
feed = json.loads((out / "component-feed.unsigned.json").read_text())
d, asset = feed["descriptor"], feed["asset"]
with zipfile.ZipFile(out / "TRENVOQ-AI-Windows-components.zip") as z:
    if z.namelist() != [app] or z.testzip() is not None:
        raise SystemExit("Unexpected overlay contents")
old = {r["path"]: r for r in feed["base_files"]}
new = {r["path"]: r for r in d["files"]}
if (
    set(old) != set(names) or set(new) != set(names)
    or any(old[n] != new[n] for n in (engine, model))
    or new[app]["sha256"] != sha(target)
):
    raise SystemExit("Unexpected recipe inventory")
whole = hashlib.sha256()
for i, r in enumerate(asset["parts"]):
    name = f"TRENVOQ-AI-Windows-components.zip.chunk-{i:03d}"
    part = out / name
    if r["name"] != name or part.stat().st_size != r["size"] or sha(part) != r["sha256"]:
        raise SystemExit("Unexpected transfer part")
    with part.open("rb") as f:
        while block := f.read(1024 * 1024):
            whole.update(block)
if (
    not asset["parts"] or sum(r["size"] for r in asset["parts"]) != asset["size"]
    or whole.hexdigest() != asset["sha256"]
):
    raise SystemExit("Transfer reassembly mismatch")

def write(name, value):
    (out / name).write_text(
        json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8", newline="\n",
    )

write("update.unsigned.json", {
    "schema_version": 2, "channel": "stable", "mandatory": False,
    "version": "1.5.0.5", "windows_components": feed,
})
write("build-evidence.json", {
    "source": commit, "base_artifact_id": 17283678682,
    "target_exe_sha256": new[app]["sha256"], "overlay_sha256": asset["sha256"],
    "transferred_bytes": asset["size"], "model_payload_bytes": 0,
    "signed": False, "published": False,
})
print(f"TRENVOQ_PILOT_UNSIGNED_PACKAGE_OK size={asset['size']} model_payload_bytes=0")
