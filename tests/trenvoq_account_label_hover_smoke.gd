extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", true)
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1050, 750)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	for frame in 5:
		await process_frame
	if OS.get_name() != "Windows" and not Chrome.install(main, false):
		push_error("Missing native Windows client layout.")
		quit(1)
		return
	for frame in 5:
		await process_frame
	var label := main.find_child("DesktopAccountButton", true, false) as Button
	var arrow := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	var update_slot := main.find_child("TrenvoqSidebarUpdateSlot", true, false) as Control
	var label_rect := label.get_global_rect()
	var arrow_rect := arrow.get_global_rect()
	var slot_rect := update_slot.get_global_rect()
	if label.text != "Аккаунт" or not label.clip_text or label.text_overrun_behavior != TextServer.OVERRUN_TRIM_ELLIPSIS:
		push_error("Still require the normal account label and ellipsis for longer names.")
		quit(1)
		return
	var pointer := InputEventMouseMotion.new()
	pointer.position = label_rect.get_center()
	root.push_input(pointer)
	await process_frame
	var font := label.get_theme_font(&"font")
	var font_size := label.get_theme_font_size(&"font_size")
	var text_width := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var icon_width := minf(label.icon.get_width(), label.get_theme_constant(&"icon_max_width"))
	var separation := label.get_theme_constant(&"h_separation")
	var normal_inset := label.get_theme_stylebox(&"normal").get_minimum_size().x
	for state in [&"hover", &"pressed", &"focus", &"disabled"]:
		var state_inset := label.get_theme_stylebox(state).get_minimum_size().x
		if not is_equal_approx(normal_inset, state_inset) or label.size.x - icon_width - separation - state_inset < text_width:
			push_error("The fallback label clips in %s (width %s, text %s, inset %s)." % [state, label.size.x, text_width, state_inset])
			quit(1)
			return
	label.text = "Длинное имя локального профиля для проверки"
	for frame in 4:
		await process_frame
	if not label_rect.is_equal_approx(label.get_global_rect()) or not arrow_rect.is_equal_approx(arrow.get_global_rect()) or not slot_rect.is_equal_approx(update_slot.get_global_rect()):
		push_error("The account label must not push the menu or update slot.")
		quit(1)
		return
	print("TRENVOQ_ACCOUNT_LABEL_HOVER_OK text_room=true lane_stable=true long_name_ellipsis=true")
	main.queue_free()
	await process_frame
	quit(0)
