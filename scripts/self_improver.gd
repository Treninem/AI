class_name SelfImprover
extends Node

signal improvement_stage(stage: String, details: Dictionary)
signal improvement_verified(result: Dictionary)
signal improvement_rejected(result: Dictionary)
signal mutation_population_started(goal: String, requested: int)
signal mutation_candidate_completed(candidate: Dictionary)
signal mutation_tournament_completed(result: Dictionary)
signal mutation_control_changed(status: Dictionary)

const GENERATED_ROOT := "res://generated/"
const RUNTIME_GENERATED_ROOT := "user://generated/"
const HOT_TOOL_PREFIX := "aurora_ext_"
const MIN_MUTATIONS := 3
const MAX_MUTATIONS := 10
const MAX_GENERATION_ATTEMPTS := 24
const MUTATION_STRATEGIES := [
	"robustness_and_edge_cases",
	"performance_and_low_allocations",
	"precision_and_determinism",
	"simplicity_and_maintainability",
	"context_quality_and_reasoning",
	"observability_and_diagnostics",
	"composability_and_reuse",
	"failure_resistance",
	"input_validation",
	"low_memory_behavior"
]
const HOT_BLOCKED_MARKERS := [
	"OS.", "FileAccess", "DirAccess", "ProjectSettings", "Engine.", "ClassDB",
	"DisplayServer", "RenderingServer", "AudioServer", "Input.", "InputMap",
	"HTTPRequest", "HTTPClient", "TCPServer", "StreamPeerTCP", "UDPServer", "PacketPeerUDP",
	"WebSocket", "IP.", "JavaClassWrapper", "JavaScriptBridge", "ResourceLoader",
	"ResourceSaver", "GDScript.new", "source_code", "Expression.new", "preload(",
	"instance_from_id", "@tool", "@onready", "get_tree(", "get_parent(", "while true",
	"Thread.new", "Mutex.new", "Semaphore.new"
]

var tools: ToolRegistry
var ai: AIClient
var _mutation_active := false
var _mutation_mode := "running"
var _mutation_epoch := 0
var _mutation_session := Crypto.new().generate_random_bytes(16).hex_encode()
var _mutation_goal := ""
var _mutation_requested := 0
var _mutation_completed := 0
var _mutation_verified := 0
var _mutation_stage := ""
var _mutation_waiting := false
var _mutation_update_interrupted := false

func mutation_status() -> Dictionary:
	return {"active": _mutation_active, "mode": _mutation_mode, "goal": _mutation_goal, "requested": _mutation_requested, "completed": _mutation_completed, "verified": _mutation_verified, "stage": _mutation_stage, "waiting_at_boundary": _mutation_waiting}

func _emit_improvement_stage(stage: String, details: Dictionary) -> void:
	if _mutation_active:
		_mutation_stage = stage
		mutation_control_changed.emit(mutation_status())
	improvement_stage.emit(stage, details)

func mutation_admission_open() -> bool:
	return _mutation_mode == "running" and not _mutation_active and not _signed_update_busy()

func pause_mutations() -> void:
	if _mutation_mode == "running":
		_mutation_mode = "paused"
		mutation_control_changed.emit(mutation_status())

func resume_mutations() -> void:
	# A stopped job must unwind before another job can start.
	if _mutation_mode == "stopped" and _mutation_active:
		return
	_mutation_mode = "running"
	mutation_control_changed.emit(mutation_status())

func stop_mutations() -> void:
	if _mutation_mode != "stopped":
		_mutation_epoch += 1
		_mutation_mode = "stopped"
		mutation_control_changed.emit(mutation_status())

func _signed_update_busy() -> bool:
	var updater := get_node_or_null("/root/AuroraUpdate") as AuroraUpdateManager if is_inside_tree() else null
	return updater != null and updater.mutation_update_has_priority()

func _mutation_cancelled(epoch: int) -> bool:
	if epoch < 0: return false
	if epoch != _mutation_epoch or _mutation_mode == "stopped": return true
	# Once interrupted, never allow a cancelled in-flight result to revive
	# just because installation failed or the downloaded offer changed.
	if _mutation_active and _signed_update_busy():
		_mutation_update_interrupted = true
	return _mutation_update_interrupted

func _mutation_boundary(epoch: int, stage: String) -> bool:
	if epoch < 0:
		return true
	_mutation_stage = stage
	while true:
		if _mutation_cancelled(epoch):
			if _mutation_waiting:
				_mutation_waiting = false
				mutation_control_changed.emit(mutation_status())
			return false
		if _mutation_mode == "paused":
			if not is_inside_tree(): return false
			if not _mutation_waiting:
				_mutation_waiting = true
				mutation_control_changed.emit(mutation_status())
			await get_tree().process_frame
			continue
		_mutation_waiting = false
		mutation_control_changed.emit(mutation_status())
		# A synchronous listener can pause, stop or begin an update.
		if _mutation_mode != "paused":
			return not _mutation_cancelled(epoch)
	return false

func mutation_result_allowed(result: Dictionary) -> bool:
	return _mutation_mode == "running" and not _mutation_update_interrupted and not _signed_update_busy() and not _mutation_session.is_empty() and str(result.get("mutation_session", "")) == _mutation_session and int(result.get("mutation_epoch", -1)) == _mutation_epoch

func _stopped_result() -> Dictionary:
	if _mutation_update_interrupted and _mutation_mode != "stopped":
		return {"ok": false, "stage": "mutation_update_pending", "error": "Мутация завершена без применения: приоритет у обновления."}
	return {"ok": false, "stage": "mutation_stopped", "error": "Мутация остановлена. Результат не будет применён."}


func setup(tool_registry: ToolRegistry, ai_client: AIClient) -> void:
	tools = tool_registry
	ai = ai_client

func propose_improvement(goal: String, mutation_index := 0, strategy := "balanced", previous_signatures: Array = [], epoch := -1) -> Dictionary:
	if ai == null:
		return {"ok": false, "error": "AI client is not configured"}
	var mutation_tag := "m%02d" % maxi(0, mutation_index + 1)
	var diversity := ""
	if not previous_signatures.is_empty():
		diversity = "\nУже созданные варианты (НЕ ПОВТОРЯЙ их путь/структуру/идею):\n- " + "\n- ".join(previous_signatures.slice(0, OwnerResourcePolicy.count(previous_signatures.size(), "hot_diversity_items")))
	var prompt := """
Ты создаёшь ОДНУ независимую мутацию AuroraFox — Godot 4.7.1 проекта автономного локального AI.
Цель эволюции: %s
Номер мутации: %s
Стратегия этой мутации: %s

Эта мутация участвует в автоматическом турнире против других независимых копий.
Она должна реально отличаться архитектурной идеей/алгоритмом, а не только именами.
Используй %s в имени файла и имени хотя бы одного aurora_ext_ инструмента, чтобы исключить коллизии.%s

Верни ТОЛЬКО строгий JSON:
{"path":"res://generated/<filename>.gd","content":"полный готовый GDScript","reason":"что улучшает и чем эта мутация отличается","verification":"что должно подтвердить корректность"}

ОБЯЗАТЕЛЬНЫЙ КОНТРАКТ HOT-EXTENSION:
- файл начинается с `extends RefCounted`;
- реализуй `func aurora_extension_manifest() -> Dictionary`;
- реализуй `func aurora_extension_self_test() -> Dictionary`, он должен быть детерминированным, быстрым и вернуть {"ok": true, ...} только если внутренняя проверка прошла;
- manifest должен содержать `name`, `description`, `tools`;
- каждый элемент tools: {"name":"aurora_ext_<unique>","description":"...","schema":{...},"method":"_method_name"};
- каждый method принимает один Dictionary args и возвращает результат; асинхронный метод допустим;
- имена инструментов только с префиксом aurora_ext_ и не должны совпадать друг с другом;
- расширение не получает ToolRegistry и не регистрирует инструменты самостоятельно;
- расширение НЕ является Node, не входит в scene tree и не использует get_tree/get_parent;
- запрещён прямой доступ к OS, файлам, настройкам движка, сети, динамической загрузке ресурсов/скриптов, потокам и системным singleton API;
- горячее расширение должно быть вычислительным/логическим. Новые привилегии, файлы, сеть или системные действия делаются только через полноценное подписанное обновление AuroraFox.

ОБЩИЕ ПРАВИЛА:
- только новый .gd внутри логического res://generated/;
- никакого TODO/FIXME/placeholder/stub/pass/implement later;
- код должен быть самодостаточным и совместимым с Godot 4.7.1;
- не меняй project.godot, autoload, секреты, обновлятор и существующее ядро;
- не удаляй файлы;
- не утверждай, что код проверен: AuroraFox сама выполнит независимые тесты каждой мутации.
""" % [goal.strip_edges(), mutation_tag, strategy, mutation_tag, diversity]
	var result: Dictionary
	if epoch >= 0:
		result = await ai.chat_cancellable([{"role":"user","content":prompt}], 0.45, _mutation_cancelled.bind(epoch))
	else:
		result = await ai.chat([{"role":"user","content":prompt}], 0.45)
	if not await _mutation_boundary(epoch, "proposal_result"):
		return _stopped_result()
	if not result.get("ok", false):
		return result
	var text := str(result.get("content", "")).replace("```json", "").replace("```", "").strip_edges()
	var proposal = JSON.parse_string(text)
	if not proposal is Dictionary:
		return {"ok": false, "error": "Invalid improvement proposal JSON", "mutation": mutation_tag}
	var validation := _validate_proposal(proposal)
	if not validation.get("ok", false):
		validation["mutation"] = mutation_tag
		return validation
	proposal["mutation_index"] = mutation_index
	proposal["mutation_tag"] = mutation_tag
	proposal["strategy"] = strategy
	return {"ok": true, "proposal": proposal}

func run_mutation_tournament(goal: String, requested_count := 5) -> Dictionary:
	if _signed_update_busy():
		return {"ok": false, "stage": "mutation_update_pending", "error": "Сначала завершите установку обновления."}
	if not mutation_admission_open():
		return {"ok": false, "stage": "mutation_unavailable", "error": "Мутации приостановлены, остановлены или уже выполняются."}
	_mutation_epoch += 1
	_mutation_update_interrupted = false
	_mutation_active = true
	_mutation_goal = goal
	_mutation_requested = clampi(requested_count, MIN_MUTATIONS, MAX_MUTATIONS)
	_mutation_completed = 0
	_mutation_verified = 0
	_mutation_stage = "starting"
	var epoch := _mutation_epoch
	mutation_control_changed.emit(mutation_status())
	var result := await _run_mutation_body(goal, requested_count, epoch)
	if _mutation_cancelled(epoch):
		result = _stopped_result()
	elif bool(result.get("ok", false)):
		if not await _mutation_boundary(epoch, "result_ready"):
			result = _stopped_result()
		else:
			result["mutation_epoch"] = epoch
			result["mutation_session"] = _mutation_session
	_mutation_active = false
	_mutation_waiting = false
	_mutation_stage = "complete" if bool(result.get("ok", false)) else str(result.get("stage", "failed"))
	mutation_control_changed.emit(mutation_status())
	if bool(result.get("ok", false)) and _signed_update_busy():
		_mutation_update_interrupted = true
	if _mutation_cancelled(epoch):
		result = _stopped_result()
		if epoch == _mutation_epoch and not _mutation_active and _mutation_stage != str(result.get("stage", "")):
			_mutation_stage = str(result.get("stage", ""))
			mutation_control_changed.emit(mutation_status())
	if not bool(result.get("ok", false)):
		improvement_rejected.emit(result)
	mutation_tournament_completed.emit(result)
	return result

func _mutation_platform_supported() -> bool:
	return OS.get_name() in ["Windows", "Android"]

func _run_mutation_body(goal: String, requested_count: int, epoch: int) -> Dictionary:
	if not await _mutation_boundary(epoch, "starting"):
		return _stopped_result()
	if ai == null or tools == null:
		return {"ok": false, "error": "SelfImprover is not fully configured", "stage": "setup"}
	if not _mutation_platform_supported():
		return {"ok": false, "error": "Automatic mutation tournament verification is supported on Windows and Android", "stage": "platform"}

	var requested := clampi(requested_count, MIN_MUTATIONS, MAX_MUTATIONS)
	mutation_population_started.emit(goal, requested)
	_emit_improvement_stage("mutation_population", {
		"goal": goal,
		"requested": requested,
		"min": MIN_MUTATIONS,
		"max": MAX_MUTATIONS,
		"platform": OS.get_name()
	})

	var population: Array = []
	var verified: Array = []
	var signatures: Array = []
	var seen_hashes: Dictionary = {}
	var seen_paths: Dictionary = {}
	var generation_errors: Array = []
	var attempt := 0

	# Create the requested population and, when needed, keep generating distinct
	# candidates until at least three independently verified finalists exist.
	while (population.size() < requested or verified.size() < MIN_MUTATIONS) and population.size() < MAX_MUTATIONS and attempt < MAX_GENERATION_ATTEMPTS:
		if not await _mutation_boundary(epoch, "proposal"):
			return _stopped_result()
		var strategy := str(MUTATION_STRATEGIES[attempt % MUTATION_STRATEGIES.size()])
		var proposal_result: Dictionary = await propose_improvement(goal, attempt, strategy, signatures, epoch)
		if not await _mutation_boundary(epoch, "proposal_received"):
			return _stopped_result()
		attempt += 1
		if not proposal_result.get("ok", false):
			generation_errors.append(_compact(proposal_result))
			continue
		var proposal: Dictionary = proposal_result.get("proposal", {})
		var content := str(proposal.get("content", ""))
		var sha := _sha256_text(content)
		var path := str(proposal.get("path", ""))
		if sha.is_empty() or seen_hashes.has(sha) or seen_paths.has(path):
			generation_errors.append({"ok": false, "error": "duplicate mutation rejected", "path": path, "sha256": sha})
			continue
		seen_hashes[sha] = true
		seen_paths[path] = true
		signatures.append("%s | %s | %s" % [path, OwnerResourcePolicy.clip(str(proposal.get("reason", "")), "hot_signature_reason_chars"), sha.substr(0, 12)])
		var candidate := await _verify_tournament_candidate(goal, proposal, population.size(), epoch)
		if not await _mutation_boundary(epoch, "candidate_checked"):
			return _stopped_result()
		population.append(candidate)
		if candidate.get("verified", false):
			verified.append(candidate)
		_mutation_completed = population.size()
		_mutation_verified = verified.size()
		mutation_control_changed.emit(mutation_status())
		mutation_candidate_completed.emit(_compact(candidate))

	if population.size() < MIN_MUTATIONS:
		return _finish_rejected_tournament({
			"ok": false,
			"stage": "population",
			"error": "Could not create at least 3 distinct valid mutations",
			"goal": goal,
			"population_size": population.size(),
			"verified_count": verified.size(),
			"generation_attempts": attempt,
			"generation_errors": generation_errors.slice(0, OwnerResourcePolicy.count(generation_errors.size(), "hot_generation_error_items")),
			"candidates": _compact_candidates(population)
		})

	if verified.size() < MIN_MUTATIONS:
		return _finish_rejected_tournament({
			"ok": false,
			"stage": "competition",
			"error": "Fewer than 3 mutations passed independent tests; automatic update cancelled",
			"goal": goal,
			"population_size": population.size(),
			"verified_count": verified.size(),
			"generation_attempts": attempt,
			"candidates": _compact_candidates(population)
		})

	_emit_improvement_stage("competition", {"goal": goal, "population": population.size(), "verified": verified.size()})
	if not await _mutation_boundary(epoch, "competition"):
		return _stopped_result()
	var judge := await _judge_verified_candidates(goal, verified, epoch)
	if not await _mutation_boundary(epoch, "judge_result"):
		return _stopped_result()
	_apply_judge_scores(verified, judge)
	verified.sort_custom(func(a, b):
		var score_a := float(a.get("score", 0.0))
		var score_b := float(b.get("score", 0.0))
		if not is_equal_approx(score_a, score_b):
			return score_a > score_b
		return str(a.get("sha256", "")) < str(b.get("sha256", ""))
	)

	var winner: Dictionary = verified[0]
	var winner_proposal: Dictionary = winner.get("proposal", {})
	_emit_improvement_stage("winner_final_test", {
		"goal": goal,
		"path": winner_proposal.get("path", ""),
		"score": winner.get("score", 0.0),
		"verified_candidates": verified.size(),
		"platform": OS.get_name()
	})

	# The winning code is tested a second time immediately before staging.
	if not await _mutation_boundary(epoch, "winner_final_test"):
		return _stopped_result()
	var staged := await apply_generated_module(winner_proposal, epoch)
	if not await _mutation_boundary(epoch, "winner_staged"):
		return _stopped_result()
	if not staged.get("ok", false):
		return _finish_rejected_tournament({
			"ok": false,
			"stage": "winner_final_test",
			"error": str(staged.get("error", "Winning mutation failed final verification")),
			"goal": goal,
			"population_size": population.size(),
			"verified_count": verified.size(),
			"winner": _candidate_public(winner),
			"final_verification": _compact(staged),
			"scoreboard": _scoreboard(verified),
			"judge": _compact(judge)
		})

	var result := {
		"ok": true,
		"tournament": true,
		"goal": goal,
		"population_size": population.size(),
		"verified_count": verified.size(),
		"generation_attempts": attempt,
		"winner": _candidate_public(winner),
		"scoreboard": _scoreboard(verified),
		"judge": _compact(judge),
		"stage_path": staged.get("stage_path", ""),
		"sha256": staged.get("sha256", ""),
		"path": staged.get("path", ""),
		"verified": true,
		"staged": true,
		"platform": OS.get_name(),
		"final_verification": _compact(staged.get("verification", {}))
	}
	return result

func _finish_rejected_tournament(result: Dictionary) -> Dictionary:
	return result

func _verify_tournament_candidate(goal: String, proposal: Dictionary, index: int, epoch: int) -> Dictionary:
	_emit_improvement_stage("candidate_test", {
		"goal": goal,
		"candidate": index + 1,
		"path": proposal.get("path", ""),
		"strategy": proposal.get("strategy", ""),
		"platform": OS.get_name()
	})
	var verification := await evaluate_generated_module(proposal, epoch)
	var verified_ok := bool(verification.get("ok", false) and verification.get("verified", false))
	var candidate := {
		"index": index,
		"mutation_tag": proposal.get("mutation_tag", ""),
		"strategy": proposal.get("strategy", ""),
		"path": proposal.get("path", ""),
		"sha256": _sha256_text(str(proposal.get("content", ""))),
		"reason": str(proposal.get("reason", "")),
		"proposal": proposal,
		"verification": _compact(verification),
		"verified": verified_ok,
		"base_score": 0.0,
		"judge_score": 0.0,
		"score": 0.0
	}
	if verified_ok:
		var base := _deterministic_candidate_score(goal, proposal, verification)
		candidate["base_score"] = base
		candidate["score"] = base
	return candidate

func _deterministic_candidate_score(goal: String, proposal: Dictionary, verification: Dictionary) -> float:
	if not verification.get("ok", false):
		return 0.0
	var score := 60.0
	var content := str(proposal.get("content", ""))
	var reason := str(proposal.get("reason", ""))
	var verification_text := str(proposal.get("verification", ""))
	var lines := content.split("\n").size()
	if reason.length() >= 80: score += 4.0
	if verification_text.length() >= 40: score += 3.0
	score += minf(10.0, float(_goal_overlap(goal, reason + "\n" + content)) * 1.5)
	if lines >= 12 and lines <= 180: score += 5.0
	elif lines > 320: score -= 4.0
	if content.contains("match ") or content.contains("if "): score += 2.0
	if content.contains("clamp") or content.contains("is Dictionary") or content.contains("typeof"):
		score += 2.0
	var test_value: Variant = verification.get("test", {})
	if test_value is Dictionary and bool(test_value.get("ok", false)):
		score += 4.0
	return clampf(score, 0.0, 75.0)

func _goal_overlap(goal: String, text: String) -> int:
	var haystack := text.to_lower()
	var seen: Dictionary = {}
	var count := 0
	for raw in goal.to_lower().split(" ", false):
		var token := str(raw).strip_edges().trim_prefix(".").trim_suffix(".").trim_suffix(",").trim_suffix(":")
		if token.length() < 4 or seen.has(token):
			continue
		seen[token] = true
		if haystack.contains(token):
			count += 1
	return count

func _judge_verified_candidates(goal: String, candidates: Array, epoch: int) -> Dictionary:
	if ai == null:
		return {"ok": false, "error": "AI judge unavailable"}
	var public_candidates: Array = []
	for i in range(candidates.size()):
		var candidate: Dictionary = candidates[i]
		var proposal: Dictionary = candidate.get("proposal", {})
		public_candidates.append({
			"index": i,
			"strategy": candidate.get("strategy", ""),
			"reason": OwnerResourcePolicy.clip(str(proposal.get("reason", "")), "hot_reason_chars"),
			"verification": OwnerResourcePolicy.clip(str(proposal.get("verification", "")), "hot_verification_chars"),
			"content": OwnerResourcePolicy.clip(str(proposal.get("content", "")), "hot_review_source_chars"),
			"base_score": candidate.get("base_score", 0.0)
		})
	var prompt := """
Ты судья турнира мутаций AuroraFox. Все варианты ниже уже независимо прошли обязательные тесты AuroraFox.
Цель: %s

Оцени каждый вариант 0..100 по одинаковым критериям:
1) соответствие цели;
2) корректность алгоритма и обработка краёв;
3) устойчивость к плохому вводу;
4) эффективность;
5) простота сопровождения;
6) полезность как инструмента AuroraFox.
Не награждай длину кода и не выдумывай результаты тестов.

Верни ТОЛЬКО JSON:
{"scores":[{"index":0,"score":0,"reason":"кратко"}],"winner_index":0}

Кандидаты:
%s
""" % [goal, JSON.stringify(public_candidates)]
	var response := await ai.chat_cancellable([{"role":"user","content":prompt}], 0.0, _mutation_cancelled.bind(epoch))
	if not response.get("ok", false):
		return response
	var text := str(response.get("content", "")).replace("```json", "").replace("```", "").strip_edges()
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		return {"ok": false, "error": "Mutation judge returned invalid JSON"}
	var scores = parsed.get("scores", [])
	if not scores is Array:
		return {"ok": false, "error": "Mutation judge scores are invalid"}
	return {"ok": true, "scores": scores, "winner_index": int(parsed.get("winner_index", -1))}

func _apply_judge_scores(candidates: Array, judge: Dictionary) -> void:
	if not judge.get("ok", false):
		return
	var by_index: Dictionary = {}
	for item in judge.get("scores", []):
		if not item is Dictionary:
			continue
		var idx := int(item.get("index", -1))
		if idx < 0 or idx >= candidates.size():
			continue
		by_index[idx] = {
			"score": clampf(float(item.get("score", 0.0)), 0.0, 100.0),
			"reason": OwnerResourcePolicy.clip(str(item.get("reason", "")), "hot_judge_reason_chars")
		}
	for i in range(candidates.size()):
		var candidate: Dictionary = candidates[i]
		if by_index.has(i):
			var judgement: Dictionary = by_index[i]
			candidate["judge_score"] = float(judgement.get("score", 0.0))
			candidate["judge_reason"] = judgement.get("reason", "")
			candidate["score"] = clampf(float(candidate.get("base_score", 0.0)) + float(candidate.get("judge_score", 0.0)) * 0.25, 0.0, 100.0)
		candidates[i] = candidate

func _scoreboard(candidates: Array) -> Array:
	var result: Array = []
	for candidate in candidates:
		if candidate is Dictionary:
			result.append(_candidate_public(candidate))
	return result

func _compact_candidates(candidates: Array) -> Array:
	var result: Array = []
	for candidate in candidates:
		if candidate is Dictionary:
			result.append(_candidate_public(candidate))
	return result

func _candidate_public(candidate: Dictionary) -> Dictionary:
	return {
		"index": candidate.get("index", -1),
		"mutation_tag": candidate.get("mutation_tag", ""),
		"strategy": candidate.get("strategy", ""),
		"path": candidate.get("path", ""),
		"sha256": candidate.get("sha256", ""),
		"reason": OwnerResourcePolicy.clip(str(candidate.get("reason", "")), "hot_reason_chars"),
		"verified": bool(candidate.get("verified", false)),
		"base_score": float(candidate.get("base_score", 0.0)),
		"judge_score": float(candidate.get("judge_score", 0.0)),
		"judge_reason": OwnerResourcePolicy.clip(str(candidate.get("judge_reason", "")), "hot_judge_reason_chars"),
		"score": float(candidate.get("score", 0.0)),
		"verification": _compact(candidate.get("verification", {}))
	}

func evaluate_generated_module(proposal: Dictionary, epoch := -1) -> Dictionary:
	if not await _mutation_boundary(epoch, "runtime_contract_test"):
		return _stopped_result()
	var validation := _validate_proposal(proposal)
	if not validation.get("ok", false):
		improvement_rejected.emit(validation)
		return validation
	if tools == null:
		return {"ok": false, "error": "Tool registry is not configured"}
	var platform := OS.get_name()
	if platform not in ["Windows", "Android"]:
		return {"ok": false, "error": "Automatic self-improvement verification is supported on Windows and Android", "stage": "platform"}

	var path := str(validation.get("path", ""))
	var content := str(proposal.get("content", ""))
	_emit_improvement_stage("runtime_contract_test", {"path": path, "platform": platform})
	var runtime_test := _runtime_contract_test(content)
	if not runtime_test.get("ok", false):
		return _reject("runtime_contract_test", runtime_test)

	if platform == "Android":
		var android_result := {
			"ok": true,
			"verified": true,
			"path": path,
			"reason": str(proposal.get("reason", "")),
			"platform": platform,
			"test": runtime_test,
			"content_sha256": _sha256_text(content),
			"verification_mode": "restricted_gdscript_compile_contract"
		}
		improvement_verified.emit(android_result)
		return android_result

	# Windows performs the runtime contract check above and then a second,
	# independent full-project test in a copied workspace using pinned Godot 4.7.1.
	var relative := path.trim_prefix("res://")
	_emit_improvement_stage("workspace", {"path": path})
	var created = await tools.call_tool("workspace_create", {
		"task": "AuroraFox self-improvement verification: " + str(proposal.get("reason", "generated extension")),
		"runtime": "local"
	})
	if not await _mutation_boundary(epoch, "workspace_create_result"):
		return _stopped_result()
	if not _ok(created): return _reject("workspace_create", created)

	_emit_improvement_stage("import", {"workspace": created.get("workspace", {})})
	var imported = await tools.call_tool("workspace_import_project", {
		"project_path": "res://",
		"target": "project",
		"max_files": OwnerResourcePolicy.value("hot_project_files"),
		"max_bytes": OwnerResourcePolicy.value("hot_project_bytes")
	})
	if not await _mutation_boundary(epoch, "workspace_import_project_result"):
		return _stopped_result()
	if not _ok(imported): return _reject("workspace_import_project", imported)

	_emit_improvement_stage("candidate", {"path": relative})
	var written = await tools.call_tool("workspace_write", {
		"path": "project/" + relative,
		"content": content
	})
	if not await _mutation_boundary(epoch, "workspace_write_result"):
		return _stopped_result()
	if not _ok(written): return _reject("workspace_write", written)

	var reread = await tools.call_tool("workspace_read", {"path": "project/" + relative, "area": "work"})
	if not await _mutation_boundary(epoch, "workspace_read_result"):
		return _stopped_result()
	if not _ok(reread): return _reject("workspace_read", reread)
	if str(reread.get("content", "")) != content:
		return _reject("candidate_integrity", {"ok": false, "error": "Sandbox candidate differs from proposed content"})

	_emit_improvement_stage("godot_test", {"cwd": "project", "version": "4.7.1"})
	var tested = await tools.call_tool("workspace_test", {"language": "gdscript", "cwd": "project"})
	if not await _mutation_boundary(epoch, "workspace_test_result"):
		return _stopped_result()
	if not _ok(tested): return _reject("workspace_test", tested)

	var result := {
		"ok": true,
		"verified": true,
		"path": path,
		"reason": str(proposal.get("reason", "")),
		"platform": platform,
		"runtime_contract": runtime_test,
		"workspace": created.get("workspace", {}),
		"import": _compact(imported),
		"test": _compact(tested),
		"content_sha256": _sha256_text(content),
		"verification_mode": "runtime_contract_plus_full_project_godot_4_7_1"
	}
	improvement_verified.emit(result)
	return result

func _runtime_contract_test(content: String) -> Dictionary:
	# This check is available inside both desktop and Android Godot. It compiles
	# the exact generated GDScript and validates the executable extension contract.
	# Privileged APIs were rejected before this function is reached.
	var script := GDScript.new()
	script.source_code = content
	var reload_error := script.reload()
	if reload_error != OK:
		return {"ok": false, "error": "Generated GDScript failed to compile", "code": reload_error}
	if not script.can_instantiate():
		return {"ok": false, "error": "Generated GDScript cannot be instantiated"}
	var instance = script.new()
	if instance == null:
		return {"ok": false, "error": "Generated GDScript instance creation failed"}
	if not instance.has_method("aurora_extension_manifest"):
		return {"ok": false, "error": "Compiled extension is missing aurora_extension_manifest"}
	if not instance.has_method("aurora_extension_self_test"):
		return {"ok": false, "error": "Compiled extension is missing aurora_extension_self_test"}

	var manifest_value = instance.call("aurora_extension_manifest")
	if not manifest_value is Dictionary:
		return {"ok": false, "error": "Extension manifest must return Dictionary"}
	var manifest: Dictionary = manifest_value
	var declared_tools = manifest.get("tools", [])
	if not declared_tools is Array or declared_tools.is_empty():
		return {"ok": false, "error": "Extension manifest must declare at least one tool"}
	var seen: Dictionary = {}
	for tool_value in declared_tools:
		if not tool_value is Dictionary:
			return {"ok": false, "error": "Extension tool declaration must be Dictionary"}
		var tool: Dictionary = tool_value
		var tool_name := str(tool.get("name", ""))
		var method_name := str(tool.get("method", ""))
		if not tool_name.begins_with(HOT_TOOL_PREFIX):
			return {"ok": false, "error": "Extension tool name must begin with aurora_ext_"}
		if seen.has(tool_name):
			return {"ok": false, "error": "Extension manifest contains duplicate tool name: " + tool_name}
		seen[tool_name] = true
		if method_name.is_empty() or not instance.has_method(method_name):
			return {"ok": false, "error": "Extension tool method is missing: " + method_name}
		var schema_value = tool.get("schema", {})
		if not schema_value is Dictionary:
			return {"ok": false, "error": "Extension tool schema must be Dictionary"}

	var self_test_value = instance.call("aurora_extension_self_test")
	if not self_test_value is Dictionary:
		return {"ok": false, "error": "aurora_extension_self_test must return Dictionary"}
	var self_test: Dictionary = self_test_value
	if not bool(self_test.get("ok", false)):
		return {"ok": false, "error": str(self_test.get("error", "Extension self-test failed")), "self_test": _compact(self_test)}
	return {
		"ok": true,
		"compiled": true,
		"manifest_name": str(manifest.get("name", "")),
		"tools": seen.keys(),
		"self_test": _compact(self_test)
	}

func apply_generated_module(proposal: Dictionary, epoch := -1) -> Dictionary:
	var verification := await evaluate_generated_module(proposal, epoch)
	if not verification.get("ok", false):
		return verification
	if not await _mutation_boundary(epoch, "before_staging"):
		return _stopped_result()
	var logical_path := str(verification.get("path", ""))
	var stage_path := _stage_path(logical_path)
	if stage_path.is_empty():
		return _reject("stage_path", {"ok": false, "error": "Cannot resolve writable stage path"})
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(stage_path.get_base_dir()))
	var write_result = await tools.call_tool("write_file", {"path": stage_path, "content": str(proposal.get("content", ""))})
	if not await _mutation_boundary(epoch, "stage_written"):
		return _stopped_result()
	if not _ok(write_result): return _reject("stage_generated", write_result)
	var check = await tools.call_tool("read_file", {"path": stage_path})
	if not await _mutation_boundary(epoch, "stage_checked"):
		return _stopped_result()
	if not _ok(check): return _reject("stage_verify", check)
	var expected := str(proposal.get("content", ""))
	if str(check.get("content", "")) != expected:
		return _reject("stage_integrity", {"ok": false, "error": "Staged generated module differs from verified candidate"})
	return {
		"ok": true,
		"verified": true,
		"staged": true,
		"hot_extension": true,
		"path": logical_path,
		"stage_path": stage_path,
		"sha256": _sha256_text(expected),
		"verification": verification,
		"message": "Winning generated extension passed final verification and was staged for automatic activation."
	}

func _stage_path(logical_path: String) -> String:
	var safe := _safe_generated_path(logical_path)
	if safe.is_empty():
		return ""
	var relative := safe.trim_prefix(GENERATED_ROOT)
	var root := GENERATED_ROOT if OS.has_feature("editor") else RUNTIME_GENERATED_ROOT
	return root + relative

func _validate_proposal(proposal: Dictionary) -> Dictionary:
	var path := _safe_generated_path(str(proposal.get("path", "")))
	if path.is_empty(): return {"ok": false, "error": "Unsafe generated module path"}
	var content := str(proposal.get("content", ""))
	if content.strip_edges().is_empty(): return {"ok": false, "error": "Generated module is empty"}
	if OwnerResourcePolicy.value("hot_generated_bytes") > 0 and content.to_utf8_buffer().size() > OwnerResourcePolicy.value("hot_generated_bytes"):
		return {"ok": false, "error": "Generated module exceeds size limit"}
	if _contains_unfinished_markers(content):
		return {"ok": false, "error": "Generated module contains unfinished placeholder/stub markers"}
	if not content.contains("extends RefCounted"):
		return {"ok": false, "error": "Hot extension must extend RefCounted"}
	if content.contains("extends Node"):
		return {"ok": false, "error": "Hot extension cannot join the scene tree"}
	if not content.contains("func aurora_extension_manifest"):
		return {"ok": false, "error": "Hot extension is missing aurora_extension_manifest()"}
	if not content.contains("func aurora_extension_self_test"):
		return {"ok": false, "error": "Hot extension is missing aurora_extension_self_test()"}
	if not content.contains(HOT_TOOL_PREFIX):
		return {"ok": false, "error": "Hot extension does not declare an aurora_ext_ tool"}
	for marker in HOT_BLOCKED_MARKERS:
		if content.contains(marker):
			return {"ok": false, "error": "Hot extension uses blocked privileged API marker: " + marker}
	for line in content.split("\n"):
		var clean := str(line).strip_edges()
		var compact := clean.replace(" ", "").replace("\t", "")
		if compact.begins_with("load(") or compact.contains("=load(") or compact.begins_with("returnload("):
			return {"ok": false, "error": "Hot extension uses blocked dynamic load()"}
	return {"ok": true, "path": path}

func _safe_generated_path(value: String) -> String:
	var path := value.strip_edges().replace("\\", "/")
	if not path.begins_with(GENERATED_ROOT): return ""
	if not path.ends_with(".gd"): return ""
	var relative := path.trim_prefix(GENERATED_ROOT)
	if relative.is_empty() or relative.begins_with("/"): return ""
	if relative == ".." or relative.begins_with("../") or relative.contains("/../") or relative.contains(":"): return ""
	for part in relative.split("/", false):
		if part in ["", ".", ".."]: return ""
	return GENERATED_ROOT + relative

func _contains_unfinished_markers(content: String) -> bool:
	var lower := content.to_lower()
	var markers := [
		"todo", "fixme", "implement later", "not implemented", "placeholder",
		"example stub", "class_name examplestub", "pass #", "raise notimplemented",
		"push_error(\"not implemented", "return null # stub"
	]
	for marker in markers:
		if lower.contains(marker):
			return true
	return false

func _ok(value: Variant) -> bool:
	return value is Dictionary and bool(value.get("ok", false))

func _reject(stage: String, source: Variant) -> Dictionary:
	var source_dict: Dictionary = source if source is Dictionary else {"error": str(source)}
	var result := {
		"ok": false,
		"verified": false,
		"stage": stage,
		"error": str(source_dict.get("error", "Self-improvement verification failed")),
		"details": _compact(source_dict)
	}
	improvement_rejected.emit(result)
	return result

func _compact(value: Variant) -> Variant:
	if value is Dictionary:
		var out: Dictionary = value.duplicate(true)
		for key in out.keys():
			var text := str(out[key])
			if out[key] is String:
				out[key] = OwnerResourcePolicy.clip(text, "hot_evidence_chars")
		return out
	if value is Array:
		var arr: Array = value
		return arr.slice(0, OwnerResourcePolicy.count(arr.size(), "hot_evidence_items"))
	return value

func _sha256_text(text: String) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK: return ""
	if ctx.update(text.to_utf8_buffer()) != OK: return ""
	return ctx.finish().hex_encode().to_lower()
