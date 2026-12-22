extends SceneTree

var out_dir := ""
var capture_count := 0
var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _settle() -> void:
	for i in range(8): await process_frame
	await create_timer(0.20).timeout

func _capture(name: String) -> void:
	await _settle()
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty() or image.get_size() != root.size:
		failed = true
		push_error("Visual capture framebuffer mismatch: " + name)
		return
	var path := out_dir.path_join(name + ".png")
	if image.save_png(path) != OK:
		failed = true
		push_error("Could not save " + name)
		return
	capture_count += 1
	print("TRENVOQ_1514_VISUAL ", name, " ", image.get_size())

func _run() -> void:
	out_dir = OS.get_environment("TRENVOQ_1514_CAPTURE_DIR")
	if out_dir.is_empty() or DisplayServer.get_name() == "headless":
		push_error("Real rendered UI required")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1440, 900)
	root.content_scale_size = root.size
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview",false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await _settle()
	if OS.get_name() != "Windows":
		if not preload("res://scripts/trenvoq_window_chrome_preview.gd").install(main):
			push_error("Windows caption preview not available")
			quit(1)
			return
	await _settle()
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Тест интерфейса")
	chats.add_message("user", "Проверка отображения сообщения")
	chats.add_message("assistant", "Это тестовый ответ для проверки кнопок, оформления и границ. Модель не запускалась.")
	main.call("_render_active_chat")
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	for dims: Vector2i in [Vector2i(1440,900), Vector2i(420,340)]:
		root.content_scale_size = dims
		root.size = dims
		main.call("_on_viewport_resized")
		await _settle()
		main.call("_set_status", "Ошибка тестовой операции", false, true)
		await _capture("chat_%sx%s" % [dims.x,dims.y])
		for key: String in ["general","voice","files","autonomy","tools","updates","account","developer"]:
			settings.show_settings(key)
			await _capture("settings_%s_%sx%s" % [key,dims.x,dims.y])
		settings.popup.hide()
		await _settle()
	root.content_scale_size = Vector2i(1050,620)
	root.size = Vector2i(1050,620)
	main.call("_on_viewport_resized")
	settings.show_settings("general")
	await _settle()
	var field := settings.popup.find_child("SettingsSearch",true,false) as LineEdit
	field.text = "Громкость"
	field.text_changed.emit(field.text)
	await _capture("settings_search_volume")
	# Show where search lands; baseline has no result and is intentionally captured unchanged.
	var results := settings.popup.find_child("SettingsSearchResults",true,false) as VBoxContainer
	for child in results.get_children():
		if child is Button and child.text == "Громкость":
			child.pressed.emit()
			break
	await _capture("settings_search_volume_target")
	field.text = "Перенаправлений"
	field.text_changed.emit(field.text)
	await _settle()
	for child in results.get_children():
		if child is Button and child.text == "Перенаправлений":
			child.pressed.emit()
			break
	await _capture("settings_search_folded_target")
	if capture_count != 21: failed = true
	if not failed: print("TRENVOQ_1514_RENDERED_SURFACES_OK count=",capture_count)
	quit(1 if failed else 0)
