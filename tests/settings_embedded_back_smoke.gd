extends SceneTree

var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failed = true

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await process_frame
	var chat := main.get("chats") as ChatStore
	var chat_id := chat.create_chat("Test embedded settings")
	chat.add_message("user", "Тест главного чата")
	main.call("_render_active_chat")
	var input := main.get("input") as TextEdit
	input.text = "Черновик"
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var before_windows := DisplayServer.get_window_list()
	before_windows.sort()
	for viewport_width in [1280, 420]:
		root.size = Vector2i(viewport_width, 820 if viewport_width == 1280 else 420)
		await process_frame
		settings.show_settings("general")
		await create_timer(0.35).timeout
		var popup := settings.popup
		_expect(popup.visible and not popup.force_native and not popup.wrap_controls, "Settings must stay within main window")
		_expect(Rect2i(popup.position, popup.size) == Rect2i(root.get_visible_rect()), "Settings must cover the visible desktop")
		var now := DisplayServer.get_window_list()
		now.sort()
		_expect(now == before_windows, "Settings must not add native window")
		var nav := popup.find_child("SettingsNav_general", true, false) as Button
		_expect(nav != null and nav.icon != null and nav.custom_minimum_size.y == 31, "Compact navigation with icon is missing")
		var back := popup.find_child("SettingsDoneButton", true, false) as Button
		_expect(back != null and back.text.contains("Назад"), "Back control missing")
		if back != null:
			back.pressed.emit()
		await create_timer(0.35).timeout
		_expect(not popup.visible and chat.active_chat_id == chat_id and input.text == "Черновик", "Back must preserve current chat and draft")
		if failed:
			break
	print("TRENVOQ_SETTINGS_EMBEDDED_", "FAIL" if failed else "PASS", " rendered=false")
	quit(1 if failed else 0)
