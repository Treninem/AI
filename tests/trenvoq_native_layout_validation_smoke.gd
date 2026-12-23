extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

func _initialize() -> void:
	_run.call_deferred()

func _require(condition: bool, detail: String) -> bool:
	if not condition:
		push_error(detail)
		quit(1)
	return condition

func _frames() -> void:
	for frame in 5:
		await process_frame

func _click(point: Vector2, double_click := false) -> void:
	for pressed in [true, false]:
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE_BUTTON_LEFT
		mouse.position = point
		mouse.pressed = pressed
		mouse.double_click = double_click and pressed
		root.push_input(mouse)

func _wait_for_caption(maximized: bool, zoom: Button, layer: Control) -> bool:
	var deadline := Time.get_ticks_msec() + 2000
	var expected_icon := Chrome.RESTORE_ICON if maximized else Chrome.MAXIMIZE_ICON
	while Time.get_ticks_msec() < deadline:
		if Chrome.is_caption_maximized(root) == maximized and zoom.icon == expected_icon and layer.visible != maximized:
			return true
		await process_frame
	return false

func _window_rect() -> Rect2i:
	return Rect2i(root.position, root.size)

func _run() -> void:
	if not _require(Chrome.uses_native_client_layout("Windows")
		and not Chrome.uses_native_client_layout("Android")
		and not Chrome.uses_native_client_layout("Linux"), "Default custom caption targets Windows only"):
		return
	auto_accept_quit = false
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await _frames()
	var active := Chrome.uses_native_client_layout(OS.get_name())
	var headless := DisplayServer.get_name() == "headless"
	var row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	if not _require(row != null and row.has_meta(&"trenvoq_chrome_installed") == active, "Normal Windows launch must activate custom controls"):
		return
	if not active and not _require(Chrome.install(main), "Could not install Windows-layout code for portable assertions"):
		return
	await _frames()
	var group := row.get_node_or_null("PreviewCaptionControls") as HBoxContainer
	var layer := main.get_node_or_null("TrenvoqCaptionResizeGrips") as Control
	if not _require((headless or root.borderless) and not root.unresizable and root.min_size == Vector2i(560, 460)
		and group != null and group.get_child_count() == 3 and layer != null and layer.get_child_count() == 8
		and row.get_node_or_null("DesktopFileMenu") != null and not Chrome.install(main), "Exactly one caption, eight resize grips and the minimum size must remain"):
		return
	var menu := row.get_node("DesktopFileMenu") as MenuButton
	var help := row.get_node("DesktopHelpMenu") as MenuButton
	var blank_caption := row.get_node("PreviewStatusTrailingGap") as Control
	var zoom := group.get_node("PreviewCaptionZoom") as Button
	var close := group.get_child(2) as Button
	for dimensions in [Vector2i(1050, 620), Vector2i(560, 460)]:
		root.size = dimensions
		await _frames()
		var rect := root.get_visible_rect()
		if not _require(rect.encloses(group.get_global_rect()) and group.get_global_rect().position.x > menu.get_global_rect().end.x,
			"Caption and menus overlap or escape the window at %s" % dimensions):
			return
		if dimensions.x == 560:
			var drag_rect := blank_caption.get_global_rect()
			if not _require(blank_caption.is_visible_in_tree() and blank_caption.mouse_filter == Control.MOUSE_FILTER_IGNORE
				and rect.encloses(drag_rect) and drag_rect.size.x >= 24 and drag_rect.size.y >= 24
				and drag_rect.position.x >= help.get_global_rect().end.x and drag_rect.end.x <= group.get_global_rect().position.x
				and row.get_global_rect().encloses(drag_rect), "Minimum window must have a real, blank draggable caption lane"):
				return
			for name in [&"DesktopFileMenu", &"DesktopEditMenu", &"DesktopViewMenu", &"DesktopHelpMenu"]:
				var item := row.get_node(NodePath(name)) as MenuButton
				if not _require(item.is_visible_in_tree() and not item.text.is_empty() and not item.get_global_rect().intersects(drag_rect),
					"Caption drag target must not hide or cover %s" % name):
					return
			print("TRENVOQ_MIN_CAPTION_DRAG_ZONE rect=", drag_rect, " window=", dimensions)
		var right := layer.get_node("ResizeEdge%d" % DisplayServer.WINDOW_EDGE_RIGHT) as Control
		var bottom := layer.get_node("ResizeEdge%d" % DisplayServer.WINDOW_EDGE_BOTTOM) as Control
		if not _require(right.size.x >= 8.0 and bottom.size.y >= 8.0 and right.mouse_default_cursor_shape == Control.CURSOR_HSIZE and bottom.mouse_default_cursor_shape == Control.CURSOR_VSIZE, "Right and bottom resizing must have easy 8px targets"):
			return
		for child: Control in layer.get_children():
			var grip := child.get_global_rect()
			if not _require(rect.encloses(grip) and grip.has_area() and not grip.intersects(group.get_global_rect()) and not grip.intersects(menu.get_global_rect()),
				"Resize edge must be reachable and not interfere with caption buttons or menu at %s: %s" % [dimensions, grip]):
				return
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings()
	await _frames()
	if not _require(settings.popup.visible and settings.get_meta(&"preview_caption_bar", null) != null,
		"The live settings view must join the approved client caption"):
		return
	settings.popup.hide()
	await _frames()
	if not _require(not settings.popup.visible and (headless or root.borderless), "Closing Settings must keep custom caption"):
		return
	if not headless:
		var before := _window_rect()
		var screen := root.current_screen
		var work := DisplayServer.screen_get_usable_rect(screen)
		var full := Rect2i(DisplayServer.screen_get_position(screen), DisplayServer.screen_get_size(screen))
		var uses_work_area := active and root.borderless
		var clicks := {"zoom": 0}
		zoom.pressed.connect(func(): clicks.zoom += 1)
		_click(zoom.get_global_rect().get_center())
		var transitioned := await _wait_for_caption(true, zoom, layer)
		print("TRENVOQ_CAPTION_ZOOM clicks=", clicks.zoom, " mode=", root.mode, " rect=", _window_rect(), " work=", work, " full=", full, " resize=", layer.visible)
		if not _require(clicks.zoom == 1 and transitioned, "Maximize must receive a click, show restore and disable resize grips"):
			return
		if uses_work_area:
			if not _require(root.mode in [Window.MODE_WINDOWED, Window.MODE_MAXIMIZED] and _window_rect() == work, "A borderless Windows caption must fill the exact work area, never enter fullscreen"):
				return
		elif not _require(root.mode == Window.MODE_MAXIMIZED, "An opt-in caption on a different platform must maximize with the native OS mode"):
			return
		_click(zoom.get_global_rect().get_center())
		if not _require(await _wait_for_caption(false, zoom, layer) and root.mode == Window.MODE_WINDOWED and _window_rect() == before,
			"Restore must restore the previous window geometry and re-enable resize"):
			return
		var drag_rect := blank_caption.get_global_rect()
		if not _require(blank_caption.is_visible_in_tree() and drag_rect.size.x >= 24 and drag_rect.size.y >= 24,
			"Restoring to minimum width must preserve the reachable blank caption lane"):
			return
		_click(drag_rect.get_center(), true)
		if not _require(await _wait_for_caption(true, zoom, layer), "Caption double-click must maximize"):
			return
		if uses_work_area and not _require(root.mode in [Window.MODE_WINDOWED, Window.MODE_MAXIMIZED] and _window_rect() == work,
			"Caption double-click must also fill the exact work area without entering fullscreen"):
			return
		_click(zoom.get_global_rect().get_center())
		if not _require(await _wait_for_caption(false, zoom, layer) and root.mode == Window.MODE_WINDOWED and _window_rect() == before,
			"Restore button must bring back the same window geometry after double-click maximize"):
			return
		var minimize := group.get_child(0) as Button
		_click(minimize.get_global_rect().get_center())
		await _frames()
		if not _require(root.mode == Window.MODE_MINIMIZED, "Minimize must use the OS window mode"):
			return
		root.mode = Window.MODE_WINDOWED
		await _frames()
	# Dirty close must first emit the signal, show confirmation and preserve the draft.
	var input := main.get("input") as TextEdit
	input.text = "Несохранённый черновик"
	var close_state := {"seen": false}
	root.close_requested.connect(func(): close_state.seen = true)
	_click(close.get_global_rect().get_center())
	await _frames()
	var dialog := main.get_node_or_null("DesktopCloseConfirmation") as ConfirmationDialog
	if not _require(close_state.seen and dialog != null and dialog.visible and input.text == "Несохранённый черновик",
		"Clicking custom close with a draft must emit a request and show confirmation"):
		return
	dialog.get_cancel_button().pressed.emit()
	await _frames()
	if not _require(not dialog.visible and input.text == "Несохранённый черновик", "Cancelling close must preserve the draft"):
		return
	input.clear()
	if not _require(bool(main.call("can_auto_apply_update")), "Clean close fixture must be idle"):
		return
	# A clean close should end the process itself. The marker is emitted before
	# the close click; if the app remains alive the explicit failure below wins.
	print("TRENVOQ_NATIVE_CLIENT_LAYOUT_PASS native_platform=", active, " desktop=", not headless, " resize_grips=8 dirty_close=true clean_close_pending=true")
	_click(close.get_global_rect().get_center())
	await _frames()
	push_error("Clean close did not terminate the application")
	quit(1)
