extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _frames(count := 10) -> void:
	for i in count:
		await process_frame

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var setup: Node = main.get_node("VoiceSetup")
	if OS.get_name() != "Windows":
		setup.call("_build_ui")
	await _frames(12)
	var popup: Window = setup.get("popup")
	if not _require(popup != null and not popup.visible and int(setup.get("setup_pid")) == 0, "Voice module must remain optional"):
		return
	for dims in [Vector2i(1050,620),Vector2i(560,460)]:
		root.size = dims
		await _frames()
		setup.call("show_setup")
		await _frames(12)
		var row := popup.find_child("VoiceSetupActions", true, false) as HFlowContainer
		if not _require(row != null and row.get_child_count() == 3 and popup.visible, "All three actions must exist in the opened wizard"):
			return
		var popup_rect := Rect2(Vector2.ZERO, Vector2(popup.size))
		for node in row.get_children():
			var b := node as Button
			var text_width := b.get_theme_font("font").get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, b.get_theme_font_size("font_size")).x
			print("VOICE_BUTTON label=",b.text," size=",b.size," text_width=",text_width," clip=",b.clip_text)
			if not _require(not b.clip_text and b.size.x >= text_width + 12 and b.size.y >= 40 and popup_rect.encloses(b.get_global_rect()) and b.is_visible_in_tree() and not b.pressed.get_connections().is_empty(), "Clipped or unreachable voice action at %s: %s %s" % [dims,b.text,b.get_global_rect()]):
				return
		if DisplayServer.get_name() != "headless" and not OS.get_environment("TRENVOQ_VOICE_EVIDENCE").is_empty():
			await RenderingServer.frame_post_draw
			if not _require(root.get_texture().get_image().save_png(OS.get_environment("TRENVOQ_VOICE_EVIDENCE").path_join(str(dims.x) + ".png")) == OK, "Screenshot failed"):
				return
		var later := row.get_node("VoiceSetupLater") as Button
		later.pressed.emit()
		await _frames()
		if not _require(not popup.visible and int(setup.get("setup_pid")) == 0, "Later must dismiss without installing anything"):
			return
	print("TRENVOQ_VOICE_LABELS_OK full_width=true compact=true no_install=true")
	main.queue_free()
	await _frames()
	quit(0)
