from __future__ import annotations

import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Owner-approved immutable source masters landed in c41a9996692d4588592ecf5735e2c72a10ceb9f2.
# Pin Git blob identity so a byte-level replacement cannot silently pass as the same branding.
EXPECTED_MASTER_BLOBS = {
    "assets/ui/aurorafox_avatar_master.png": "89ff783b171733f88b5153acd24c6a28fb2953dd",
    "assets/ui/aurorafox_background_master.png": "ed17e933244b7ce0f520b28897c0ca1ad50a5347",
}

EXPECTED_PLATFORM_BLOBS = {
    # Approved app icon, separate from the retained chat artwork.
    "assets/ui/trenvoq_app_icon.png": "411faa4973957b5e68bbd3018df64402a5d678cc",
    "assets/ui/trenvoq_windows.ico": "4332d7c0bba244f2f21668bce8ddb17d5cb52a73",
    "assets/ui/trenvoq_android_192.png": "190362887d89405facc52fdbfd89bd0b6d904640",
}


def _git_blob_sha(path: Path) -> str:
    payload = path.read_bytes()
    header = f"blob {len(payload)}\0".encode("ascii")
    return hashlib.sha1(header + payload).hexdigest()


def test_owner_approved_branding_masters_are_byte_exact() -> None:
    for relative, expected in EXPECTED_MASTER_BLOBS.items():
        path = ROOT / relative
        assert path.is_file(), f"missing owner-approved branding master: {relative}"
        assert _git_blob_sha(path) == expected, f"branding master changed byte-for-byte: {relative}"


def test_trenvoq_app_icon_keeps_stable_platform_identity() -> None:
    project = (ROOT / "project.godot").read_text(encoding="utf-8")
    presets = (ROOT / "export_presets.cfg").read_text(encoding="utf-8")
    canonical = 'res://assets/ui/trenvoq_app_icon.png'
    windows_native = 'res://assets/ui/trenvoq_windows.ico'
    assert f'config/icon="{canonical}"' in project
    assert f'config/windows_native_icon="{windows_native}"' in project
    windows = presets.split("[preset.1]", 1)[0]
    assert f'application/icon="{windows_native}"' in windows
    android = presets.split("[preset.1.options]", 1)[1]
    assert 'launcher_icons/main_192x192="res://assets/ui/trenvoq_android_192.png"' in android
    assert 'config/name="AuroraFox"' in project
    assert 'package/unique_name="com.aurorafox.ai"' in android

    data = (ROOT / "assets/ui/trenvoq_windows.ico").read_bytes()
    assert data[:4] == b"\x00\x00\x01\x00"
    count = int.from_bytes(data[4:6], "little")
    assert sorted(data[6 + 16 * i] or 256 for i in range(count)) == [16, 24, 32, 48, 64, 128, 256]
    assert 'config/icon="res://assets/ui/fox_logo.svg"' not in project

    for relative, expected in EXPECTED_PLATFORM_BLOBS.items():
        path = ROOT / relative
        assert path.is_file(), f"missing platform branding asset: {relative}"
        assert _git_blob_sha(path) == expected, f"platform branding asset changed byte-for-byte: {relative}"


def test_windows_setup_uses_the_same_approved_ico_as_the_export() -> None:
    script = ROOT / "build/AuroraFox.iss"
    setup = script.read_text(encoding="utf-8").split("[Setup]", 1)[1].split("[Languages]", 1)[0]
    icon_paths = [line.partition("=")[2].strip() for line in setup.splitlines() if line.startswith("SetupIconFile=")]
    assert icon_paths == [r"..\assets\ui\trenvoq_windows.ico"]
    source_icon = (script.parent / icon_paths[0].replace("\\", "/")).resolve()
    assert source_icon == ROOT / "assets/ui/trenvoq_windows.ico"
    assert _git_blob_sha(source_icon) == EXPECTED_PLATFORM_BLOBS["assets/ui/trenvoq_windows.ico"]


def test_active_runtime_compat_layer_uses_owner_approved_branding() -> None:
    scene = (ROOT / "main.tscn").read_text(encoding="utf-8")
    compat = (ROOT / "scripts/main_compat.gd").read_text(encoding="utf-8")

    # main.tscn is the product entrypoint and intentionally attaches main_compat.gd.
    # The base main.gd may still construct legacy placeholder textures first; the
    # active compatibility layer must replace them before the final UI is shown.
    assert 'res://scripts/main_compat.gd' in scene
    assert 'preload("res://assets/ui/trenvoq_app_icon.png")' in compat
    assert 'preload("res://assets/ui/aurorafox_background_master.png")' in compat
    assert "func _build_ui()" in compat
    assert "super._build_ui()" in compat
    assert "_apply_owner_background()" in compat
    assert "_apply_owner_brand_art()" in compat
    assert "owner.texture = PRODUCT_HEADER_ICON" in compat
    assert "rect.texture = _owner_background_texture()" in compat
    assert "cropped.atlas = OWNER_BACKGROUND_MASTER" in compat

    # Legacy source assets may appear only as selectors used to find and remove
    # base placeholders. They must not be assigned as final owner artwork here.
    assert "image.queue_free()" in compat
    assert 'owner.texture = preload("res://assets/ui/fox_logo.svg")' not in compat
    assert 'rect.texture = preload("res://assets/ui/aurora_background.svg")' not in compat


def test_owner_art_runtime_smoke_locks_final_tree_when_lane_has_landed() -> None:
    smoke_path = ROOT / "tests/ui_owner_assets_smoke.gd"
    if not smoke_path.is_file():
        # UI lane has not landed yet; the active-runtime contract above remains
        # the release blocker and deliberately fails until main_compat is wired.
        return
    smoke = smoke_path.read_text(encoding="utf-8")
    assert 'res://assets/ui/trenvoq_app_icon.png' in smoke
    assert 'res://assets/ui/aurorafox_background_master.png' in smoke
    assert 'Legacy placeholder fox is visible together with owner artwork' in smoke
    assert 'Owner background must render with neutral modulate' in smoke


def test_integration_gate_executes_branding_identity_contract() -> None:
    workflow = (ROOT / ".github/workflows/integration-gate.yml").read_text(encoding="utf-8")
    assert "Owner-approved branding identity contract" in workflow
    assert "tests/test_release_branding_contract.py" in workflow


def test_windows_boot_transitions_to_chat_without_portrait_or_forced_delay() -> None:
    project = (ROOT / "project.godot").read_text(encoding="utf-8").splitlines()
    assert "boot_splash/show_image.windows=false" in project
    assert "boot_splash/show_image=true" in project
    assert "boot_splash/minimum_display_time=0" in project
    assert 'run/main_scene="res://main.tscn"' in project
