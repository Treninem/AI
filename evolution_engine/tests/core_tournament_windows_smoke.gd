extends SceneTree

class ContractTestAdapter:
	extends AuroraEvolutionCoreTournamentAdapter

	func _platform_supported() -> bool:
		return true

	func _platform_name() -> String:
		return "contract-test"

class FakeCorePipeline:
	extends RefCounted

	var ai := RefCounted.new()
	var tools := RefCounted.new()
	var _running := false
	var propose_calls := 0
	var verify_calls := 0
	var review_calls := 0
	var store_calls := 0
	var busy := false
	var baseline := "class_name DemoCore\nextends RefCounted\nfunc value():\n\treturn 1\n"

	func _bind_existing() -> void:
		pass

	func _signed_update_busy() -> bool:
		return busy

	func _select_target(_goal: String, requested: String) -> String:
		return requested if not requested.is_empty() else "scripts/agent_core.gd"

	func _read_res_source(_target: String) -> Dictionary:
		return {"ok": true, "content": baseline}

	func _propose(goal: String, target: String, _original: String) -> Dictionary:
		propose_calls += 1
		return {
			"ok": true,
			"proposal": {
				"path": target,
				"content": baseline + "\n# mutation_%d\n" % propose_calls,
				"reason": goal,
				"verification": "fake deterministic verification"
			}
		}

	func _validate_candidate(_target: String, original: String, proposal: Dictionary) -> Dictionary:
		var content := str(proposal.get("content", ""))
		return {
			"ok": not content.is_empty() and content != original,
			"source_contract": {"ok": true, "fake": true}
		}

	func _verify_in_workspace(_goal: String, _target: String, content: String) -> Dictionary:
		verify_calls += 1
		return {
			"ok": not content.is_empty(),
			"verification_mode": "fake_windows_workspace",
			"sandbox_path": "project/scripts/agent_core.gd",
			"benchmark": {"ok": true, "passed": 2, "failed": 0}
		}

	func _comparative_review(_goal: String, _target: String, _original: String, candidate: String, _verification: Dictionary, _proposal: Dictionary) -> Dictionary:
		review_calls += 1
		var bonus := float(candidate.length() % 10)
		return {
			"ok": true,
			"baseline_score": 70.0,
			"candidate_score": 80.0 + bonus,
			"delta": 10.0 + bonus,
			"minimum_delta": 1.0,
			"reasons": ["fake deterministic improvement"],
			"risks": []
		}

	func _store_candidate(_goal: String, target: String, _original: String, proposal: Dictionary, _verification: Dictionary) -> Dictionary:
		store_calls += 1
		return {
			"ok": true,
			"candidate_id": "fake_%d" % store_calls,
			"candidate_path": "user://core_candidates/fake/%s" % target,
			"manifest_path": "user://core_candidates/fake/candidate.json",
			"content": proposal.get("content", "")
		}

	func status() -> Dictionary:
		return {"running": _running}

class Owner extends Node:
	func get_settings() -> Dictionary: return {"master_enabled": true}

class RealContractPipeline extends CoreImprovementPipeline:
	var fixture := FakeCorePipeline.new()
	var stall := false
	var calls := 0
	signal release_proposal
	func _ready() -> void: pass
	func _bind_existing() -> void: pass
	func _signed_update_busy() -> bool: return false
	func _select_target(goal: String, requested: String) -> String: return fixture._select_target(goal, requested)
	func _read_res_source(target: String) -> Dictionary: return fixture._read_res_source(target)
	func _propose(goal: String, target: String, original: String, mutation_index: int, mutation_count: int) -> Dictionary:
		assert(mutation_index >= 0 and mutation_count == 5)
		calls += 1
		if stall: await release_proposal
		return fixture._propose(goal, target, original)
	func _validate_candidate(target: String, original: String, proposal: Dictionary) -> Dictionary: return fixture._validate_candidate(target, original, proposal)
	func _verify_in_workspace(goal: String, target: String, content: String) -> Dictionary: return fixture._verify_in_workspace(goal, target, content)
	func _comparative_review(goal: String, target: String, original: String, candidate: String, verification: Dictionary, proposal: Dictionary) -> Dictionary: return fixture._comparative_review(goal, target, original, candidate, verification, proposal)
	func _store_candidate(goal: String, target: String, original: String, proposal: Dictionary, verification: Dictionary) -> Dictionary: return fixture._store_candidate(goal, target, original, proposal, verification)

class AsyncProbe extends RefCounted:
	var done := false
	var result := {}
	func run(adapter: AuroraEvolutionCoreTournamentAdapter) -> void:
		result = await adapter.run("real contract probe", "scripts/agent_core.gd", 5)
		done = true

func _real_control() -> bool:
	var owner := Owner.new()
	var pipeline := RealContractPipeline.new()
	pipeline.ai = AIClient.new()
	pipeline.tools = ToolRegistry.new()
	owner.add_child(pipeline)
	root.add_child(owner)
	var adapter := ContractTestAdapter.new()
	adapter.bind(pipeline)
	var first := await adapter.run("real contract", "scripts/agent_core.gd", 5)
	if not first.get("ok", false) or pipeline.calls != 5 or pipeline._running: return false
	var progress := pipeline.mutation_status()
	if progress.requested != 5 or progress.completed != 5 or progress.verified != 5: return false
	pipeline.stop_mutations()
	pipeline.resume_mutations()
	var old := await adapter.prepare_winner(first.tournament_id)
	if old.get("ok", true) or pipeline.fixture.store_calls != 0: return false
	pipeline.stall = true
	var probe := AsyncProbe.new()
	probe.run(adapter)
	if not pipeline._running or pipeline.calls != 6: return false
	progress = pipeline.mutation_status()
	if progress.requested != 5 or progress.completed != 0 or progress.verified != 0: return false
	pipeline.pause_mutations()
	pipeline.release_proposal.emit()
	await process_frame
	if probe.done or not pipeline.mutation_status().waiting_at_boundary or pipeline.calls != 6: return false
	pipeline.stop_mutations()
	pipeline.resume_mutations()
	if pipeline.mutation_status().mode != "stopped" or not pipeline._running: return false
	await process_frame
	await process_frame
	if not probe.done or probe.result.get("ok", true) or pipeline._running or pipeline.fixture.store_calls != 0: return false
	pipeline.resume_mutations()
	pipeline.stall = false
	var fresh := await adapter.run("fresh", "scripts/agent_core.gd", 5)
	if not fresh.get("ok", false): return false
	var handoff := await adapter.prepare_winner(fresh.tournament_id)
	if not handoff.get("ok", false) or pipeline.fixture.store_calls != 1: return false
	progress = pipeline.mutation_status()
	if progress.requested != 0 or progress.completed != 0 or progress.verified != 0: return false
	pipeline.ai.core_runtime.android_runtime.free()
	pipeline.ai.core_runtime.desktop_runtime.free()
	pipeline.ai.core_runtime.free()
	pipeline.ai.free()
	pipeline.tools.free()
	owner.free()
	return true

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var pipeline := FakeCorePipeline.new()
	var native_windows := OS.get_name() == "Windows"
	var adapter = AuroraEvolutionCoreTournamentAdapter.new() if native_windows else ContractTestAdapter.new()
	adapter.bind(pipeline)

	var contract := adapter.contract_status()
	if not bool(contract.get("ok", false)):
		_fail("Fake existing pipeline contract was rejected: " + JSON.stringify(contract), 2)
		return

	var tournament: Dictionary = await adapter.run("improve deterministic reliability", "scripts/agent_core.gd", 5)
	if not bool(tournament.get("ok", false)):
		_fail("Core tournament failed: " + JSON.stringify(tournament), 3)
		return
	if int(tournament.get("population_size", 0)) != 5 or int(tournament.get("verified_count", 0)) != 5:
		_fail("Core tournament did not evaluate five distinct verified candidates", 4)
		return
	if pipeline.propose_calls != 5:
		_fail("Core tournament did not generate exactly five candidates", 5)
		return
	if pipeline.store_calls != 0:
		_fail("Level 2 tournament stored/promoted a winner before handoff", 6)
		return
	if pipeline._running:
		_fail("Core pipeline lock was not released after tournament", 7)
		return
	if pipeline.verify_calls < 6 or pipeline.review_calls < 6:
		_fail("Winner did not receive an independent second verification/review", 8)
		return

	var tournament_id := str(tournament.get("tournament_id", ""))
	if tournament_id.is_empty():
		_fail("Core tournament did not return a handoff token", 9)
		return

	var handoff: Dictionary = await adapter.prepare_winner(tournament_id)
	if not bool(handoff.get("ok", false)):
		_fail("Core promotion handoff failed: " + JSON.stringify(handoff), 10)
		return
	if pipeline.store_calls != 1:
		_fail("Promotion handoff did not store exactly one winner", 11)
		return
	if pipeline._running:
		_fail("Core pipeline lock was not released after handoff", 12)
		return
	if bool(handoff.get("applied_to_dev_checkout", true)):
		_fail("Core promotion handoff applied code directly to dev checkout", 13)
		return
	if str(handoff.get("promotion", "")) != "signed_update":
		_fail("Core promotion handoff bypassed signed-update authority", 14)
		return
	if pipeline.verify_calls < 7 or pipeline.review_calls < 7:
		_fail("Level 3 handoff did not cleanly reverify the winner", 15)
		return

	var replay: Dictionary = await adapter.prepare_winner(tournament_id)
	if bool(replay.get("ok", false)):
		_fail("Consumed Core tournament winner could be replayed", 16)
		return

	pipeline.busy = true
	var update_blocked: Dictionary = await adapter.run("blocked during update", "scripts/agent_core.gd", 5)
	if bool(update_blocked.get("ok", false)) or str(update_blocked.get("stage", "")) != "update_guard":
		_fail("Signed update activity did not block Core tournament", 17)
		return

	if not await _real_control():
		_fail("Real Core control contract: pause/stop/handoff regression", 18)
		return
	print("AURORA_CORE_TOURNAMENT_SMOKE_OK population=5 handoff=1 second_verify=true signed_update=true lock=true native_windows=%s" % str(native_windows).to_lower())
	quit(0)

func _fail(message: String, code: int) -> void:
	push_error(message)
	quit(code)
