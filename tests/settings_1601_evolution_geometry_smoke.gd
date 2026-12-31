extends SceneTree
func _initialize() -> void: _run.call_deferred()
func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var runtime := main.get_node("EvolutionRuntime")
	var surface := runtime.get_node("UserControlSurface") as AuroraEvolutionUserControlSurface
	for size in [Vector2i(560,460), Vector2i(960,620), Vector2i(1440,900)]:
		root.size = size
		root.content_scale_size = Vector2i.ZERO
		await process_frame
		surface.show_center()
		await process_frame
		await process_frame
		assert(surface._popup.visible and surface._popup.size.x <= size.x)
		assert(surface._level_selector.item_count == 5)
		for level in range(1,5):
			var result := surface.request_session_level(level)
			assert(result.get("pending_confirmation",false))
			await process_frame
			await process_frame
			print("EVOLUTION_DIALOG ",size," level=",level," parent=",surface._popup.size," confirm=",surface._confirmation_card.size)
			assert(surface._confirmation_card.size.x <= surface._popup.size.x and surface._confirmation_card.get_window() == surface._popup)
			assert(runtime.status().get("session_permission_level",-1) == 0)
			surface.cancel_pending_action()
			assert(not surface.status().get("pending_confirmation",true))
		surface._popup.hide()
	print("TRENVOQ_1601_EVOLUTION_GEOMETRY_PASS")
	quit(0)
