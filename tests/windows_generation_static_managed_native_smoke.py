#!/usr/bin/env python3
"""Build a disposable Godot x64 template and prove registration in the exported PID."""
import argparse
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
    args = parser.parse_args()
    require(1 <= args.jobs <= 16, "choose 1–16 compiler jobs")
    windows = os.name == "nt"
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
    platform = "windows" if windows else "linuxbsd"

    with tempfile.TemporaryDirectory(prefix="tq-static-provider-") as temp:
        sandbox = Path(temp)
        # Copy module sources only. No app, profile, model, stage or cache.
        module_dir = sandbox / "modules"
        shutil.copytree(ROOT / "native/godot_modules/trenvoq_windows_managed_native",
                        module_dir / "trenvoq_windows_managed_native")
        run(sys.executable, "-m", "SCons", f"platform={platform}", "arch=x86_64", "target=template_debug",
            f"custom_modules={module_dir}", f"-j{args.jobs}", cwd=src, timeout=3600)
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
            require(re.search(rf"TRENVOQ_STATIC_NATIVE_PROVIDER_OK pid={child.pid} engine="
                              rf"(?:{GODOT_PIN}|{GODOT_PIN[:9]}) singleton=true typed=true ready=false", body),
                    "no typed native registration in the direct, exact test process")
        print("TRENVOQ_STATIC_NATIVE_EXE_ONLY_OK linked=true embedded_pck=true same_pid=true no_dll=true ready=false")


if __name__ == "__main__":
    main()
