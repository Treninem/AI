extends Control

const EXPECTED_COMMIT := "a13da4feb8d8aefc283c3763d33a2f170a18d541"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_absolute_path():
		get_tree().quit(21)
		return
	await RenderingServer.frame_post_draw
	var actual_driver := RenderingServer.get_current_rendering_driver_name()
	var actual_method := RenderingServer.get_current_rendering_method()
	var actual_adapter := RenderingServer.get_video_adapter_name()
	var actual_vendor := RenderingServer.get_video_adapter_vendor()
	var actual_api := RenderingServer.get_video_adapter_api_version()
	var info := Engine.get_version_info()
	var version_hash := str(info.get("hash", ""))
	var version_ok: bool = info.get("major") == 4 and info.get("minor") == 7 and info.get("patch") == 1 and info.get("status") == "stable" and info.get("build") == "official" and version_hash.length() >= 7 and EXPECTED_COMMIT.begins_with(version_hash)
	var image := get_viewport().get_texture().get_image()
	var pixels_ok := false
	var image_size := Vector2i.ZERO
	var red := Color.BLACK
	var green := Color.BLACK
	if image != null and not image.is_empty():
		image_size = image.get_size()
		if image_size.x >= 40 and image_size.y >= 40:
			red = image.get_pixel(int(image_size.x * 0.25), int(image_size.y * 0.25))
			green = image.get_pixel(int(image_size.x * 0.75), int(image_size.y * 0.25))
			pixels_ok = red.r > 0.65 and red.g < 0.30 and red.b < 0.30 and green.g > 0.65 and green.r < 0.30 and green.b < 0.30
	var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)
	var d3d11_string := ("d3d11" in actual_adapter.to_lower() or "direct3d11" in actual_adapter.to_lower() or "direct3d 11" in actual_adapter.to_lower())
	var pass_probe: bool = OS.get_name() == "Windows" and DisplayServer.get_name() != "headless" and version_ok and actual_driver == "opengl3_angle" and actual_method == "gl_compatibility" and d3d11_string and not actual_adapter.is_empty() and not actual_api.is_empty() and hwnd != 0 and pixels_ok
	var report := {
		"status": "ANGLE_VIEWPORT_READY" if pass_probe else "ANGLE_VIEWPORT_NOT_QUALIFIED",
		"driver": actual_driver, "method": actual_method,
		"adapter": actual_adapter, "vendor": actual_vendor, "api_version": actual_api,
		"version": info, "version_ok": version_ok,
		"display": DisplayServer.get_name(), "hwnd_decimal": str(hwnd),
		"pid": OS.get_process_id(), "viewport_pixels_ok": pixels_ok,
		"viewport_size": [image_size.x, image_size.y],
		"red": [red.r, red.g, red.b], "green": [green.r, green.g, green.b],
		"d3d11_renderer_string": d3d11_string
	}
	var f := FileAccess.open(args[0], FileAccess.WRITE)
	if f == null:
		get_tree().quit(22)
		return
	f.store_string(JSON.stringify(report))
	f.close()
	print("TQ_ANGLE_FRAME ", JSON.stringify(report))
	if not pass_probe:
		get_tree().quit(23)
		return
	# Keep native window alive for bounded external hover observation.
	await get_tree().create_timer(50.0).timeout
	get_tree().quit(0)
