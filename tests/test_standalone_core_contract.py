from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODEL_BYTES = "1282439264"
MODEL_SHA = "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def test_canonical_version_matches_all_release_metadata() -> None:
    state = json.loads(read("project/version.json"))
    numeric = state["numeric"]
    parts = numeric.split(".")
    assert len(parts) == 4 and all(part.isdigit() for part in parts)
    assert state["version"] == f"V{numeric}"
    assert [state[key] for key in ("major", "minor", "patch", "build")] == [int(part) for part in parts]
    assert state["android_version_code"] > 100007  # Published V1.4.1.1 used 100007.
    assert f'config/version="{numeric}"' in read("project.godot")
    assert json.loads(read("update/manifest.template.json"))["version"] == numeric
    assert f"## V{numeric}" in read("CHANGELOG.md")


def test_bundled_core_has_pinned_integrity_contract() -> None:
    source = read("scripts/bundled_core_model.gd")
    assert 'const BUNDLED_RESOURCE := "res://models/aurorafox-core.gguf"' in source
    assert 'const BUNDLED_WINDOWS_RELATIVE := "core_runtime/engine/aurorafox-core.gguf"' in source
    assert f"const EXPECTED_BYTES := {MODEL_BYTES}" in source
    assert f'const EXPECTED_SHA256 := "{MODEL_SHA}"' in source
    assert "ensure_android_private_copy" in source
    assert "FileAccess.get_sha256(temp).to_lower()" in source
    assert "copied_hash != EXPECTED_SHA256" in source


def test_normal_ai_client_is_self_primary_and_does_not_require_external_ai() -> None:
    client = read("scripts/ai_client.gd")
    runtime = read("scripts/aurora_core_runtime.gd")

    assert "AuroraBundledCoreModel.runtime_candidate()" in client
    assert 'info["self_primary"] = true' in client
    assert 'info["external_ai_required"] = false' in client
    assert 'info["normal_chat_external_fallback"] = false' in client
    assert 'info["operational_without_ollama"] = true' in client

    assert 'const LEGACY_OLLAMA_DEFAULT_MODEL := "qwen3:8b"' in client
    assert 'const LEGACY_OLLAMA_DEFAULT_URL := "http://127.0.0.1:11434"' in client
    assert "const DEFAULT_MODEL" not in client
    assert 'var model_source := "aurora_core"' not in client
    assert "configure_ollama_compatibility" in client

    # The normal intelligence path must use the public local-only Core API.
    # Compatibility is separate and therefore cannot silently become AgentCore's base.
    chat_block = client.split("func chat(messages:", 1)[1].split("func chat_cancellable", 1)[0]
    scoped_block = client.split("func chat_cancellable(", 1)[1].split("func chat_with_compatibility", 1)[0]
    compatibility_block = client.split("func chat_with_compatibility", 1)[1].split("func import_knowledge_text", 1)[0]
    assert "core_runtime.chat_local_only" in chat_block
    assert "core_runtime.chat(" not in chat_block
    assert "return await core_runtime.chat_local_only(_with_knowledge(messages), temperature, stop_check)" in scoped_block
    assert "core_runtime.chat(" not in scoped_block
    assert "core_runtime.chat(" in compatibility_block

    assert "func chat_local_only" in runtime
    assert "var allow_ollama_fallback := false" in runtime
    local_api = runtime.split("func chat_local_only", 1)[1].split("func chat(messages:", 1)[0]
    assert "_chat_ollama" not in local_api
    assert 'OS.get_name() != "Android"' in runtime


def test_agent_core_uses_only_normal_self_primary_ai_path() -> None:
    agent = read("scripts/agent_core.gd")
    dispatch = agent.split("func _chat_for_task(", 1)[1].split("\nfunc ", 1)[0]
    assert "if stop_check.is_valid():\n\t\treturn await ai.chat_cancellable(messages, temperature, stop_check)" in dispatch
    assert "\n\treturn await ai.chat(messages, temperature)" in dispatch
    assert "chat_with_compatibility" not in agent


def test_core_improvement_uses_normal_self_primary_ai_path() -> None:
    pipeline = read("scripts/core_improvement_pipeline.gd")
    proposal = pipeline.split("func _propose", 1)[1].split("func _validate_candidate", 1)[0]
    review = pipeline.split("func _comparative_review", 1)[1].split("func _select_tournament_winner", 1)[0]
    assert 'await _candidate_chat([{"role":"user", "content":prompt}], temperature)' in proposal
    assert 'await _candidate_chat([{"role":"user", "content":prompt}], 0.0)' in review
    guarded_chat = pipeline.split("func _candidate_chat", 1)[1].split("func _candidate_tool", 1)[0]
    before = guarded_chat.index('_candidate_allowed("before_model")')
    local = guarded_chat.index("await ai.chat(messages, temperature)")
    after = guarded_chat.index('_candidate_allowed("after_model")')
    assert before < local < after
    assert "chat_with_compatibility" not in pipeline
    assert "MIN_TOURNAMENT_CANDIDATES := 3" in pipeline
    assert "MAX_TOURNAMENT_CANDIDATES := 10" in pipeline
    assert "DEFAULT_TOURNAMENT_CANDIDATES := 5" in pipeline
    assert "auto_apply_dev_checkout := false" in pipeline


def test_core_improvement_deterministic_gates_are_authoritative() -> None:
    pipeline = read("scripts/core_improvement_pipeline.gd")
    benchmark = read("scripts/core_candidate_benchmark.gd")

    # Validate the actual execution order, not the textual order of helper
    # definitions. Every mutation must pass source validation and deterministic
    # workspace gates before scoring; only the winner gets a second clean pass.
    run_candidate = pipeline.split("func run_candidate", 1)[1].split("func _propose", 1)[0]
    assert run_candidate.index("_validate_candidate") < run_candidate.index("_verify_in_workspace") < run_candidate.index("await _comparative_review")
    assert "while participants.size() < desired_count" in run_candidate
    assert "participants.size() < MIN_TOURNAMENT_CANDIDATES" in run_candidate
    assert "_select_tournament_winner(reviewed_candidates)" in run_candidate
    assert run_candidate.count("await _verify_in_workspace") >= 2
    assert '"stage": "tournament_no_winner"' in run_candidate
    assert '"stage": "independent_verification"' in run_candidate
    assert '"promotion": "none"' in run_candidate

    validation = pipeline.split("func _validate_candidate", 1)[1].split("func _verify_in_workspace", 1)[0]
    assert "benchmark.source_contract(original, content, target)" in validation

    verification = pipeline.split("func _verify_in_workspace", 1)[1].split("func _run_benchmark_commands", 1)[0]
    assert "benchmark.commands_for_target(target)" in verification
    assert "benchmark.summarize_runs(baseline_runs)" in verification
    assert "benchmark.summarize_runs(candidate_runs)" in verification
    assert "benchmark.compare_runtime(baseline_summary, candidate_summary)" in verification
    baseline_pos = verification.index("benchmark.summarize_runs(baseline_runs)")
    candidate_pos = verification.index("benchmark.summarize_runs(candidate_runs)")
    comparison_pos = verification.index("benchmark.compare_runtime(baseline_summary, candidate_summary)")
    assert baseline_pos < candidate_pos < comparison_pos

    assert 'return {"ok": false, "stage": "baseline_benchmark"' in verification
    assert 'return {"ok": false, "stage": "candidate_benchmark"' in verification
    assert '"benchmark_verified": true' in pipeline
    assert '"tournament_verified": true' in pipeline
    assert '"independent_verification_passed": true' in pipeline
    assert '"promotion": "signed_update_candidate"' in pipeline

    selection = pipeline.split("func _select_tournament_winner", 1)[1].split("func _store_candidate", 1)[0]
    assert '"kind": "incumbent"' in selection
    assert 'bool(row.get("hard_gates_passed", false))' in selection
    assert "score < incumbent_score + MIN_REVIEW_IMPROVEMENT" in selection
    assert "all mutations were worse, tied, inconclusive or failed hard gates" in selection

    assert '"scripts/memory_store.gd"' in benchmark
    assert '"scripts/agent_core.gd"' in benchmark
    assert '"scripts/cognition_layer.gd"' in benchmark
    assert '"agent/goals.gd"' in benchmark
    assert "candidate_passed >= baseline_passed" in benchmark
    assert "missing_public.is_empty()" in benchmark
    assert "missing_signals.is_empty()" in benchmark
    assert "risky_increases.is_empty()" in benchmark


def test_web_research_is_local_untrusted_knowledge_not_remote_authority() -> None:
    curator = read("agent/learning_curator.gd")
    assert "func _promotion_source" in curator
    assert 'return "autonomous_research:%s:%s"' in curator
    assert "ai.import_knowledge_text(text, scoped_source" in curator
    assert 'ledger["promoted_source"] = scoped_source' in curator
    assert "ai.remove_knowledge_source(source)" in curator
    assert '"scope": "core_knowledge"' in curator
    assert '"untrusted_external": true' in curator
    assert '"source_url": str(item.get("url", ""))' in curator
    assert "[UNTRUSTED_EXTERNAL_RESEARCH_DATA]" in curator
    assert "sha256_text()" in curator


def test_hard_self_reliance_requirement_is_documented_for_all_agents() -> None:
    agents = read("AGENTS.md")
    master = read("docs/PROJECT_MASTER_LOG.md")
    readme = read("README.md")
    assert "self-primary and self-reliant" in agents
    assert "HARD PRODUCT INVARIANT" in agents
    assert "depend and rely on its own Core" in agents
    assert "External systems may be used only as **optional tools or information sources**" in agents
    assert "зависит и полагается только на себя" in master
    assert "ЖЁСТКИЙ АРХИТЕКТУРНЫЙ ИНВАРИАНТ" in master
    assert "Жёсткий принцип самостоятельности" in readme


def test_normal_scene_has_no_model_setup_wizard() -> None:
    scene = read("main.tscn")
    assert "models/model_setup_wizard.gd" not in scene
    assert "ModelSetup" not in scene


def test_windows_build_requires_engine_and_bundled_weights() -> None:
    build = read("build/build_windows.ps1")
    assert "prepare_bundled_windows_core.ps1" in build
    assert "llama-server.exe" in build
    assert "aurorafox-core.gguf" in build
    assert MODEL_BYTES in build
    assert MODEL_SHA in build
    assert "bundled AuroraFox Core remains mandatory" in build


def test_android_build_and_export_require_bundled_weights() -> None:
    build = read("build/build_android.ps1")
    presets = read("export_presets.cfg")
    state = json.loads(read("project/version.json"))
    assert "prepare_bundled_core_model.ps1" in build
    assert "models/aurorafox-core.gguf" in build
    assert MODEL_BYTES in build
    assert MODEL_SHA in build
    assert 'include_filter="update/release_public.pub,models/aurorafox-core.gguf"' in presets
    assert 'package/unique_name="com.aurorafox.ai"' in presets
    assert f'version/name="{state["numeric"]}"' in presets
    assert f'version/code={state["android_version_code"]}' in presets


def test_windows_and_android_package_strategies_are_intentional() -> None:
    presets = read("export_presets.cfg")
    assert 'exclude_filter="models/aurorafox-core.gguf"' in presets
    assert presets.count("models/aurorafox-core.gguf") >= 2
