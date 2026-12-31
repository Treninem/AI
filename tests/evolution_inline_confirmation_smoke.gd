extends SceneTree

var checks := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame
func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1050,620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	var runtime := main.get_node("EvolutionRuntime")
	var surface := runtime.get_node("UserControlSurface") as AuroraEvolutionUserControlSurface
	var level := func(): return int(runtime.status().get("session_permission_level", -1))
	check(level.call() == 0, "Default level 0")
	check(not surface.request_session_level(1).get("pending_confirmation",false), "Hidden direct staging rejected")
	var view := main.find_child("DesktopViewMenu",true,false) as MenuButton
	var menu := view.get_popup()
	var selected_id := -1
	for i in menu.item_count:
		if menu.get_item_text(i) == "Управление развитием":
			selected_id = menu.get_item_id(i)
			break
	check(selected_id != -1, "Russian menu entry present")
	if selected_id == -1:
		quit(1)
		return
	menu.id_pressed.emit(selected_id)
	await settle()
	check(surface._popup.visible, "Menu opens development panel")
	surface._level_selector.select(1)
	surface._apply_button.pressed.emit()
	await settle()
	var prior_accept := surface._confirmation_accept
	check(surface._confirmation_card.is_visible_in_tree() and surface._confirmation_card.get_window() == surface._popup, "Same live window")
	check(surface._popup.find_children("*","ConfirmationDialog",true,false).is_empty(), "No child confirmation window")
	check(not surface._controls.visible and level.call() == 0, "Normal controls hidden, no permission yet")
	check(surface._confirmation_card.size.x <= surface._popup.size.x, "Confirmation width fits")
	check(surface._popup.find_child("EvolutionClose",true,false).is_visible_in_tree(), "Back remains visible")
	check(not surface.request_session_level(4).get("pending_confirmation",false) and surface.status().get("pending_action") == "session_level", "Cannot replace unconfirmed scope")
	surface._confirmation_cancel.pressed.emit()
	check(not surface.status().get("pending_confirmation",true) and level.call() == 0, "Cancel cannot authorize")
	surface.request_session_level(1)
	prior_accept.pressed.emit()
	check(level.call() == 0 and surface.status().get("pending_confirmation",false), "Retired button cannot authorize new card")
	var hidden_accept := surface._confirmation_accept
	surface._popup.hide()
	hidden_accept.pressed.emit()
	check(level.call() == 0 and not surface.status().get("pending_confirmation",true), "Close immediately revokes stage and stale callback")
	await settle()
	surface.show_center()
	await settle()
	check(surface._controls.visible and surface._confirmation_card == null, "Reopen normal controls")
	check(not (await surface.confirm_pending_action()).get("ok",false), "No action to replay on reopen")
	surface.request_session_level(1)
	await settle()
	surface._confirmation_accept.pressed.emit()
	await settle()
	check(level.call() == 1 and not surface.status().get("pending_confirmation",true), "Explicit permission preserved")
	check(surface._run_button.disabled, "Level 1 cannot run experiment")
	check(not surface.request_experiment("fixture", "hot", "", 5).get("pending_confirmation",false), "No experiment at Level 1")
	check(not (await surface.confirm_pending_action()).get("ok",false), "Double confirm rejected")
	surface._end_button.pressed.emit()
	await settle()
	check(level.call() == 0 and not runtime.status().get("release_authority",true), "End restores level 0 and no publication authority")
	surface._popup.hide()
	await settle()
	main.queue_free()
	await settle()
	print("EVOLUTION_INLINE_CONFIRMATION_RESULT ", checks-failures,"/", checks)
	quit(0 if failures == 0 else 1)
