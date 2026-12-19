#!/usr/bin/env python3
"""Build a disposable Godot x64 template and prove registration in the exported PID."""
import argparse
import base64
import hashlib
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

GODOT_PIN = "a13da4feb8d8aefc283c3763d33a2f170a18d541"
SCONS_PIN = "4.9.1"
ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / "native/godot_modules/trenvoq_windows_managed_native"
KEY = ROOT / "update/release_public.pub"
INVENTORY = ROOT / "update/native/windows_generation_signed_inventory.cs"


def check_release_anchor():
    # Compare canonical DER, independent of git checkout line-ending transforms.
    pem = KEY.read_text(encoding="ascii")
    header = (MODULE / "release_trust.h").read_text(encoding="ascii")
    inventory = INVENTORY.read_text(encoding="utf-8")
    capture = r"-----BEGIN PUBLIC KEY-----\s+([A-Za-z0-9+/=\s]+?)-----END PUBLIC KEY-----"
    keys = [re.search(capture, text) for text in (pem, header)]
    anchor = re.search(r'ReleaseDerBase64\s*=\s*"([A-Za-z0-9+/=]+)"', inventory)
    require(all(keys) and anchor, "public key material missing")
    ders = [base64.b64decode("".join(key[1].split()), validate=True) for key in (*keys, anchor)]
    require(ders[0] == ders[1] == ders[2], "release trust does not match product native admission")
    return hashlib.sha256(ders[0]).hexdigest()



def run(*cmd, **kwargs):
    return subprocess.run([str(x) for x in cmd], check=True, **kwargs)


def output(*cmd):
    return run(*cmd, text=True, stdout=subprocess.PIPE).stdout.strip()


def require(value, message):
    if not value:
        raise RuntimeError(message)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot-source", type=Path, required=True, help="disposable exact Godot git checkout")
    parser.add_argument("--godot-editor", type=Path, required=True, help="pinned official editor, use console wrapper on Windows")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--product-bridge-proof", action="store_true", help="reuse exact Windows template in disposable real 05 export")
    parser.add_argument("--native-helper", type=Path, help="exact diagnostic helper already built and qualified in this disposable runner")
    parser.add_argument("--native-helper-sha256", help="separately pinned lowercase SHA-256 of that diagnostic PE")
    args = parser.parse_args()
    require(1 <= args.jobs <= 16, "choose 1–16 compiler jobs")
    windows = os.name == "nt"
    require(not args.product_bridge_proof or (windows and os.environ.get("GITHUB_ACTIONS") == "true"),
            "actual bridge proof requires disposable Windows Actions")
    require(windows or sys.platform.startswith("linux"), "Windows or Linux only")
    src = args.godot_source.resolve(strict=True)
    editor = args.godot_editor.resolve(strict=True)
    require(output("git", "-C", src, "rev-parse", "HEAD") == GODOT_PIN, "Godot source pin mismatch")
    require(output("git", "-C", src, "status", "--porcelain", "--untracked-files=all") == "", "Godot requires a clean disposable checkout")
    require(output("git", "-C", src, "submodule", "status") == "", "Unexpected Godot submodule dependencies")
    require(re.fullmatch(r"4\.7\.1\.stable\.official\.(?:" + GODOT_PIN + "|" + GODOT_PIN[:9] + ")", output(editor, "--version")),
            "Expected pinned official editor of the same Godot version")
    require(output(sys.executable, "-c", "import SCons; print(SCons.__version__)") == SCONS_PIN,
            f"Install SCons=={SCONS_PIN} in the selected Python")
    require(bool(args.native_helper) == bool(args.native_helper_sha256), "supply helper and SHA-256 together")
    require(not args.native_helper or (args.product_bridge_proof and re.fullmatch(r"[0-9a-f]{64}", args.native_helper_sha256)),
            "expected exact helper digest in Windows product bridge mode")
    platform = "windows" if windows else "linuxbsd"
    print(f"TRENVOQ_STATIC_RELEASE_ANCHOR_SHA256 {check_release_anchor()}", flush=True)

    with tempfile.TemporaryDirectory(prefix="tq-static-provider-") as temp:
        sandbox = Path(temp)
        # Copy module sources only. No app, profile, model, stage or cache.
        module_dir = sandbox / "modules"
        shutil.copytree(MODULE,
                        module_dir / "trenvoq_windows_managed_native")
        # The isolated Windows probe uses the Compatibility renderer, not the external D3D12 SDK.
        graphics = ["d3d12=no"] if windows else []
        run(sys.executable, "-m", "SCons", f"platform={platform}", "arch=x86_64", "target=template_debug",
            *graphics, f"custom_modules={module_dir}", f"-j{args.jobs}", cwd=src, timeout=3600)
        base = f"godot.{platform}.template_debug.x86_64"
        template = src / "bin" / (base + (".exe" if windows else ""))
        require(template.is_file(), f"direct template not found: {template}")
        require(GODOT_PIN[:9] in output(template, "--version") if not windows else template.stat().st_size > 0,
                "unexpected template executable")
        project, install, profile = (sandbox / name for name in ("project", "installed", "profile"))
        for directory in (project, install, profile):
            directory.mkdir()
        (project / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="TQ Static Registration Probe"\n'
            'run/main_scene="res://main.tscn"\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n',
            encoding="utf-8")
        (project / "main.tscn").write_text(
            '[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://probe.gd" id="1"]\n'
            '[node name="Probe" type="Node"]\nscript = ExtResource("1")\n', encoding="utf-8")
        shutil.copyfile(ROOT / "tests/fixtures/managed_static_registration_probe.gd", project / "probe.gd")
        shutil.copyfile(ROOT / "tests/fixtures/managed_static_release_crypto_control.gd", project / "crypto_control.gd")
        (project / "export_presets.cfg").write_text(f"""
[preset.0]
name="Fixture"
platform="{'Windows Desktop' if windows else 'Linux'}"
runnable=true
export_filter="all_resources"
include_filter=""
exclude_filter=""
[preset.0.options]
custom_template/debug="{template.as_posix()}"
custom_template/release=""
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
application/modify_resources=false
""".strip() + "\n", encoding="utf-8")
        env = os.environ.copy()
        for key in ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_DATA_HOME", "XDG_CONFIG_HOME",
                    "XDG_CACHE_HOME", "XDG_STATE_HOME"):
            isolated = profile / key
            isolated.mkdir()
            env[key] = str(isolated)
        exe = install / ("AuroraFox.exe" if windows else "AuroraFox.x86_64")
        run(editor, "--headless", "--path", project, "--editor", "--import", "--quit", env=env, timeout=90)
        run(editor, "--headless", "--path", project, "--export-debug", "Fixture", exe, env=env, timeout=90)
        require(exe.is_file(), "fixture export missing")
        require(set(p.name for p in install.iterdir()) == {exe.name}, "expected an isolated single EXE (no DLL, PCK or wrapper)")
        if not windows:
            exe.chmod(exe.stat().st_mode | stat.S_IXUSR)
        log = sandbox / "fixture.log"
        with subprocess.Popen([str(exe), "--headless", "--log-file", str(log)], env=env, cwd=install,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as child:
            try:
                code = child.wait(timeout=45)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
                raise
            body = log.read_text(encoding="utf-8", errors="replace") if log.is_file() else "(no fixture log)"
            print(body, end="\n")
            require(code == 0, f"fixture failed: {code}")
            require("TRENVOQ_RELEASE_CRYPTO_CONTROL_OK signed_exact_bytes=true tampered_denied=true" in body and
                    "TRENVOQ_STATIC_RELEASE_TRUST_OK foreign_denied=true malformed_denied=true ready=false" in body,
                    "release verification controls did not pass")
            require(re.search(rf"TRENVOQ_STATIC_NATIVE_PROVIDER_OK pid={child.pid} engine="
                              rf"(?:{GODOT_PIN}|{GODOT_PIN[:9]}) singleton=true typed=true ready=false", body),
                    "no typed native registration in the direct, exact test process")
        print("TRENVOQ_STATIC_NATIVE_EXE_ONLY_OK linked=true embedded_pck=true same_pid=true no_dll=true ready=false")
        if args.product_bridge_proof:
            with template.open("rb") as stream:
                template_digest = hashlib.file_digest(stream, "sha256").hexdigest()
            helper_args = []
            if args.native_helper:
                helper_args = ["-NativeHelperExe", args.native_helper.resolve(strict=True),
                               "-NativeHelperSha256", args.native_helper_sha256]
            run("pwsh", "-NoLogo", "-NoProfile", "-File", ROOT / "tests/windows_generation_embedded_dispatcher_spike.ps1",
                "-GodotConsole", editor, "-StaticTemplate", template, "-StaticTemplateSha256", template_digest,
                *helper_args, cwd=ROOT, timeout=2400 if os.environ.get("TRENVOQ_SETUP_EXACT") else 600)



if __name__ == "__main__":
    main()
