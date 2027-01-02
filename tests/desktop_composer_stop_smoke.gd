extends SceneTree

class DelayedWork extends AuroraWorkManager:
	func _infer_inline_text(_ai: AIClient, _prompt: String) -> Dictionary:
		await get_tree().process_frame
		await get_tree().process_frame
		return {"ok": true, "content": "НЕ ДОПИСЫВАТЬ"}

class DelayedWeb extends PublicWebManager:
	func process_user_message_tracked(_text: String, _on_destination: Callable) -> Dictionary:
		await get_tree().process_frame
		await get_tree().process_frame
		return {"handled": false}

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, text: String) -> bool:
	if not ok:
		push_error(text)
		quit(1)
	return ok

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	var original := main.get_node("WorkManager")
	main.remove_child(original)
	original.free()
	var work := DelayedWork.new()
	work.name = "WorkManager"
	main.add_child(work)
	var web := DelayedWeb.new()
	var previous_web := main.get("public_web") as Node
	main.set("public_web", web)
	previous_web.free()
	root.add_child(main)
	for frame in 4:
		await process_frame
	if not OS.get_environment("TRENVOQ_TITLEBAR_CAPTURE_DIR").is_empty():
		if not _check(preload("res://scripts/trenvoq_window_chrome_preview.gd").install(main), "could not open desktop chrome preview"): return
		await process_frame
		await process_frame
	var action := main.find_child("ComposerActionButton", true, false) as Button
	if not _check(action != null and main.find_children("ComposerActionButton", "Button", true, false).size() == 1, "one actual action button"): return
	var input := main.find_child("MessageInput", true, false) as TextEdit
	var new_chat := main.find_child("NewChatButton", true, false) as Button
	var chats := main.get("chats") as ChatStore
	new_chat.pressed.emit()
	main.find_child("WelcomeChatButton", true, false).pressed.emit()
	if not _check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "voice", "idle must show voice only"): return
	input.text = "Проверка отмены обычного запроса"
	input.text_changed.emit()
	if not _check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "send", "draft must show send"): return
	action.pressed.emit()
	if not _check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "stop", "request must show only Stop in the shared slot"): return
	var capture := OS.get_environment("TRENVOQ_TITLEBAR_CAPTURE_DIR")
	if not capture.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(capture.path_join("TRENVOQ-остановка-ответа.png")) == OK, "Could not capture visible Stop"): return
	action.pressed.emit()
	if not _check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "stop" and action.disabled, "pending cancellation must be visible without repeated presses"): return
	for frame in 8:
		await process_frame
	if not _check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "voice" and chats.get_active_chat().get("messages", []).size() == 1,
		"ordinary cancel must restore voice and discard late answer"): return
	new_chat.pressed.emit()
	main.find_child("WelcomeWorkButton", true, false).pressed.emit()
	var folder := ProjectSettings.globalize_path("user://work-stop-fixture")
	DirAccess.make_dir_recursive_absolute(folder)
	main.call("_set_inline_work_folder", chats.active_chat_id, folder)
	main.get_node("AutonomySettings").set_master_enabled(true)
	input.text = "Не сохраняй результат после отмены"
	input.text_changed.emit()
	action.pressed.emit()
	if not _check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "stop", "Work must show only the same Stop"): return
	action.pressed.emit()
	for frame in 8:
		await process_frame
	var rows: Array = chats.get_active_chat().get("messages", [])
	var project := work.store.all_projects()[0] as Dictionary
	var task := project.get("tasks", [])[0] as Dictionary
	if not _check(not work.running and rows.size() == 2 and rows[1].get("content") == "Задача отменена"
		and task.get("status") == AuroraWorkStore.STATE_CANCELLED and str(task.get("artifact_path", "")).is_empty()
		and DirAccess.get_files_at(folder).is_empty() and action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "voice",
		"Work must be cancelled, not paused or exported; normal slot must return"): return
	print("TRENVOQ_DESKTOP_COMPOSER_STOP_PASS")
	quit()
