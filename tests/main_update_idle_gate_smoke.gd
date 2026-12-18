extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _require(condition: bool, label: String) -> bool:
	if not condition:
		push_error("Update idle gate failed: " + label)
		quit(41)
		return false
	return true

func _run() -> void:
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	if not _require(not main.call("can_auto_apply_update"), "before ready"): return
	root.add_child(main)
	await create_timer(1.0).timeout
	if not _require(main.call("can_auto_apply_update"), "idle"): return
	var input: TextEdit = main.get("input")
	input.text = " "
	if not _require(not main.call("can_auto_apply_update"), "unsent whitespace"): return
	input.text = ""
	main.set("pending_attachments", [{"fixture": true}])
	if not _require(not main.call("can_auto_apply_update"), "attachments"): return
	main.set("pending_attachments", [])
	main.set("_desktop_reply_quote", "fixture")
	if not _require(not main.call("can_auto_apply_update"), "reply quote"): return
	main.set("_desktop_reply_quote", "")
	var checks: Array = [
		[main, "request_busy"], [main, "file_processing_busy"], [main, "core_recovery_busy"], [main, "feedback_review_busy"],
		[main.get_node("WorkManager"), "running"], [main.get_node("KnowledgeBase"), "import_busy"],
		[main.get_node("SelfImprovementCenter"), "busy"], [main.get_node("ComputerOverlay"), "setup_busy"],
		[main.get_node("AutonomousCoordinator"), "_cycle_running"], [main.get_node("CoreImprovementPipeline"), "_running"],
		[main.get_node("EvolutionRuntime/Controller"), "_cycle_running"],
		[main.get_node("EvolutionRuntime/CommunityLearningBridge"), "_running"],
		[root.get_node("AuroraVoice").get("speech_queue"), "running"],
	]
	for probe in checks:
		probe[0].set(probe[1], true)
		if not _require(not main.call("can_auto_apply_update"), str(probe[1])): return
		probe[0].set(probe[1], false)
	var wake: Node = root.get_node("AuroraVoice").get("wake")
	wake.set("mode", "continuous")
	if not _require(main.call("can_auto_apply_update"), "configured continuous mode alone"): return
	wake.set("_window_left", 1.0)
	if not _require(not main.call("can_auto_apply_update"), "active finite listening window"): return
	wake.set("_window_left", 0.0)
	if not _require(main.call("can_auto_apply_update"), "returns to idle"): return
	print("TRENVOQ_MAIN_UPDATE_GATE_OK 20 checks")
	main.queue_free()
	await process_frame
	quit(0)
