"""Run a service-free test scene using exact production UI helpers and assets."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/fixtures/windows_generation_diagnostic_ui.gd.txt"
PROJECT = """config_version=5
[application]
config/name="TRENVOQ UI subset fixture"
run/main_scene="res://diagnostic.tscn"
[display]
window/size/viewport_width=1100
window/size/viewport_height=640
[rendering]
renderer/rendering_method="gl_compatibility"
"""
SCENE = """[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://diagnostic.gd" id="1"]

[node name="DiagnosticUI" type="Control"]
script = ExtResource("1")
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--headless", action="store_true", help="Geometry and control transitions only")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="tq-ui-subset-") as work:
        scratch = Path(work)
        project = scratch / "project"
        project.mkdir()
        (project / "project.godot").write_text(PROJECT, encoding="utf-8")
        (project / "diagnostic.tscn").write_text(SCENE, encoding="utf-8")
        shutil.copyfile(FIXTURE, project / "diagnostic.gd")
        pending = ["scripts/trenvoq_desktop_layout.gd"]
        copied = set()
        while pending:
            relative = pending.pop()
            if relative in copied:
                continue
            if relative != "scripts/trenvoq_desktop_layout.gd" and not relative.startswith(
                ("assets/ui/", "ui/themes/")
            ):
                raise ValueError(f"Unexpected nonvisual resource: {relative}")
            source = (ROOT / relative).resolve()
            if not source.is_relative_to(ROOT) or not source.is_file():
                raise ValueError(f"Missing visual source: {relative}")
            dest = project / relative
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, dest)
            copied.add(relative)
            if dest.suffix in (".gd", ".tres"):
                pending.extend(re.findall(r'res://([-\w/]+\.[a-zA-Z0-9_]+)', dest.read_text(encoding="utf-8")))
        profile = scratch / "profile"
        profile.mkdir()
        env = dict(os.environ)
        for key in ("HOME", "APPDATA", "LOCALAPPDATA", "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
            env[key] = str(profile)
        engine = [args.godot, "--path", str(project), "--audio-driver", "Dummy"]
        subprocess.run(engine + ["--headless", "--editor", "--import"], env=env, check=True, timeout=60)
        mode = ["--headless"] if args.headless else []
        run = subprocess.run(engine + mode, env=env, check=False, timeout=25,
                             capture_output=True, text=True, encoding="utf-8", errors="replace")
        print(run.stdout, end="")
        print(run.stderr, end="")
        expected_renderer = str(not args.headless).lower()
        if (run.returncode or "TRENVOQ_DIAGNOSTIC_UI_SUBSET_OK " not in run.stdout or
                f"renderer_observed={expected_renderer} " not in run.stdout or
                "ERROR:" in run.stderr):
            raise SystemExit("Unexpected smoke result")


if __name__ == "__main__":
    main()
