extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")

func _init() -> void:
	call_deferred("_run")

func _frames(count: int) -> void:
	for i in range(count):
		await process_frame

func _require(value: bool, message: String) -> bool:
	if not value:
		push_error(message)
		quit(1)
	return value

func _resize(main: Control, dimensions: Vector2i) -> void:
	root.content_scale_size = dimensions
	root.size = dimensions
	main.call("_on_viewport_resized")
	await _frames(8)

func _capture(name: String) -> void:
	if DisplayServer.get_name() == "headless" or OS.get_environment("TRENVOQ_CAPTION_OUTPUT").is_empty():
		return
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("TRENVOQ_CAPTION_OUTPUT").path_join(name + ".png")
	if not _require(root.get_texture().get_image().save_png(path) == OK, "Could not capture rendered caption " + name):
		return

func _check_initial_native_pointer(main: Control, row: Control, group: Control) -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	var controls: Array[Control] = []
	for name in ["DesktopSidebarToggle", "DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		controls.append(row.get_node(name) as Control)
	for child in group.get_children():
		controls.append(child as Control)
	for control in controls:
		var point := control.get_global_rect().get_center()
		# Warp the native cursor and wait for actual native motion; don't inject
		# a local input event here, which would mask a native coordinate offset.
		root.warp_mouse(point)
		var deadline := Time.get_ticks_msec() + 1000
		while Time.get_ticks_msec() < deadline and root.gui_get_hovered_control() != control:
			await process_frame
		if not _require(root.gui_get_hovered_control() == control and root.get_mouse_position().distance_to(point) <= 2.0, "Initial native pointer and painted button disagree: %s point=%s mouse=%s hovered=%s" % [control.name, point, root.get_mouse_position(), root.gui_get_hovered_control()]):
			return false
	print("TRENVOQ_INITIAL_NATIVE_POINTER_OK controls=", controls.size())
	return true

func _check_resize_hover(main: Control) -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	var layer := main.get_node("TrenvoqCaptionResizeGrips") as Control
	var right := layer.get_node("ResizeEdge%d" % DisplayServer.WINDOW_EDGE_RIGHT) as Control
	var bottom := layer.get_node("ResizeEdge%d" % DisplayServer.WINDOW_EDGE_BOTTOM) as Control
	for edge: Control in [right, bottom]:
		var area := edge.get_global_rect()
		for inset in [1.0, 4.0, 7.0]:
			var motion := InputEventMouseMotion.new()
			motion.position = Vector2(area.end.x - inset, area.get_center().y) if edge == right else Vector2(area.get_center().x, area.end.y - inset)
			root.push_input(motion)
			if not _require(root.gui_get_hovered_control() == edge, "Resize hover missed %s at inset %s, hovered=%s" % [edge.name, inset, root.gui_get_hovered_control()]):
				return false
	print("TRENVOQ_RESIZE_HOVER_OK right=1,4,7 bottom=1,4,7")
	return true

func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	var initial := Layout.MIN_DESKTOP_WINDOW if OS.get_environment("TRENVOQ_CAPTION_NARROW_START") == "1" else Vector2i(1440, 900)
	root.content_scale_size = initial
	root.size = initial
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	# Exercise the exact custom Windows header on this actual main scene;
	# Linux normally retains the system frame, so invoke Chrome explicitly.
	if OS.get_name() != "Windows" and not _require(Chrome.install(main), "Custom chrome installation failed"):
		return
	if not _require(main.find_child("PreviewCaptionControls", true, false) != null, "Custom caption was not installed at scene startup"):
		return
	var cold_windows := OS.get_name() == "Windows" and DisplayServer.get_name() != "headless"
	if not _require(root.borderless == cold_windows, "Unexpected initial native frame policy"):
		return
	await _frames(8)
	var bar := main.find_child("TrenvoqTitleBar", true, false) as Control
	var row := main.find_child("TrenvoqTitleRow", true, false) as Control
	var group := main.find_child("PreviewCaptionControls", true, false) as Control
	if not _require(int(bar.get_meta(&"trenvoq_caption_refit_count", 0)) >= 2 and not bool(bar.get_meta(&"trenvoq_caption_transition_pending", true)), "Initial ordinary-window native transition did not run bounded explicit refit without manual resize: count=%s pending=%s mode=%s cap=%s" % [bar.get_meta(&"trenvoq_caption_refit_count",0), bar.get_meta(&"trenvoq_caption_transition_pending",true),root.mode,Chrome._caption_layout_ready(bar,row,group)]):
		return
	if not _require(Chrome.startup_controls_ready(main), "Wide custom caption invalid: %s %s %s" % [bar.get_global_rect(), row.get_global_rect(), group.get_global_rect()]):
		return
	if DisplayServer.get_name() != "headless" and not _require(root.borderless, "Valid custom caption did not remove native frame"):
		return
	await _capture("initial-before-resize")
	if not await _check_initial_native_pointer(main, row, group):
		return
	if not _check_resize_hover(main):
		return
	print("CAPTION_INITIAL ", bar.get_global_rect(), " ", group.get_global_rect(), " borderless=", root.borderless)
	await _resize(main, Layout.MIN_DESKTOP_WINDOW)
	if not _require(Chrome.startup_controls_ready(main), "Narrow custom caption invalid: %s %s %s" % [bar.get_global_rect(), row.get_global_rect(), group.get_global_rect()]):
		return
	await _capture("narrow-after-resize")
	if not _check_resize_hover(main):
		return
	print("CAPTION_NARROW ", bar.get_global_rect(), " ", group.get_global_rect(), " borderless=", root.borderless)
	var sidebar := main.find_child("Sidebar", true, false) as Control
	var toggle := row.get_node("DesktopSidebarToggle") as Button
	var stable_icon := toggle.icon
	var sidebar_before := sidebar.visible
	Layout.toggle_sidebar(main, sidebar)
	await _frames(8)
	if not _require(sidebar.visible != sidebar_before and toggle.icon == stable_icon and stable_icon == Chrome.SIDEBAR_COLLAPSE, "Sidebar icon must stay identical while state changes"):
		return
	if not _require(Chrome.startup_controls_ready(main), "Opened compact sidebar hid custom caption"):
		return
	await _resize(main, Vector2i(1440, 900))
	if not _require(Chrome.startup_controls_ready(main), "Restored wide custom caption invalid"):
		return
	bar.hide()
	await _frames(5)
	if not _require(not Chrome.startup_controls_ready(main) and not root.borderless, "Missing caption failed to restore native OS frame"):
		return
	print("TRENVOQ_CAPTION_STARTUP_SMOKE_OK wide=true narrow=true hidden_detected=true native_frame_observable=%s" % str(DisplayServer.get_name() != "headless"))
	quit(0)
