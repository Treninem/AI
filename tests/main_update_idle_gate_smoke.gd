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
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	if not _require(_legacy_windows_receipt_parser_cases(updater), "canonical legacy receipt arguments"): return
	if not _require(not updater._post_update_startup_ready(main), "pre-main updater health"): return
	updater.set_auto_check(false)
	var prefs := AutonomySettingsManager.SETTINGS_PATH
	var seeded := FileAccess.open(prefs, FileAccess.WRITE)
	if not _require(seeded != null, "isolated preference fixture"): return
	seeded.store_string('{"settings_schema_version":2,"master_enabled":true,"hot_improvements":true,"autonomous_cycles":false}')
	seeded.close()
	var prefs_sha := FileAccess.get_sha256(prefs)
	root.add_child(main)
	current_scene = main
	var health := ProjectSettings.globalize_path("user://updates/post-update-startup-fixture.ok")
	if not _require(not FileAccess.file_exists(health), "no premature marker"): return
	if not _require(await updater._publish_update_health_when_ready(main, health), "main and autonomy startup health"): return
	if not _require(FileAccess.get_file_as_string(health).begins_with("ok " + updater.current_version), "compatible marker payload"): return
	var autonomy := main.get_node("AutonomySettings") as AutonomySettingsManager
	if not _require(autonomy.coordinator.master_ticket() >= 0 and autonomy.coordinator.autonomous_hot_improvements and not autonomy.coordinator.autonomous_enabled, "persisted master and hot preference restored without starting a cycle"): return
	if not _require(FileAccess.get_sha256(prefs) == prefs_sha, "persisted preference bytes preserved"): return
	autonomy.startup_preferences_applied = false
	if not _require(not updater._post_update_startup_ready(main), "preferences not yet applied"): return
	autonomy.startup_preferences_applied = true
	main.set("installed_smoke_mode", true)
	if not _require(not updater._post_update_startup_ready(main), "fixture startup is not production readiness"): return
	main.set("installed_smoke_mode", false)
	DirAccess.remove_absolute(health)
	if not _require(not (await updater._publish_update_health_when_ready(main, health, "malformed")), "reject malformed nonce"): return
	if not _require(not FileAccess.file_exists(health), "no marker after malformed nonce"): return
	var nonce := "ab".repeat(32)
	if not _require(await updater._publish_update_health_when_ready(main, health, nonce), "bound startup receipt"): return
	var bound := "ok|%s|%s|%d" % [updater.current_version, nonce, OS.get_process_id()]
	if not _require(FileAccess.get_file_as_string(health) == bound, "version, nonce and pid receipt"): return
	DirAccess.remove_absolute(health)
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
	print("TRENVOQ_MAIN_UPDATE_GATE_OK 20 idle checks; production startup marker and bound receipt gates passed")
	main.queue_free()
	await process_frame
	quit(0)

func _legacy_windows_receipt_parser_cases(updater: AuroraUpdateManager) -> bool:
	var v := updater.current_version
	var nonce := "ab".repeat(32)
	var path := "C:/Users/Jane  Doe/AppData/AuroraFox/updates/health-%s.ok" % v
	var windows := path.replace("/", "\\").to_upper()
	var flag := "--aurora-update-health"
	var legacy := PackedStringArray([flag])
	legacy.append_array(windows.split(" ", false))
	var bound := PackedStringArray([flag, windows, "--aurora-update-version", v, "--aurora-update-nonce", nonce])
	var cases: Array = [
		[PackedStringArray([flag, path]), {"nonce": ""}],
		[PackedStringArray([flag, windows]), {"nonce": ""}],
		[legacy, {"nonce": ""}],
		[bound, {"nonce": nonce}],
		[PackedStringArray([flag, "D:" + path.substr(2)]), {}],
		[PackedStringArray([flag, path.replace("/updates/", "/bad/../updates/")]), {}],
		[PackedStringArray([flag, path, "--aurora-update-version", v]), {}],
		[PackedStringArray([flag, path, "--aurora-update-version", "0.0.0", "--aurora-update-nonce", nonce]), {}],
		[PackedStringArray([flag, path, "--aurora-update-version", v, "--aurora-update-nonce", "bad"]), {}],
		[legacy + PackedStringArray(["--aurora-update-version", v, "--aurora-update-nonce", nonce]), {}],
		[PackedStringArray([flag, path, "trailing"]), {}]
	]
	for pair in cases:
		if updater._decode_windows_update_receipt_args(pair[0], path) != pair[1]:
			return false
	return true
