"""CLI gate against local byte fixtures; no weights, keys, or network."""
import copy
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

BUILD = Path(__file__).resolve().parents[1] / "build"
sys.path.insert(0, str(BUILD))
import windows_component_artifact as package
from windows_managed_release_plan import plan_references

APP = "AuroraFox.exe"
SIDE = ("api/install_api.ps1", "computer/install_computer.ps1")
SOURCE = "9" * 40

def digest(data):
    return hashlib.sha256(data).hexdigest()

def write(path, obj):
    path.write_text(json.dumps(obj), encoding="utf-8")

def make_zip(path, app):
    with zipfile.ZipFile(path, "x") as z:
        z.writestr(APP, app)
        z.writestr("core_runtime/engine/llama-server.exe", b"fixture engine")
        z.writestr("core_runtime/engine/aurorafox-core.gguf", b"fixture string - not weights")

def invoke(manifest, out, base_hash, target_app, extra=(), error=None):
    cmd = [sys.executable, str(BUILD / "windows_release_publication_preflight.py"), "--manifest", str(manifest),
           "--legacy-chunks", str(out), "--source", SOURCE, "--base04-inventory-sha256", base_hash,
           "--target-exe-sha256", digest(target_app), *map(str, extra)]
    proc = subprocess.run(cmd, text=True, capture_output=True, timeout=30)
    if error is not None:
        assert proc.returncode == 2 and error in proc.stderr, (proc.returncode, proc.stderr)
        return
    assert proc.returncode == 0, proc.stderr
    result = json.loads(proc.stdout)
    assert result["manifest_sha256"] == digest(manifest.read_bytes())
    assert result["legacy_only_exe"] and result["model_payload_bytes"] == 0
    assert result["older_platforms"] == "no_new_generic_package"
    assert result["signature_checked"] is False and result["published"] is False
    return result

def make_manifest(root, base, target, version, app):
    out = root / version
    make_zip(target, app)
    package.build_component_artifact(base, target, out, base_version="1.5.0.4", target_version=version,
                                     base_commit="b" * 40, target_commit=SOURCE, component_feed=True)
    fed = json.loads((out / "component-feed.unsigned.json").read_bytes())
    envelope = {"schema_version": 2, "version": version, "channel": "stable", "mandatory": False,
                "windows_components": fed}
    # Match the actual Actions artifact: only chunks, no retained overlay.
    (out / package.FEED_OVERLAY_NAME).unlink()
    return out, envelope, fed["descriptor"]["base_inventory_sha256"]

def main():
    with tempfile.TemporaryDirectory() as d:
        root = Path(d)
        base = root / "base.zip"
        make_zip(base, b"Golden 04 dummy EXE")
        manifest = root / "update.unsigned.json"
        bootstrap_app = b"05 dummy EXE"
        out, bootstrap, base_digest = make_manifest(root, base, root / "05.zip", "1.5.0.5", bootstrap_app)
        write(manifest, bootstrap)
        assert not invoke(manifest, out, base_digest, bootstrap_app)["managed_v2_present"]
        fixture_dir = os.environ.get("TRENVOQ_PREFLIGHT_GODOT_FIXTURE_DIR")
        if fixture_dir:
            Path(fixture_dir).mkdir(parents=True, exist_ok=True)
            write(Path(fixture_dir) / "bootstrap.json", bootstrap)
        invoke(manifest, out, "0" * 64, bootstrap_app, error="inventory digest mismatch")
        invoke(manifest, out, base_digest, b"other app", error="exact reviewed changed EXE")
        for extra_field, value, failure in (
            ("assets", {"windows": {"url": "https://example.invalid/full.zip"}}, "never offer generic assets"),
            ("assets", {"android": {"url": "https://example.invalid/update.apk"}}, "never offer generic assets"),
            ("windows_managed", {}, "bootstrap must not offer"),
        ):
            mutated = copy.deepcopy(bootstrap)
            mutated[extra_field] = value
            write(manifest, mutated)
            invoke(manifest, out, base_digest, bootstrap_app, error=failure)
        mutated = copy.deepcopy(bootstrap)
        mutated["windows_components"]["descriptor"]["target_version"] = "1.5.0.6"
        write(manifest, mutated)
        invoke(manifest, out, base_digest, bootstrap_app, error="descriptor/version/source mismatch")
        write(manifest, bootstrap)
        manifest.write_text(manifest.read_text().replace('"schema_version": 2', '"schema_version": 2, "schema_version": 2'), encoding="utf-8")
        invoke(manifest, out, base_digest, bootstrap_app, error="duplicate JSON key")
        write(manifest, bootstrap)
        part = out / bootstrap["windows_components"]["asset"]["parts"][0]["name"]
        data = part.read_bytes()
        part.write_bytes(bytes([data[0] ^ 1]) + data[1:])
        invoke(manifest, out, base_digest, bootstrap_app, error="legacy part content mismatch")
        part.write_bytes(data)
        # Rebind individually valid hashes to an overlay that carries a forbidden member.
        forbidden = root / "forbidden.zip"
        with zipfile.ZipFile(forbidden, "x") as z:
            z.writestr(APP, bootstrap_app)
            z.writestr("core_runtime/engine/aurorafox-core.gguf", b"forbidden fixture")
        new_bytes = forbidden.read_bytes()
        mutant = copy.deepcopy(bootstrap)
        asset = mutant["windows_components"]["asset"]
        asset["size"], asset["sha256"] = len(new_bytes), digest(new_bytes)
        asset["parts"][0]["size"], asset["parts"][0]["sha256"] = len(new_bytes), digest(new_bytes)
        mutant["windows_components"]["descriptor"]["overlay"] = {"size": len(new_bytes), "sha256": digest(new_bytes)}
        part.write_bytes(new_bytes)
        write(manifest, mutant)
        invoke(manifest, out, base_digest, bootstrap_app, error="exactly the target EXE")

        target_app = b"06 dummy EXE"
        out, dual, base_digest = make_manifest(root, base, root / "06.zip", "1.5.0.6", target_app)
        stage = root / "managed-stage"
        authored = {APP: target_app, SIDE[0]: b"unchanged API script", SIDE[1]: b"unchanged PC script"}
        for path, data in authored.items():
            dest = stage / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
        sidecars = {p: {"sha256": digest(authored[p]), "size": len(authored[p])} for p in SIDE}
        reviewed = {}
        wanted = digest(authored[SIDE[0]])
        baseline = plan_references("1.5.0.6", SOURCE, stage, {})
        reviewed[wanted] = {"immutable": True, "release_ref": "v1.5.0.5", "size": len(authored[SIDE[0]]),
                            "parts": [dict(p, url=p["url"].replace("/v1.5.0.6/", "/v1.5.0.5/")) for p in baseline["upload"][wanted]["parts"]]}
        dual["windows_managed"] = plan_references("1.5.0.6", SOURCE, stage, reviewed)["manifest"]["windows_managed"]
        catalog, sidecar_proof = root / "catalog.json", root / "sidecars.json"
        write(catalog, reviewed)
        write(sidecar_proof, sidecars)
        write(manifest, dual)
        flags = ("--managed-stage", stage, "--reviewed-catalog", catalog, "--reviewed-04-sidecars", sidecar_proof)
        result = invoke(manifest, out, base_digest, target_app, flags)
        assert result["managed_v2_present"] and result["retained_blobs"] == 1 and result["new_blobs"] == 2
        if fixture_dir:
            write(Path(fixture_dir) / "dual.json", dual)
        invoke(manifest, out, base_digest, target_app, error="independent reviewed")
        invalid = copy.deepcopy(reviewed)
        invalid[wanted]["immutable"] = False
        write(catalog, invalid)
        invoke(manifest, out, base_digest, target_app, flags, "not verified/immutable")
        write(catalog, reviewed)
        bad_urls = copy.deepcopy(dual)
        bad_urls["windows_managed"]["blobs"][wanted]["parts"][0]["url"] = "https://example.invalid/part"
        write(manifest, bad_urls)
        invoke(manifest, out, base_digest, target_app, flags, "metadata differs")
        write(manifest, dual)
        bad_sidecars = copy.deepcopy(sidecars)
        bad_sidecars[SIDE[1]]["sha256"] = "0" * 64
        write(sidecar_proof, bad_sidecars)
        invoke(manifest, out, base_digest, target_app, flags, "incompatible managed sidecars")
        write(sidecar_proof, sidecars)
        (stage / APP).write_bytes(b"not the legacy EXE")
        mismatch = copy.deepcopy(dual)
        mismatch["windows_managed"] = plan_references("1.5.0.6", SOURCE, stage, reviewed)["manifest"]["windows_managed"]
        write(manifest, mismatch)
        invoke(manifest, out, base_digest, target_app, flags, "do not install the same EXE")
    print("WINDOWS_RELEASE_PUBLICATION_PREFLIGHT_OK bootstrap=true legacy04=true old_windows_android_no_new_offer=true dual_v2=true reviewed_historical=true model_rejected=true native_or_live=false")

if __name__ == "__main__":
    main()
