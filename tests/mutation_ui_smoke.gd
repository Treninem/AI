extends SceneTree

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var center := main.get_node("SelfImprovementCenter") as SelfImprovementOverlay
	var improver := main.get("improver") as SelfImprover
	var indicator := main.find_child("DesktopSidebarMutationButton", true, false) as Button
	var rail := main.find_child("DesktopRailMutationButton", true, false) as Button
	assert(indicator != null and rail != null)
	assert(not indicator.visible and not rail.visible)
	# Synthetic UI state only; no model, external calls or mutation execution.
	improver._mutation_active = true
	improver._mutation_goal = "Синтетическая цель"
	improver.mutation_control_changed.emit(improver.mutation_status())
	assert(indicator.visible and rail.visible)
	indicator.pressed.emit()
	await process_frame
	await process_frame
	assert(settings.popup.visible and not center.popup.visible)
	assert(center._content.get_parent() == settings._improvement_host)
	assert(center._mutation_play.text == "Пуск" and center._mutation_play.icon != null)
	assert(center._mutation_pause.text == "Пауза" and center._mutation_pause.icon != null)
	assert(center._mutation_stop.text == "Стоп" and center._mutation_stop.icon != null)
	assert(center._mutation_play.disabled and not center._mutation_pause.disabled)
	center._mutation_pause.pressed.emit()
	assert(improver.mutation_status().mode == "paused" and not center._mutation_play.disabled)
	center._mutation_play.pressed.emit()
	assert(improver.mutation_status().mode == "running")
	center._mutation_stop.pressed.emit()
	assert(improver.mutation_status().mode == "stopped" and center._mutation_play.disabled)
	assert(indicator.visible and center._mutation_status_label.text.contains("Остановка"))
	improver._mutation_active = false
	improver.mutation_control_changed.emit(improver.mutation_status())
	assert(not indicator.visible and not rail.visible)
	assert(not center._mutation_play.disabled and center._mutation_stop.disabled)
	var pipeline := main.get_node("CoreImprovementPipeline") as CoreImprovementPipeline
	improver.resume_mutations()
	pipeline.resume_mutations()
	pipeline._running = true
	pipeline._mutation_goal = "Проверка ядра"
	pipeline.mutation_control_changed.emit(pipeline.mutation_status())
	assert(indicator.visible and rail.visible)
	assert(center._mutation_status_label.text.contains("Ядро:") and center._mutation_status_label.text.contains("Проверка ядра"))
	center._mutation_pause.pressed.emit()
	assert(pipeline.mutation_status().mode == "paused" and not center._mutation_play.disabled)
	center._mutation_play.pressed.emit()
	assert(pipeline.mutation_status().mode == "running")
	center._mutation_stop.pressed.emit()
	assert(pipeline.mutation_status().mode == "stopped" and center._mutation_play.disabled)
	assert(indicator.visible)
	pipeline.end_external_mutation()
	assert(not indicator.visible and not rail.visible)
	print("MUTATION_UI_SMOKE_OK")
	quit()
