extends SceneTree

var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, explanation: String) -> void:
	if not ok:
		failed = true
		push_error(explanation)

func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1440,900)
	root.content_scale_size = root.size
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await _frames()
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	for dims: Vector2i in [Vector2i(1440,900),Vector2i(960,640),Vector2i(600,460),Vector2i(560,460)]:
		root.size = dims
		root.content_scale_size = dims
		main.call("_on_viewport_resized")
		await _frames()
		for key: String in ["general","voice","files","autonomy","tools","updates","account","developer"]:
			settings.show_settings(key)
			await _frames()
			var page := settings.page_stack.get_current_tab_control() as ScrollContainer
			var bounds := Rect2(Vector2.ZERO, Vector2(settings.popup.size))
			var page_rect := page.get_global_rect()
			var content := page.get_child(0) as Control
			_check(bounds.grow(0.5).encloses(page_rect), "%s %s settings page clipped: %s vs %s" % [dims,key,page_rect,bounds])
			_check(content.get_global_rect().end.x <= page_rect.end.x + 1.0 or page.get_h_scroll_bar().visible, "%s %s unreachable content" % [dims,key])
			if dims.x >= 960 and key == "files":
				for node in page.find_children("*", "Button", true, false):
					var btn := node as Button
					if btn.is_visible_in_tree() and btn.get_parent() is HFlowContainer and not btn.text.is_empty():
						_check(btn.size.y <= 60 and btn.size.x >= 50, "Wide file action stretched: %s %s" % [btn.text, btn.size])
			if dims.x < 500:
				for btn in settings.nav_buttons:
					_check(btn.icon == null, "Compact navigation must reserve width for titles")
					var font := btn.get_theme_font(&"font")
					var font_size := btn.get_theme_font_size(&"font_size")
					var style := btn.get_theme_stylebox(&"normal")
					var text_width := btn.size.x - style.get_margin(SIDE_LEFT) - style.get_margin(SIDE_RIGHT)
					for word in btn.text.split(" ", false):
						_check(font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= text_width + 1.0, "Compact navigation word would break: " + word)
			else:
				for btn in settings.nav_buttons:
					_check(btn.icon != null, "Wide navigation icons must stay visible")
		settings.popup.hide()
		await _frames()
		main.call("_set_status", "Ошибка тестовой операции", false, true)
		await _frames()
		var status := main.find_child("MainStatus",true,false) as Label
		var compact := main.find_child("TrenvoqCompactStatus",true,false) as Label
		_check(compact != null, "Missing compact status")
		if compact != null:
			var active := compact if dims.x < 600 else status
			_check(active.is_visible_in_tree() and active.text == "Ошибка тестовой операции" and active.get_theme_color(&"font_color")==status.get_theme_color(&"font_color"), "Status error lost at %s" % [dims])
			_check(compact.is_visible_in_tree() != status.is_visible_in_tree(), "Status must have one visible representation")
	# Search for named controls, including a folded but supported setting.
	root.size = Vector2i(1050,620)
	root.content_scale_size = root.size
	main.call("_on_viewport_resized")
	await _frames()
	settings.show_settings("general")
	await _frames()
	var field := settings.popup.find_child("SettingsSearch",true,false) as LineEdit
	var results := settings.popup.find_child("SettingsSearchResults",true,false) as VBoxContainer
	for q: String in ["Громкость","Скорость речи","Перенаправлений","Ссылок в одном сообщении"]:
		field.text = q
		field.text_changed.emit(q)
		await _frames()
		var hit: Button = null
		for n in results.get_children():
			if n is Button and n.text == q: hit = n
		_check(hit != null, "Missing exact settings search item: " + q)
		if hit != null and q == "Перенаправлений":
			hit.pressed.emit()
			await _frames()
			var scroller := settings.page_stack.get_current_tab_control() as ScrollContainer
			var toggle := scroller.find_child("SettingsWebLimitsToggle",true,false) as Button
			var marker := scroller.find_child("SettingsSearchHighlight",true,false) as Control
			_check(toggle != null and toggle.button_pressed, "Folded search hit did not expand")
			_check(marker != null and marker.get_parent().get_meta(&"settings_search_caption", "") == q and scroller.get_global_rect().intersects(marker.get_global_rect()), "Search hit not highlighted in visible settings page")
	if not failed: print("TRENVOQ_1514_OWNER_UI_REGRESSION_OK")
	quit(1 if failed else 0)
