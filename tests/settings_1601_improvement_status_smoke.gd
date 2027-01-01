extends SceneTree
func _initialize() -> void: _run.call_deferred()
func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(560,460)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	root.content_scale_size = Vector2i.ZERO
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("autonomy")
	await process_frame
	settings._open_self_improvement()
	await process_frame
	await process_frame
	var center := main.get_node("SelfImprovementCenter") as SelfImprovementOverlay
	var host := settings.popup.find_child("SettingsManualImprovementDetails", true, false) as VBoxContainer
	var fold := settings.popup.find_child("SettingsManualImprovementToggle", true, false) as Button
	assert(settings.popup.visible and host.visible and center._content.get_parent() == host and not center.popup.visible)
	assert(not center._standalone_header.visible and center.tournament_button.custom_minimum_size == Vector2(24, 24) and center.tournament_button.text.is_empty())
	var auto_button := settings.popup.find_child("SettingsAutonomyRunNow", true, false) as Button
	var auto_status := settings.popup.find_child("SettingsAutomaticImprovementStatus", true, false) as Label
	var coordinator := main.get_node("AutonomousCoordinator") as AuroraAutonomousCoordinator
	center.goal_input.text = ""
	center.tournament_button.pressed.emit()
	await process_frame
	assert(not center.busy and not coordinator._cycle_running and center.status_label.text == "Введите цель улучшения.")
	auto_button.pressed.emit()
	await process_frame
	assert(not center.busy and not coordinator._cycle_running and auto_status.text.contains("Windows и Android"))
	coordinator._cycle_running = true
	auto_button.pressed.emit()
	await process_frame
	assert(not center.busy and coordinator._cycle_running and auto_status.text == "Проверка уже выполняется.")
	coordinator._cycle_running = false
	center.goal_input.text = "Синтетическая цель"
	center.tournament_button.pressed.emit()
	await process_frame
	assert(not center.busy and not coordinator._cycle_running and center.status_label.text.contains("Windows и Android"))
	center._on_improvement_stage("import", {"synthetic": "AuroraFox runtime"})
	assert(center.status_label.text.contains("TRENVOQ AI") and not center.status_label.text.contains("AuroraFox") and center.status_label.tooltip_text.is_empty())
	center._on_improvement_stage("unknown_stage", {})
	assert(not center.status_label.text.contains("unknown_stage"))
	center._render_tournament({"ok":true,"staged":true, "population_size":3, "verified_count":1})
	assert(center.status_label.text.contains("Подготовлено, не применено."))
	center._render_tournament({"ok":true,"staged":true,"mutation_applied":false,"activation":{"ok":false}})
	assert(center.status_label.text.contains("ошибка активации"))
	center._render_tournament({"ok":true,"mutation_applied":true})
	assert(center.status_label.text.contains("Применено."))
	center._render_tournament({"ok":false,"error":"синтетический отказ"})
	assert(center.status_label.text.contains("не применено"))
	fold.button_pressed = false
	await process_frame
	await process_frame
	assert(settings.popup.visible and not host.visible and not center.popup.visible and settings.page_stack.get_current_tab_control().name == "SettingsPage_autonomy")
	fold.button_pressed = true
	await process_frame
	assert(host.visible and center._content.get_parent() == host and center.goal_input.text == "Синтетическая цель")
	fold.button_pressed = false
	await process_frame
	print("TRENVOQ_1601_IMPROVEMENT_STATUS_PASS")
	quit(0)
