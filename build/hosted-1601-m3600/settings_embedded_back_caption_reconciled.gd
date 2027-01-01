extends SceneTree

# External qualification fixture: preserve original Settings assertions, respect the approved custom caption.
const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

func _frames() -> void:
	for frame in 6:
		await process_frame

var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failed = true

func _run() -> void:
	root.gui_embed_subwindows = true
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1280, 820)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await _frames()
	var native := Chrome.uses_native_client_layout(OS.get_name())
	var opt_in := OS.get_environment("TQ_TEST_CAPTION") == "1"
	var row := main.find_child("TrenvoqTitleRow", true, false) as Control
	_expect(row != null and row.has_meta(&"trenvoq_chrome_installed") == native, "Default platform caption initialization mismatch")
	if opt_in and not native:
		_expect(Chrome.install(main), "Opt-in caption install failed")
	await _frames()
	var expect_caption := native or opt_in
	var chat := main.get("chats") as ChatStore
	var chat_id := chat.create_chat("Test embedded settings")
	chat.add_message("user", "Тест главного чата")
	main.call("_render_active_chat")
	var input := main.get("input") as TextEdit
	input.text = "Черновик"
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var before_windows := DisplayServer.get_window_list()
	before_windows.sort()
	_expect(root.min_size == Vector2i(560, 460), "Supported minimum window changed")
	for dimensions: Vector2i in [Vector2i(1280, 820), Vector2i(1050, 620), Vector2i(560, 460)]:
		var viewport_width := dimensions.x
		root.size = dimensions
		await _frames()
		_expect(Vector2i(root.get_visible_rect().size) == dimensions, "Test must use actual logical size %s" % dimensions)
		settings.show_settings("general")
		await _frames()
		var popup := settings.popup
		_expect(popup.visible and not popup.force_native and not popup.wrap_controls, "Settings must stay within main window")
		var viewport := Rect2i(root.get_visible_rect())
		var panel := Rect2i(popup.position, popup.size)
		var bar := settings.get_meta(&"preview_caption_bar", null) as Control if settings.has_meta(&"preview_caption_bar") else null
		_expect(is_instance_valid(bar) == expect_caption, "Settings must join actual caption precisely on the custom route")
		if is_instance_valid(bar):
			var caption := bar.get_global_rect()
			_expect(bar.is_visible_in_tree() and root.get_visible_rect().encloses(caption) and caption.size.y >= 30.0 and caption.position.y <= 10.0, "Caption must be real and visible at top")
			_expect(panel.position.x == viewport.position.x and panel.end.x == viewport.end.x and panel.end.y == viewport.end.y and panel.position.y == ceili(caption.end.y), "Settings must cover viewport below caption without gap or overlap")
			_expect(not Rect2(panel).intersects(caption), "Settings obstructs caption")
		else:
			_expect(panel == viewport, "Ordinary Settings must cover the visible desktop")
		print("TRENVOQ_SETTINGS_CAPTION_GEOMETRY size=", dimensions, " caption=", expect_caption, " viewport=", viewport, " popup=", panel)
		var now := DisplayServer.get_window_list()
		now.sort()
		_expect(now == before_windows, "Settings must not add native window")
		var nav := popup.find_child("SettingsNav_general", true, false) as Button
		_expect(nav != null and nav.icon != null and nav.custom_minimum_size.y == 36 and nav.get_theme_constant("icon_max_width") == 25, "Compact navigation with icon is missing")
		var developer := popup.find_child("SettingsNav_developer", true, false) as Button
		var spacer := popup.find_child("SettingsDeveloperSpacer", true, false) as Control
		_expect(developer != null and developer.icon != null and developer.icon.resource_path.ends_with("icon_developer_code.svg"), "The Developer icon must use the code glyph")
		if viewport_width >= 1280:
			_expect(developer != null and spacer != null and spacer.size.y > 32.0, "Developer entry did not settle at the bottom")
		var voice_tab := popup.find_child("SettingsNav_voice", true, false) as Button
		if nav != null and voice_tab != null:
			var idle := voice_tab.get_theme_stylebox("normal") as StyleBoxFlat
			var hover := voice_tab.get_theme_stylebox("hover") as StyleBoxFlat
			var current := nav.get_theme_stylebox("normal") as StyleBoxFlat
			_expect(idle.bg_color.a == 0.0 and hover.bg_color == idle.bg_color and idle.border_width_left == 0, "Unselected row must have no hover frame")
			_expect(current.bg_color.a > 0.0 and current.bg_color.a < 1.0 and current.border_width_left == 0, "Selected row must have only a translucent tint")
		var back := popup.find_child("SettingsDoneButton", true, false) as Button
		_expect(back != null and back.text.is_empty() and back.accessibility_name == "Вернуться в приложение" and back.tooltip_text.begins_with("Вернуться в приложение") and back.icon != null and back.icon.resource_path.ends_with("/back.png") and back.size.x >= 44 and back.size.y >= 44, "Back control missing")
		var field := popup.find_child("SettingsSearch", true, false) as LineEdit
		_expect(field != null and field.get_theme_font("font").get_font_name().begins_with("Sofia Sans Condensed"), "The Settings controls must use Sofia Sans Condensed")
		_expect(not input.get_theme_font("font").get_font_name().begins_with("Sofia Sans Condensed"), "Settings type leaked into the chat")
		var general := popup.find_child("SettingsPage_general", true, false)
		var heading_font := ""
		var note_font := ""
		for node in general.find_children("*", "Label", true, false):
			var label := node as Label
			if label.text.begins_with("Локальный ИИ") and label.get_theme_font("font").get_font_name().begins_with("Exo 2"):
				heading_font = label.get_theme_font("font").get_font_name()
			if label.text.begins_with("Текущая версия:"):
				note_font = label.get_theme_font("font").get_font_name()
		_expect(heading_font.begins_with("Exo 2"), "The settings card heading must use Exo 2")
		_expect(note_font.begins_with("Jura"), "The settings note must use Jura")
		var title := popup.find_child("SettingsTitle", true, false) as Label
		var version := popup.find_child("SettingsProductVersion", true, false) as Label
		_expect(version != null and version.text.begins_with("TRENVOQ AI ") and not version.text.contains("Godot"), "Desktop settings should show only product version")
		if title != null and viewport_width >= 1280:
			_expect(absf(title.get_global_rect().get_center().x - float(popup.size.x) / 2.0) <= 1.0, "Settings title is not centered")
		_expect(title != null and (back == null or back.get_global_rect().end.x <= title.get_global_rect().position.x), "Back overlaps the Settings title")

		if back != null:
			back.pressed.emit()
		await _frames()
		_expect(not popup.visible and chat.active_chat_id == chat_id and input.text == "Черновик", "Back must preserve current chat and draft")
		if failed:
			break
	print("TRENVOQ_SETTINGS_EMBEDDED_", "FAIL" if failed else "PASS", " rendered=false")
	quit(1 if failed else 0)
