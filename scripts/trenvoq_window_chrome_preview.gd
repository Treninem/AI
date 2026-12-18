extends RefCounted
## Opt-in preview. The normal application does not install these controls.

const INK := Color("#e6dcef")

static func _background(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	return style

static func _button(label: String, purpose: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.tooltip_text = purpose
	button.accessibility_name = purpose
	button.custom_minimum_size = Vector2(30, 30)
	button.add_theme_font_size_override(&"font_size", 15)
	button.add_theme_color_override(&"font_color", INK)
	button.add_theme_stylebox_override(&"normal", _background(Color.TRANSPARENT))
	button.add_theme_stylebox_override(&"hover", _background(Color("#2e1d43") if purpose != "Закрыть" else Color("#9b2954")))
	button.add_theme_stylebox_override(&"pressed", _background(Color("#3a2351")))
	button.pressed.connect(action)
	return button

static func install(main: Control) -> bool:
	var row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	var bar := main.find_child("TrenvoqTitleBar", true, false) as PanelContainer
	if row == null or bar == null or row.get_node_or_null("PreviewCaptionControls") != null:
		return false
	var window := main.get_window()
	window.borderless = true
	row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	bar.add_theme_stylebox_override(&"panel", _background(Color.TRANSPARENT))
	# The original art has a neon outline baked into its edges. Sample only
	# the interior in this preview, preserving the original art and bottom wave.
	var sidebar_art := main.find_child("TrenvoqDesktopSidebar", true, false) as TextureRect
	if sidebar_art != null and sidebar_art.texture != null and sidebar_art.texture.get_size() == Vector2(683, 2048):
		var inside_art := AtlasTexture.new()
		inside_art.atlas = sidebar_art.texture
		inside_art.region = Rect2(25, 50, 602, 1940)
		inside_art.filter_clip = true
		sidebar_art.texture = inside_art
	var sidebar := main.find_child("Sidebar", true, false) as Control
	var sidebar_body := main.find_child("SidebarContent", true, false) as VBoxContainer
	var sidebar_margin := main.find_child("SidebarMargin", true, false) as MarginContainer
	var sidebar_toggle := main.find_child("DesktopSidebarToggle", true, false) as Button
	var mark := row.get_node_or_null("TrenvoqWordmark") as TextureRect
	if sidebar == null or sidebar_body == null or sidebar_toggle == null or mark == null:
		return false
	mark.reparent(sidebar_body, false)
	sidebar_body.move_child(mark, 0)
	mark.custom_minimum_size = Vector2(102, 27)
	mark.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if sidebar_margin != null:
		sidebar_margin.add_theme_constant_override(&"margin_top", 6)
	sidebar_toggle.reparent(row, false)
	row.move_child(sidebar_toggle, 0)
	sidebar_toggle.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	sidebar_toggle.custom_minimum_size = Vector2(30, 30)
	sidebar.visibility_changed.connect(func(): row.queue_sort())
	var rail := main.find_child("TrenvoqSidebarIconRail", true, false) as PanelContainer
	if rail != null:
		var frame := rail.get_theme_stylebox(&"panel").duplicate() as StyleBoxFlat
		if frame != null:
			frame.set_border_width_all(0)
			rail.add_theme_stylebox_override(&"panel", frame)
	var menu_font = preload("res://assets/fonts/settings/Jura-500.ttf")
	var active_menu_font = preload("res://assets/fonts/settings/Jura-700.ttf")
	for menu_name in ["DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		var menu := row.get_node_or_null(menu_name) as MenuButton
		if menu != null:
			menu.add_theme_font_override(&"font", menu_font)
			menu.add_theme_font_size_override(&"font_size", 15)
			menu.custom_minimum_size.y = 30.0
			for state in [&"normal", &"hover", &"pressed", &"focus"]:
				var menu_style := menu.get_theme_stylebox(state).duplicate() as StyleBox
				menu_style.set_content_margin(SIDE_LEFT, 6.0)
				menu_style.set_content_margin(SIDE_RIGHT, 6.0)
				menu_style.set_content_margin(SIDE_TOP, 5.0)
				menu_style.set_content_margin(SIDE_BOTTOM, 5.0)
				menu.add_theme_stylebox_override(state, menu_style)
			menu.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			var measured_width := maxf(menu_font.get_string_size(menu.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x,
				active_menu_font.get_string_size(menu.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x)
			menu.custom_minimum_size.x = ceilf(measured_width) + 12.0
			_style_menu_interaction(menu, menu_font, active_menu_font)
	var resize_bar := func() -> void:
		bar.custom_minimum_size.y = 34.0
		row.add_theme_constant_override(&"separation", 6)
		mark.custom_minimum_size = Vector2(92 if window.size.x < 600 else 112, 27)
	window.size_changed.connect(resize_bar)
	resize_bar.call()
	main.tree_exiting.connect(func():
		if is_instance_valid(window):
			window.borderless = false
			if window.size_changed.is_connected(resize_bar):
				window.size_changed.disconnect(resize_bar)
	, CONNECT_ONE_SHOT)

	row.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if event.double_click:
				_toggle_maximize(window)
			else:
				window.start_drag()
			row.accept_event()
	)
	var status := row.get_node_or_null("MainStatus") as Label
	if status != null:
		status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		status.custom_minimum_size.y = 30.0
		status.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var group := HBoxContainer.new()
	group.name = "PreviewCaptionControls"
	group.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	group.add_theme_constant_override(&"separation", 0)
	row.add_child(group)
	group.add_child(_button("−", "Свернуть", func(): window.mode = Window.MODE_MINIMIZED))
	group.add_child(_button("□", "Развернуть или восстановить", func(): _toggle_maximize(window)))
	group.add_child(_button("×", "Закрыть", func(): window.close_requested.emit()))
	var settings := main.get_node_or_null("SettingsOverlay") as AuroraSettingsOverlay
	if settings != null and settings.popup != null:
		settings.set_meta(&"preview_caption_bar", bar)
		var bar_margin := row.get_parent() as MarginContainer
		settings.popup.visibility_changed.connect(func() -> void:
			bar_margin.add_theme_constant_override(&"margin_left", 8 if settings.popup.visible else 16)
		)
	return true

static func _style_menu_interaction(menu: MenuButton, normal: Font, active: Font) -> void:
	var popup := menu.get_popup()
	var pointer := {"inside": false}
	menu.mouse_entered.connect(func() -> void:
		pointer.inside = true
		menu.add_theme_font_override(&"font", active)
	)
	menu.mouse_exited.connect(func() -> void:
		pointer.inside = false
		if not popup.visible:
			menu.add_theme_font_override(&"font", normal)
	)
	menu.button_down.connect(func() -> void: menu.add_theme_font_override(&"font", active))
	menu.about_to_popup.connect(func() -> void: menu.add_theme_font_override(&"font", active))
	popup.popup_hide.connect(func() -> void:
		menu.add_theme_font_override(&"font", active if pointer.inside else normal)
	)

static func _toggle_maximize(window: Window) -> void:
	window.mode = Window.MODE_WINDOWED if window.mode == Window.MODE_MAXIMIZED else Window.MODE_MAXIMIZED
