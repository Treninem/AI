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

func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.content_scale_size = Vector2i(1440, 900)
	root.size = Vector2i(1440, 900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	# Exercise the exact custom Windows header on this actual main scene;
	# Linux normally retains the system frame, so invoke Chrome explicitly.
	if OS.get_name() != "Windows" and not _require(Chrome.install(main), "Custom chrome installation failed"):
		return
	if not _require(main.find_child("PreviewCaptionControls", true, false) != null, "Custom caption was not installed at scene startup"):
		return
	if not _require(not root.borderless, "Native frame stripped before custom layout"):
		return
	await _frames(8)
	var bar := main.find_child("TrenvoqTitleBar", true, false) as Control
	var row := main.find_child("TrenvoqTitleRow", true, false) as Control
	var group := main.find_child("PreviewCaptionControls", true, false) as Control
	if not _require(Chrome.startup_controls_ready(main), "Wide custom caption invalid: %s %s %s" % [bar.get_global_rect(), row.get_global_rect(), group.get_global_rect()]):
		return
	if DisplayServer.get_name() != "headless" and not _require(root.borderless, "Valid custom caption did not remove native frame"):
		return
	print("CAPTION_WIDE ", bar.get_global_rect(), " ", group.get_global_rect(), " borderless=", root.borderless)
	await _resize(main, Layout.MIN_DESKTOP_WINDOW)
	if not _require(Chrome.startup_controls_ready(main), "Narrow custom caption invalid: %s %s %s" % [bar.get_global_rect(), row.get_global_rect(), group.get_global_rect()]):
		return
	print("CAPTION_NARROW ", bar.get_global_rect(), " ", group.get_global_rect(), " borderless=", root.borderless)
	var sidebar := main.find_child("Sidebar", true, false) as Control
	Layout.toggle_sidebar(main, sidebar)
	await _frames(8)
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
