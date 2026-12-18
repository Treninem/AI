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
	bar.add_theme_stylebox_override(&"panel", _background(Color.TRANSPARENT))
	var resize_bar := func() -> void:
		bar.custom_minimum_size.y = 34.0
		var mark := row.get_node_or_null("TrenvoqWordmark") as TextureRect
		if mark != null:
			mark.custom_minimum_size = Vector2(70 if window.size.x < 600 else 134, 27)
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
	var group := HBoxContainer.new()
	group.name = "PreviewCaptionControls"
	group.add_theme_constant_override(&"separation", 0)
	row.add_child(group)
	group.add_child(_button("−", "Свернуть", func(): window.mode = Window.MODE_MINIMIZED))
	group.add_child(_button("□", "Развернуть или восстановить", func(): _toggle_maximize(window)))
	group.add_child(_button("×", "Закрыть", func(): window.close_requested.emit()))
	return true

static func _toggle_maximize(window: Window) -> void:
	window.mode = Window.MODE_WINDOWED if window.mode == Window.MODE_MAXIMIZED else Window.MODE_MAXIMIZED
