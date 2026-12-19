from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"


def test_linux_desktop_core_uses_only_packaged_executable_candidates():
    source = (SCRIPTS / "desktop_local_runtime.gd").read_text(encoding="utf-8")
    engine = source.split("func engine_path()", 1)[1].split("func installer_path()", 1)[0]
    assert 'var executable := "llama-server.exe" if platform == "Windows" else "llama-server"' in engine
    assert '_valid_engine_file(direct)' in engine
    assert '_find_server_recursive(root.path_join("engine"), executable, 2)' in engine
    roots = source.split("func _candidate_roots()", 1)[1].split("func _valid_engine_file()", 1)[0]
    assert 'OS.get_executable_path().get_base_dir().path_join("core_runtime")' in roots
    assert 'ProjectSettings.globalize_path("res://core_runtime")' in roots
    assert 'get_unix_permissions(path) & 0x49' in source
    assert "OS.get_environment" not in engine


def test_linux_is_a_native_desktop_path_not_an_external_compatibility_provider():
    core = (SCRIPTS / "aurora_core_runtime.gd").read_text(encoding="utf-8")
    dispatch = core.split("func _chat_local_model(", 1)[1].split("func _available_model_paths(", 1)[0]
    assert 'if OS.get_name() == "Linux":\n\t\treturn await desktop_runtime.chat(' in dispatch
    assert 'if OS.get_name() == "Windows":' in dispatch
    assert 'if OS.get_name() == "Android":' in dispatch
    assert "ollama" not in dispatch
    ai = (SCRIPTS / "ai_client.gd").read_text(encoding="utf-8")
    assert 'if OS.get_name() == "Linux":\n\t\treturn core_runtime.desktop_runtime.is_available()' in ai
