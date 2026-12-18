extends SceneTree

var failed := false

func _init() -> void:
	_run.call_deferred()

func _check(ok: bool, why: String) -> void:
	if not ok:
		failed = true
		push_error(why)

func _capture(name: String) -> void:
	var dir := OS.get_environment("TRENVOQ_TITLEBAR_CAPTURE_DIR")
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		_check(root.get_texture().get_image().save_png(dir.path_join(name)) == OK, "failed to capture " + name)

func _run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1050, 620)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await process_frame
	if not OS.get_environment("TRENVOQ_TITLEBAR_CAPTURE_DIR").is_empty():
		_check(preload("res://scripts/trenvoq_window_chrome_preview.gd").install(main), "could not open desktop chrome preview")
		await process_frame
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Test only")
	var original := "Первое сообщение\nс переносом"
	chats.add_message("user", original)
	chats.add_message("assistant", "Ответ для теста")
	main.call("_render_active_chat")
	await process_frame
	await process_frame
	var copy := main.find_child("UserCopyMessage", true, false) as Button
	var edit := main.find_child("UserEditMessage", true, false) as Button
	var stamp := main.find_child("UserMessageSentAt", true, false) as Label
	var footer := main.find_child("TrenvoqUserTools", true, false) as Control
	var card: Control
	for node in main.find_children("MessageCard", "", true, false):
		if node.get_meta(&"author_is_user", false):
			card = node
	var assistant_copy := main.find_child("AssistantCopyAnswer", true, false) as Button
	if copy == null or edit == null or stamp == null or footer == null or card == null or assistant_copy == null:
		push_error("Missing desktop row or test card")
		quit(1)
		return
	_check(footer.modulate.a == 0.0 and edit.mouse_filter == Control.MOUSE_FILTER_IGNORE, "idle reveals footer or blocks pointer")
	await _capture("TRENVOQ-сообщение-без-наведения.png")
	var y_before := card.get_global_rect().end.y
	main.call("_update_desktop_message_hover", card.get_global_rect().get_center())
	_check(footer.modulate.a == 1.0 and not stamp.text.is_empty() and edit.mouse_filter == Control.MOUSE_FILTER_STOP, "hover does not show date and both actions")
	_check(absf(edit.get_global_rect().get_center().x - copy.get_global_rect().get_center().x - 28.0) <= 1.0, "button spacing differs from owner reference")
	_check(copy.custom_minimum_size == assistant_copy.custom_minimum_size and edit.custom_minimum_size == assistant_copy.custom_minimum_size, "preview changed common action dimensions")
	_check(absf(edit.get_global_rect().get_center().y - y_before - 21.0) <= 1.0, "footer height differs from owner reference")
	main.call("_update_desktop_message_hover", edit.get_global_rect().get_center())
	_check(footer.modulate.a == 1.0, "footer hides when user moves pointer from bubble to pencil")
	await _capture("TRENVOQ-сообщение-при-наведении.png")
	var draft := main.get("input") as TextEdit
	draft.text = "Несохранённый черновик"
	edit.pressed.emit()
	_check(draft.text == "Несохранённый черновик", "edit overwrote a draft")
	draft.clear()
	var orig_rows := (chats.get_active_chat().get("messages", []) as Array).duplicate(true)
	edit.pressed.emit()
	_check(draft.text == original and draft.has_focus(), "edit did not put the original text in the composer")
	_check(chats.get_active_chat().get("messages", []) == orig_rows, "edit changed chat history or submitted a new message")
	main.call("_update_desktop_message_hover", Vector2(-1, -1))
	_check(footer.modulate.a == 0.0 and is_equal_approx(card.get_global_rect().end.y, y_before), "idle state did not hide cleanly or chat shifted")
	if not failed:
		print("TRENVOQ_USER_HOVER_ACTIONS_PASS")
	quit(1 if failed else 0)
