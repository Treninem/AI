extends SceneTree

class ProbeAI extends AIClient:
	var scoped_calls := 0
	var plain_calls := 0
	var cancel_on := 1
	var state := {"cancelled": false}
	var response := '{"objective":"fixture","steps":["check"],"ok":true,"confidence":0.5,"approved":false,"final_answer":"fixture","issues":[]}'
	func reset(on: int) -> void:
		scoped_calls = 0
		plain_calls = 0
		cancel_on = on
		state["cancelled"] = false
	func cancelled() -> bool:
		return state["cancelled"]
	func chat(_messages: Array, _temperature: float = 0.2) -> Dictionary:
		plain_calls += 1
		return {"ok": true, "content": response}
	func chat_cancellable(_messages: Array, _temperature: float, stop_check: Callable) -> Dictionary:
		scoped_calls += 1
		await get_tree().process_frame
		if scoped_calls == cancel_on:
			state["cancelled"] = true
		if stop_check.is_valid() and bool(stop_check.call()):
			return {"ok":false,"error":"Core request cancelled","cancelled":true}
		return {"ok": true, "content": response}

func _initialize() -> void:
	call_deferred("_run")

func _require(ok: bool, label: String) -> bool:
	if not ok:
		push_error("PLANNER_SCOPED_CANCEL_FAIL " + label)
		quit(1)
	return ok

func _run() -> void:
	var model := ProbeAI.new()
	root.add_child(model)
	var cognition := CognitionLayer.new()
	var team := SpecialistTeam.new()
	var dream := DreamCycle.new()
	for n in [cognition,team,dream]:
		root.add_child(n)
		n.setup(model)
	var check := Callable(model,"cancelled")
	model.reset(1)
	if not _require((await cognition.make_plan("fixture", [], [], check)).steps.is_empty() and model.scoped_calls == 1 and model.plain_calls == 0, "plan"): return
	model.reset(1)
	var verified: Dictionary = await cognition.verify_answer("fixture","draft",[],check)
	if not _require(not verified.ok and model.scoped_calls == 1 and model.plain_calls == 0, "verification"): return
	model.reset(1)
	if not _require((await cognition.extract_skill("fixture","draft",[{}],0.7,check)).is_empty() and model.scoped_calls == 1 and model.plain_calls == 0, "skill"): return
	model.reset(2)
	var consultation: Dictionary = await team.consult("fixture",{},check)
	if not _require(consultation.get("cancelled",false) and model.scoped_calls == 2 and model.plain_calls == 0, "second role stops remaining roles"): return
	model.reset(5)
	var architect: Dictionary = await team.consult("код fixture",{},check)
	if not _require(architect.get("cancelled",false) and model.scoped_calls == 5 and model.plain_calls == 0, "nested code architect scoped"): return
	model.reset(2)
	var plan: Dictionary = await team.synthesize("fixture",{},check)
	if not _require(plan.get("cancelled",false) and model.scoped_calls == 2 and model.plain_calls == 0, "cancel plan audit skips revision"): return
	model.reset(3)
	var revision: Dictionary = await team.synthesize("fixture",{},check)
	if not _require(revision.get("cancelled",false) and model.scoped_calls == 3 and model.plain_calls == 0, "cancel revision skips second audit"): return
	model.reset(1)
	var audit: Dictionary = await team.audit_answer("fixture","draft",[],{},check)
	if not _require(audit.get("cancelled",false) and model.scoped_calls == 1 and model.plain_calls == 0, "answer audit"): return
	model.reset(1)
	var old_count := dream.ideas.size()
	if not _require((await dream.reflect([],[],check)).is_empty() and dream.ideas.size() == old_count and model.scoped_calls == 1 and model.plain_calls == 0, "reflection cancel no save"): return
	model.reset(-1)
	var legacy: Dictionary = await cognition.make_plan("fixture",[],[])
	if not _require(legacy.steps == ["check"] and model.plain_calls == 1 and model.scoped_calls == 0, "unscoped background compatibility"): return
	model.reset(-1)
	model.state["cancelled"] = true
	if not _require((await team.consult("fixture",{},check)).get("cancelled",false) and model.scoped_calls == 0 and model.plain_calls == 0, "pre-cancel no model call"): return
	print("TRENVOQ_PLANNER_SCOPED_CANCEL_OK cases=11 nested_role_and_audit=true")
	for n in [cognition,team,dream,model]: n.queue_free()
	await process_frame
	quit(0)
