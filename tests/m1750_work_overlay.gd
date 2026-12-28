extends SceneTree

class AIFixture extends AIClient:
	var available := true
	func _ready() -> void: pass
	func is_available() -> bool: return available

class AgentFixture extends AgentCore:
	var calls := 0
	var held := true
	var answer := "Готовый результат"
	func _ready() -> void: pass
	func run_task(_task: String, _conversation_context: Array = [], _guard: Callable = Callable()) -> String:
		calls += 1
		while held: await get_tree().process_frame
		return answer

class Host extends Node:
	var ai := AIFixture.new()
	var agent := AgentFixture.new()
	var enabled := true
	func get_settings() -> Dictionary: return {"master_enabled": enabled}

var failures := 0
var checks := 0
func _init() -> void: run.call_deferred()
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures += 1
	print(("PASS " if value else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame

func run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280,900)
	var host := Host.new()
	var manager := AuroraWorkManager.new()
	manager.name = "WorkManager"
	host.add_child(manager)
	var overlay := AuroraWorkOverlay.new()
	host.add_child(overlay)
	host.add_child(host.ai)
	host.add_child(host.agent)
	root.add_child(host)
	await settle()
	overlay.show_work()
	await settle()
	var first := manager.store.active_project_id
	var second := str(manager.store.create_project("Второй проект", "").get("id", ""))
	manager.store.set_active(first)
	overlay._refresh_projects()
	check(not overlay.run_button.disabled, "available project enabled")
	overlay.prompt_edit.text = "Одна задача"
	overlay.run_button.pressed.emit()
	await settle()
	check(host.agent.calls == 1 and manager.running, "first press actually starts")
	check(overlay.run_button.disabled, "busy button disabled")
	overlay.popup.hide()
	overlay.show_work()
	check(overlay.run_button.disabled, "reopen remains disabled")
	overlay.run_button.pressed.emit()
	check(host.agent.calls == 1, "repeated press not dispatched")
	for i in range(overlay.project_select.item_count):
		if str(overlay.project_select.get_item_metadata(i)) == second:
			overlay.project_select.select(i)
			overlay.project_select.item_selected.emit(i)
			break
	check(overlay.run_button.disabled, "other project disabled while running")
	check(not overlay.submit_composer_text("Не запускать"), "composer refuses while running")
	check(host.agent.calls == 1, "only one generation")
	host.ai.available = false
	host.agent.held = false
	await settle()
	check(not manager.running, "task settled")
	check(overlay.run_button.disabled, "unavailable after await stays disabled")
	check(overlay.result_edit.text.is_empty(), "other project receives no result")
	host.ai.available = true
	manager.store.set_active(first)
	overlay._refresh_projects()
	check(overlay.progress_bar.value == 100 and overlay.status_label.text.begins_with("Готово"), "success localized and complete")
	host.enabled = false
	overlay._refresh_projects()
	check(overlay.run_button.disabled and "стоп" in overlay.status_label.text.to_lower(), "master stop disables with reason")
	var old_calls := host.agent.calls
	overlay.prompt_edit.text = "Остановлено"
	overlay.run_button.pressed.emit()
	check(host.agent.calls == old_calls, "master stop prevents generation")
	host.enabled = true
	overlay._refresh_projects()
	host.agent.answer = "Ошибка модели: тест"
	overlay.prompt_edit.text = "Ошибка"
	overlay.run_button.pressed.emit()
	await settle()
	check(overlay.progress_bar.value == 35, "failure preserves actual 35 percent")
	check(("ошибка" in overlay.status_label.text.to_lower() or overlay.status_label.text == "Не удалось выполнить задачу."), "failure status Russian")
	overlay.popup.hide()
	overlay.show_work()
	check(overlay.progress_bar.value == 35 and ("ошибка" in overlay.status_label.text.to_lower() or overlay.status_label.text == "Не удалось выполнить задачу."), "failure reopen Russian and percent")
	check(manager.store.project_persistence_confirmed(first), "completed and failed task readback confirmed")
	var saved_path := manager.store.store_path
	var exact := FileAccess.get_file_as_string(saved_path)
	var altered: Dictionary = JSON.parse_string(exact)
	for project in altered.projects:
		if project.id == first:
			project.tasks[0].progress = 36
	var f := FileAccess.open(saved_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(altered))
	f.close()
	check(not manager.store.project_persistence_confirmed(first), "actual tamper in progress refused")
	var completed: Dictionary = manager.store.get_project(first).tasks[1]
	overlay._on_task_finished(first, str(completed.id), str(completed.artifact_path))
	check(not overlay.progress_bar.visible and "не подтверждено" in overlay.status_label.text, "unconfirmed completion hides percent and success")
	f = FileAccess.open(saved_path, FileAccess.WRITE)
	f.store_string(exact)
	f.close()
	check(manager.store.project_persistence_confirmed(first), "exact restored readback confirmed")
	manager.store.store_path = "user://work"
	old_calls = host.agent.calls
	check(not overlay.submit_composer_text("Не сохранять"), "failed save does not report accepted")
	check(host.agent.calls == old_calls, "failed save no call")
	manager.store.store_path = saved_path
	host.queue_free()
	await settle()
	print("RESULT %d/%d" % [checks-failures, checks])
	quit(0 if failures == 0 else 1)
