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
	passed = _expect(knowledge_panel != null and knowledge_panel.get_theme_stylebox(&"panel") == DESKTOP_THEME.get_stylebox(&"panel", &"PopupPanel"),
		"Production popup does not use editable preset") and passed

	var checks := settings.find_children("*", "CheckButton", true, false)
	passed = _expect(not checks.is_empty(), "Settings did not build any switches") and passed
	for node in checks:
		var toggle := node as CheckButton
		var focus := toggle.get_theme_stylebox(&"focus") as StyleBoxFlat
		passed = _expect(not toggle.clip_text and focus != null
			and focus.bg_color.is_equal_approx(Color(0.10, 0.08, 0.18, 1.0))
			and toggle.get_theme_stylebox(&"normal") != DESKTOP_THEME.get_stylebox(&"normal", &"Button"),
			"Generic desktop pass replaced the Settings switch treatment: %s" % toggle.text) and passed

	main.queue_free()
	await process_frame
	if passed:
		print("DESKTOP_THEME_RESOURCE_SMOKE_OK (%d Settings switches)" % checks.size())
	quit(0 if passed else 1)
