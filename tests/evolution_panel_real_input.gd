extends "res://tests/ui_real_input_smoke.gd"

func _check(value: bool, message: String) -> bool:
	return value or _fail(message, 31)

func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event = InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	Input.parse_input_event(event)
	await process_frame

func _click_outside(window: Window) -> bool:
	var position := Vector2(16.0, 60.0)
	if not _check(not Rect2(Vector2(window.position), Vector2(window.size)).has_point(position), "Outside-click probe is inside Evolution Engine"):
		return false
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		event.position = position
		event.global_position = position
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame
	await create_timer(0.10).timeout
	return _check(window.visible, "Outside click dismissed Evolution Engine")

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var packed := load("res://main.tscn") as PackedScene
	var main := await _instantiate(packed, Vector2i(1280, 900))
	var view := main.find_child("DesktopViewMenu", true, false) as MenuButton
	if not await _real_click(view, "Вид"):
		return
	var menu := view.get_popup()
	if not await _wait_visible(menu, "View menu"):
		return
	var matched := false
	for i in range(menu.item_count):
		if menu.get_item_text(i) == "Управление развитием":
			menu.set_focused_item(i)
			matched = true
			break
	if not _check(matched, "Управление развитием missing"):
		return
	await _key(KEY_ENTER)
	var runtime := main.get_node("EvolutionRuntime")
	var surface := runtime.get_node("UserControlSurface") as AuroraEvolutionUserControlSurface
	if not await _wait_visible(surface._popup, "Evolution Engine"):
		return
	await process_frame
	await process_frame
	print("EVOLUTION_REAL_GEOMETRY ", surface._popup.size)
	if not _assert_window_inside(surface._popup, Vector2i(1280, 900), "Evolution Engine"):
		return
	if not await _click_outside(surface._popup):
		return
	var state := runtime.call("status") as Dictionary
	if not _check(state.get("bound", false) and state.get("session_permission_level", -1) == 0 and surface._run_button.disabled, "Initial panel is not Level 0/read-only"):
		return
	surface._level_selector.select(1)
	if not await _ensure_target_in_scroll(surface._apply_button, "Stage Level 1") or not await _real_click(surface._apply_button, "Stage Level 1"):
		return
	if not _check(surface.status().get("pending_confirmation", false) and runtime.status().get("session_permission_level", -1) == 0, "Level changed before confirmation"):
		return
	if not await _ensure_target_in_scroll(surface._confirmation_cancel, "Cancel Level 1") or not await _real_click(surface._confirmation_cancel, "Cancel Level 1"):
		return
	if not _check(not surface.status().get("pending_confirmation", true) and runtime.status().get("session_permission_level", -1) == 0, "Cancel granted a permission"):
		return
	if not await _ensure_target_in_scroll(surface._apply_button, "Restage Level 1") or not await _real_click(surface._apply_button, "Restage Level 1"):
		return
	if not await _ensure_target_in_scroll(surface._confirmation_accept, "Confirm Level 1") or not await _real_click(surface._confirmation_accept, "Confirm Level 1"):
		return
	if not _check(runtime.status().get("session_permission_level", -1) == 1 and surface._run_button.disabled, "Confirmed Level 1 unlocked experiments or did not take"):
		return
	if not await _ensure_target_in_scroll(surface._end_button, "End session") or not await _real_click(surface._end_button, "End session"):
		return
	if not _check(runtime.status().get("session_permission_level", -1) == 0 and surface._run_button.disabled and not runtime.status().get("release_authority", true), "Ending session did not restore Level 0"):
		return
	var close := surface._popup.find_child("EvolutionClose", true, false) as Button
	if not await _ensure_target_in_scroll(close, "Evolution Engine → Закрыть") or not await _real_click(close, "Evolution Engine → Закрыть"):
		return
	if not _check(not surface._popup.visible, "Explicit close did not dismiss Evolution Engine"):
		return
	print("TRENVOQ_EVOLUTION_PANEL_REAL_INPUT_OK menu=true outside_click_stays_open=true explicit_close=true staged=true cancelled=true confirmed=true level0=true no_jobs=true")
	quit(0)
