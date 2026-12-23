extends SceneTree

const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")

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
	var setup: Node = main.get_node("FileSetup")
	if OS.get_name() != "Windows":
		setup.call("_build_ui")
	await _frames(12)
	var popup: Window = setup.get("popup")
	for dims in [Vector2i(1050,620),Vector2i(560,460)]:
		root.size = dims
		await _frames()
		PersistentDialog.open(popup, root, Vector2i(650,360), Vector2i(450,300))
		await _frames(12)
		var actions := popup.find_children("*", "Button", true, false)
		if not _require(actions.size() == 2 and popup.visible, "File setup needs two visible actions"):
			return
		var popup_rect := Rect2(Vector2.ZERO, Vector2(popup.size))
		for node in actions:
			var b := node as Button
			var text_width := b.get_theme_font("font").get_string_size(b.text,HORIZONTAL_ALIGNMENT_LEFT,-1,b.get_theme_font_size("font_size")).x
			print("FILE_BUTTON label=",b.text," size=",b.size," text_width=",text_width," clip=",b.clip_text)
			if not _require(not b.clip_text and b.size.x >= text_width + 12 and b.size.y >= 40 and popup_rect.encloses(b.get_global_rect()) and b.is_visible_in_tree() and not b.pressed.get_connections().is_empty(), "Clipped or unreachable file action at %s: %s %s" % [dims,b.text,b.get_global_rect()]):
				return
		if DisplayServer.get_name() != "headless" and not OS.get_environment("TRENVOQ_VOICE_EVIDENCE").is_empty():
			await RenderingServer.frame_post_draw
			if not _require(root.get_texture().get_image().save_png(OS.get_environment("TRENVOQ_VOICE_EVIDENCE").path_join("file-" + str(dims.x) + ".png")) == OK, "Screenshot failed"):
				return
		(actions[0] as Button).pressed.emit()
		await _frames()
		if not _require(not popup.visible and int(setup.get("setup_pid")) == 0, "Later must dismiss without installing anything"):
			return
	print("TRENVOQ_FILE_LABELS_OK full_width=true compact=true no_install=true")
	main.queue_free()
	await _frames()
	quit(0)
