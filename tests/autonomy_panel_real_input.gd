extends "res://tests/ui_real_input_smoke.gd"

class OfflineCoordinator extends AuroraAutonomousCoordinator:
	var synchronizations := 0

	func synchronize_all() -> Dictionary:
		synchronizations += 1
		await get_tree().process_frame
		return {"compatible": true}

func _check(value: bool, message: String) -> bool:
	return value or _fail(message, 31)

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var packed := load("res://main.tscn") as PackedScene
	var main := await _instantiate(packed, Vector2i(1280, 900))
	var panel := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var settings := main.get_node("AutonomySettings") as AutonomySettingsManager
	var coordinator := main.get_node("AutonomousCoordinator") as AuroraAutonomousCoordinator
	var curator := main.get_node("LearningCurator") as AuroraLearningCurator
	var candidates := main.get_node("CoreImprovementPipeline") as CoreImprovementPipeline
	if not await _open_settings_from_account(main):
		return
	if not await _real_click(panel.popup.find_child("SettingsNav_autonomy", true, false), "Autonomy"):
		return
	var names := [
		"Разрешить автоматическое развитие",
		"Пополнять базу проверенными знаниями",
		"Запускать автономные циклы анализа",
		"Применять только проверенные улучшения",
		"Создавать проверяемые кандидаты изменения ядра"
	]
	var keys := ["master_enabled", "autonomous_learning", "autonomous_cycles", "hot_improvements", "core_candidates"]
	for i in range(names.size()):
		var button := _button_by_text(panel.popup, names[i]) as CheckButton
		if not await _ensure_target_in_scroll(button, names[i]) or not await _real_click(button, names[i]):
			return
		if not _check(settings.get_settings().get(keys[i], false), "Autonomy choice failed to bind: " + keys[i]):
			return
	# No cycle is fired: its first timed tick is five minutes away.
	if not _check(coordinator.autonomous_enabled and coordinator.autonomous_research_enabled and coordinator.autonomous_hot_improvements and curator.enabled and candidates.autonomous_core_candidates and not candidates.auto_apply_dev_checkout and not coordinator._cycle_running, "Preferences failed to configure runtime"):
		return
	var saved := JSON.parse_string(FileAccess.get_file_as_string(AutonomySettingsManager.SETTINGS_PATH)) as Dictionary
	if not _check(bool(saved.get("master_enabled")) and bool(saved.get("autonomous_learning")) and bool(saved.get("core_candidates")), "Preferences were not stored"):
		return
	var master := _button_by_text(panel.popup, names[0]) as CheckButton
	if not await _ensure_target_in_scroll(master, names[0]) or not await _real_click(master, "Master Stop"):
		return
	if not _check(not coordinator.autonomous_enabled and not coordinator.autonomous_research_enabled and not coordinator.autonomous_hot_improvements and not curator.enabled and not candidates.autonomous_core_candidates and coordinator._timer.is_stopped(), "Master Stop left a runtime gate active"):
		return
	var readback := AutonomySettingsManager.new()
	readback._load()
	var reloaded: Dictionary = readback.get_settings()
	readback.free()
	if not _check(not bool(reloaded.get("master_enabled")) and bool(reloaded.get("autonomous_learning")), "Pause needs to survive restart without losing feature preferences"):
		return
	var center_button := panel.popup.find_child("SettingsManualImprovementToggle", true, false) as Button
	if not await _ensure_target_in_scroll(center_button, "Manual improvement fold") or not await _real_click(center_button, "Manual improvement fold"):
		return
	var center := main.get_node("SelfImprovementCenter") as SelfImprovementOverlay
	var host := panel.popup.find_child("SettingsManualImprovementDetails", true, false) as VBoxContainer
	await process_frame
	await process_frame
	if not _check(panel.popup.visible and host.visible and not center.popup.visible and center._content.get_parent() == host, "Manual improvement must stay inside settings"):
		return
	if not _assert_window_inside(panel.popup, Vector2i(1280, 900), "Settings with inline manual improvement"):
		return
	print("AUTONOMY_CENTER_GEOMETRY ", host.size)
	var run := center.tournament_button
	center.goal_input.text = ""
	if not await _ensure_target_in_scroll(run, "Empty manual goal gate") or not await _real_click(run, "Empty manual goal gate"):
		return
	if not _check(not center.busy and not coordinator._cycle_running and center.status_label.text.contains("Введите цель"), "Empty manual goal launched a cycle"):
		return
	center.goal_input.text = "Synthetic goal"
	if not await _ensure_target_in_scroll(run, "Manual run safety gate") or not await _real_click(run, "Manual run safety gate"):
		return
	if not _check(not center.busy and not coordinator._cycle_running and center.status_label.text.contains("Windows и Android"), "The Linux UI must say that the real tournament is unsupported"):
		return
	var offline := OfflineCoordinator.new()
	root.add_child(offline)
	var blocked := await offline.run_autonomous_cycle()
	if not _check(blocked.get("stage") == "master_stop" and offline.synchronizations == 0, "Disabled master entered an autonomous cycle"):
		return
	offline.set_master_authorized(true)
	var stop_then_enable := func():
		offline.set_master_authorized(false)
		offline.set_master_authorized(true)
	stop_then_enable.call_deferred()
	var interrupted := await offline.run_autonomous_cycle()
	if not _check(interrupted.get("stage") == "master_stop" and offline.synchronizations == 1 and not offline._cycle_running, "Off/On let the original generation continue"):
		return
	print("TRENVOQ_AUTONOMY_REAL_INPUT_OK preferences=true restart=true linux_gate=true master_generation=true no_jobs=true")
	quit(0)
