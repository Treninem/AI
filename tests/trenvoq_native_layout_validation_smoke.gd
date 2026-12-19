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
	if not _require((headless or root.borderless) and not root.unresizable and root.min_size == Vector2i(420, 340)
		and group != null and group.get_child_count() == 3 and layer != null and layer.get_child_count() == 8
		and row.get_node_or_null("DesktopFileMenu") != null and not Chrome.install(main), "Exactly one caption, eight resize grips and the minimum size must remain"):
		return
	var menu := row.get_node("DesktopFileMenu") as MenuButton
	var zoom := group.get_node("PreviewCaptionZoom") as Button
	var close := group.get_child(2) as Button
	for dimensions in [Vector2i(1050, 620), Vector2i(420, 340)]:
		root.size = dimensions
		await _frames()
		var rect := root.get_visible_rect()
		if not _require(rect.encloses(group.get_global_rect()) and group.get_global_rect().position.x > menu.get_global_rect().end.x,
			"Caption and menus overlap or escape the window at %s" % dimensions):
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
	var close_state := {"seen": false}
	root.close_requested.connect(func(): close_state.seen = true)
	_click(close.get_global_rect().get_center())
	await _frames()
	if not _require(close_state.seen, "Clicking custom close must emit the root window close request"):
		return
	if not headless:
		_click(zoom.get_global_rect().get_center())
		await _frames()
		if not _require(root.mode == Window.MODE_MAXIMIZED and zoom.icon == Chrome.RESTORE_ICON and not layer.visible, "Maximize must show restore and disable resize grips"):
			return
		_click(zoom.get_global_rect().get_center())
		await _frames()
		if not _require(root.mode == Window.MODE_WINDOWED and zoom.icon == Chrome.MAXIMIZE_ICON and layer.visible, "Restore must re-enable resize"):
			return
		var help := row.get_node("DesktopHelpMenu") as Control
		var drag_point := Vector2((help.get_global_rect().end.x + group.get_global_rect().position.x) * 0.5, row.get_global_rect().get_center().y)
		if not _require(group.get_global_rect().position.x - help.get_global_rect().end.x > 4.0, "Blank caption area must remain at minimum size"):
			return
		_click(drag_point, true)
		await _frames()
		if not _require(root.mode == Window.MODE_MAXIMIZED, "Caption double-click must maximize"):
			return
		_click(zoom.get_global_rect().get_center())
		await _frames()
		if not _require(root.mode == Window.MODE_WINDOWED, "Restore button must bring back the window after double-click maximize"):
			return
		var minimize := group.get_child(0) as Button
		_click(minimize.get_global_rect().get_center())
		await _frames()
		if not _require(root.mode == Window.MODE_MINIMIZED, "Minimize must use the OS window mode"):
			return
		root.mode = Window.MODE_WINDOWED
	print("TRENVOQ_NATIVE_CLIENT_LAYOUT_PASS native_platform=", active, " desktop=", not headless, " resize_grips=8")
	quit()
