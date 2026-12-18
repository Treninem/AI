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
	root.size = Vector2i(1050, 620)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await process_frame
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("general")
	await create_timer(0.35).timeout
	var capture_directory := OS.get_environment("TRENVOQ_SETTINGS_CAPTURE_DIR")
	var rendered := not capture_directory.is_empty() and DisplayServer.get_name() != "headless"
	if rendered:
		await RenderingServer.frame_post_draw
		_expect(root.get_texture().get_image().save_png(capture_directory.path_join("TRENVOQ-настройки.png")) == OK, "Could not capture settings")
	var field := settings.popup.find_child("SettingsSearch", true, false) as LineEdit
	var results := settings.popup.find_child("SettingsSearchResults", true, false) as VBoxContainer
	if field == null or results == null:
		quit(1)
		return
	field.text_changed.emit("п")
	_expect(not results.find_children("SettingsSearchResult", "Button", false, false).is_empty(), "A single letter must match immediately")
	field.text_changed.emit("помощник оллама")
	_expect(results.get_child_count() == 1, "Exact Ollama title should produce one match")
	_expect(settings.page_stack.current_tab == int(settings.nav_indices.general), "Typing navigated without choosing")
	var hit := results.get_child(0) as Button
	_expect(hit != null and hit.text == "Помощник Ollama", "Incorrect deep match")
	if failed:
		quit(1)
		return
	hit.pressed.emit()
	await process_frame
	await process_frame
	await process_frame
	await process_frame
	var scroll := settings.page_stack.get_current_tab_control() as ScrollContainer
	var marker := scroll.find_child("SettingsSearchHighlight", true, false) as Control
	_expect(scroll.name == "SettingsPage_developer" and scroll.scroll_vertical > 0, "Did not scroll to the original page")
	_expect(marker != null and marker.get_parent().get_meta(&"settings_search_caption", "") == "Помощник Ollama", "Did not highlight original target")
	_expect(marker != null and scroll.get_global_rect().intersects(marker.get_global_rect()), "Highlighted target is outside visible scroll area")
	if rendered:
		await RenderingServer.frame_post_draw
		_expect(root.get_texture().get_image().save_png(capture_directory.path_join("TRENVOQ-поиск-Ollama.png")) == OK, "Could not capture highlighted result")
	await create_timer(1.0).timeout
	_expect(scroll.find_child("SettingsSearchHighlight", true, false) == null, "Highlight must fade and clear")
	field.text_changed.emit("несуществующий запрос 777")
	_expect(results.get_child_count() == 1 and results.get_child(0) is Label and (results.get_child(0) as Label).text == "Ничего не найдено", "No-match text wrong")
	print("TRENVOQ_SETTINGS_SEARCH_", "FAIL" if failed else "PASS", " rendered=", rendered)
	quit(1 if failed else 0)
