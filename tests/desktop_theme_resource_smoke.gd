extends SceneTree

const DESKTOP_THEME: Theme = preload("res://ui/themes/AuroraFoxTheme.tres")

func _init() -> void:
	call_deferred("_run")

func _expect(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
	return condition

func _run() -> void:
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	for _frame in range(10):
		await process_frame
	var chat := main.find_child("NewChatButton", true, false) as Button
	var knowledge := main.find_child("KnowledgeBasePopup", true, false) as Window
	var settings := main.find_child("SettingsPopup", true, false) as Window
	var passed := _expect(chat != null and knowledge != null and settings != null,
		"Could not find production app controls")
	if not passed:
		quit(1)
		return

	# The owner-approved sidebar has no permanent outline on the New Chat button.
	# Its current states are applied by the desktop layout after the general theme.
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		var preset := chat.get_theme_stylebox(state) as StyleBoxFlat
		var active: bool = state in [&"hover", &"pressed", &"focus"]
		passed = _expect(preset != null and preset.draw_center == active
			and preset.get_border_width_min() == 0
			and preset.get_content_margin(SIDE_LEFT) == 9.0
			and preset.get_content_margin(SIDE_RIGHT) == 9.0
			and (not active or preset.bg_color.is_equal_approx(Color("#211031"))),
			"New Chat lost the borderless compact style: %s" % state) and passed
	var knowledge_panel := knowledge.get_node_or_null("KnowledgeWindowBackground") as Panel
	var shared := DESKTOP_THEME.get_stylebox(&"panel", &"PopupPanel") as StyleBoxFlat
	var background := knowledge_panel.get_theme_stylebox(&"panel") as StyleBoxFlat if knowledge_panel != null else null
	passed = _expect(background != null and background != shared
		and background.bg_color.is_equal_approx(shared.bg_color)
		and background.border_color.is_equal_approx(shared.border_color)
		and background.corner_radius_top_left == 0 and background.corner_radius_bottom_right == 0
		and background.shadow_size == 0 and shared.corner_radius_top_left > 0,
		"Production window must derive its square background from the editable preset") and passed

	var checks := settings.find_children("*", "CheckButton", true, false)
	passed = _expect(checks.size() == 12, "Expected all twelve production Settings switches") and passed
	for node in checks:
		var toggle := node as CheckButton
		var focus := toggle.get_theme_stylebox(&"focus") as StyleBoxFlat
		var expected_fills := {"normal": Color.TRANSPARENT, "hover": Color("#a76af518"),
			"pressed": Color("#a76af524"), "hover_pressed": Color("#a76af534"), "disabled": Color.TRANSPARENT}
		passed = _expect(not toggle.clip_text and toggle.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART
			and toggle.tooltip_text == toggle.text and toggle.custom_minimum_size.y == 25.0,
			"Settings switch label/compact contract: %s" % toggle.text) and passed
		# The shipped Settings navigation uses a translucent violet focus and a
		# one-pixel accent ring, not the pre-compact opaque focus fill.
		passed = _expect(focus != null and focus.bg_color.is_equal_approx(Color("#a76af518"))
			and focus.border_color.is_equal_approx(Color("#a98aff")) and focus.get_border_width_min() == 1
			and focus.shadow_size == 0 and focus.corner_radius_top_left == 7,
			"Settings switch keyboard focus: %s" % toggle.text) and passed
		for state in expected_fills:
			var style := toggle.get_theme_stylebox(state) as StyleBoxFlat
			passed = _expect(style != null and style.bg_color.is_equal_approx(expected_fills[state])
				and style.get_border_width_min() == 0 and style.shadow_size == 0
				and style.corner_radius_top_left == 7 and style.get_content_margin(SIDE_LEFT) == 7
				and style.get_content_margin(SIDE_RIGHT) == 4 and style.get_content_margin(SIDE_TOP) == 2
				and style.get_content_margin(SIDE_BOTTOM) == 2
				and style != DESKTOP_THEME.get_stylebox(state, &"Button"),
				"Settings switch %s state: %s" % [state, toggle.text]) and passed

	main.queue_free()
	await process_frame
	if passed:
		print("DESKTOP_THEME_RESOURCE_SMOKE_OK (%d Settings switches)" % checks.size())
	quit(0 if passed else 1)
