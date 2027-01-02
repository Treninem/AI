extends SceneTree

const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")

func _init() -> void:
	call_deferred("_run")

func _size(main: Control, dimensions: Vector2i) -> void:
	root.content_scale_size = dimensions
	root.size = dimensions
	main.call("_on_viewport_resized")
	for i in range(4):
		await process_frame

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok

func _assert_message_and_composer_edge(main: Control, composer: Control, dimensions: Vector2i, label: String) -> bool:
	var message_list := main.get("message_list") as VBoxContainer
	for row in message_list.get_children():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card == null or row.is_queued_for_deletion():
			continue
		if not _require(card.get_global_rect().end.x <= dimensions.x - 8, "%s: message right edge %s exceeds viewport %s" % [label, card.get_global_rect().end.x, dimensions.x]):
			return false
	return _require(composer.get_global_rect().end.x <= dimensions.x - 8, "%s: composer right edge %s exceeds viewport %s" % [label, composer.get_global_rect().end.x, dimensions.x])

func _assert_windowed_startup_fit() -> bool:
	var minimum := Layout.MIN_DESKTOP_WINDOW
	var cases := [
		[Vector2i.ZERO, Vector2i(1440, 900), Rect2i(0, 0, 1024, 720), Rect2i(0, 0, 1024, 720)],
		[Vector2i(240, 40), Vector2i(1440, 900), Rect2i(0, 0, 1920, 1040), Rect2i(240, 40, 1440, 900)],
		[Vector2i(-1500, 100), Vector2i(1440, 900), Rect2i(-1600, 0, 1600, 900), Rect2i(-1500, 0, 1440, 900)],
		[Vector2i(3000, 600), Vector2i(1440, 900), Rect2i(1920, -100, 1280, 720), Rect2i(1920, -100, 1280, 720)],
		[Vector2i(1000, 600), Vector2i(100, 200), Rect2i(0, 0, 1024, 720), Rect2i(464, 260, 560, 460)],
		[Vector2i(200, 200), Vector2i(1440, 900), Rect2i(-500, -400, 500, 400), Rect2i(-500, -400, 560, 460)],
		[Vector2i(-50, 20), Vector2i(100, 200), Rect2i(), Rect2i(-50, 20, 560, 460)],
		[Vector2i(-800, -100), Vector2i(560, 460), Rect2i(-1024, -200, 1024, 720), Rect2i(-800, -100, 560, 460)],
	]
	for c in cases:
		var actual := Layout.fit_windowed_startup_rect(c[0], c[1], minimum, c[2])
		if not _require(actual == c[3], "Startup work-area fit mismatch: %s vs %s" % [actual, c[3]]):
			return false
	print("TRENVOQ_WINDOWED_STARTUP_WORK_AREA_OK cases=8 includes_negative_monitor_origin=true impossible_minimum_kept=true")
	return true

func _run() -> void:
	if not _assert_windowed_startup_fit():
		return
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.content_scale_size = Vector2i(1440, 900)
	root.size = Vector2i(1440, 900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	for i in range(10):
		await process_frame
	var sidebar := main.find_child("Sidebar", true, false) as Control
	var rail := main.find_child("TrenvoqSidebarIconRail", true, false) as Control
	var composer := main.find_child("TrenvoqComposerField", true, false) as Control
	var input := main.find_child("MessageInput", true, false) as TextEdit
	var voice := main.find_child("VoiceDock", true, false) as Control
	var row := main.find_child("TrenvoqTitleRow", true, false) as Control
	if not _require(root.min_size == Layout.MIN_DESKTOP_WINDOW and not root.borderless and not root.unresizable, "The root window must keep OS chrome and enforce the responsive minimum"):
		return
	if not _require(sidebar.visible and not rail.visible, "Wide chat did not start in its expanded state"):
		return
	# Execute the actual Main composer at the fitted client size from the
	# failed installed runner, not only the pure rectangle calculations.
	var fitted := Layout.fit_windowed_startup_rect(Vector2i.ZERO, Vector2i(1440, 900), Layout.MIN_DESKTOP_WINDOW, Rect2i(0, 0, 1024, 720))
	await _size(main, fitted.size)
	var fitted_client := Rect2(Vector2.ZERO, Vector2(fitted.size))
	var startup_action := main.find_child("ComposerActionButton", true, false) as Button
	var startup_mic := main.find_child("VoiceMicButton", true, false) as Control
	if not _require(startup_action != null and startup_mic != null and startup_action.is_visible_in_tree() and startup_mic.is_visible_in_tree() and startup_action.get_meta(&"composer_action_mode", "") == "voice" and fitted_client.encloses(startup_action.get_global_rect()) and fitted_client.encloses(startup_mic.get_global_rect()) and fitted_client.encloses(composer.get_global_rect()), "Fitted startup must expose the actual microphone and voice action"):
		return
	var action_rect := startup_action.get_global_rect()
	var mic_rect := startup_mic.get_global_rect()
	input.text = "Fitted startup draft"
	input.text_changed.emit()
	for i in range(4):
		await process_frame
	if not _require(startup_action.get_meta(&"composer_action_mode", "") == "send" and startup_action.get_global_rect() == action_rect and startup_mic.get_global_rect() == mic_rect, "Fitted startup must retain the same physical composer slot on typing"):
		return
	input.text = ""
	input.text_changed.emit()
	for i in range(4):
		await process_frame
	if not _require(startup_action.get_meta(&"composer_action_mode", "") == "voice" and startup_action.get_global_rect() == action_rect and startup_mic.get_global_rect() == mic_rect, "Fitted startup must restore the same physical voice slot on clearing"):
		return
	print("TRENVOQ_FITTED_STARTUP_COMPOSER_INSIDE_CLIENT_OK client=1024x720 voice_send_voice_same_physical_slot=true")
	await _size(main, Vector2i(1440, 900))
	await _size(main, Layout.MIN_DESKTOP_WINDOW)
	var inner := Rect2(Vector2.ZERO, Vector2(Layout.MIN_DESKTOP_WINDOW))
	if not _require(not sidebar.visible and rail.visible, "Small chat did not automatically collapse to its icons"):
		return
	if not _require(inner.encloses(composer.get_global_rect()) and inner.encloses(row.get_global_rect()), "Window title or composer was clipped at minimum: %s %s" % [composer.get_global_rect(), row.get_global_rect()]):
		return
	if not _require(input.size.x >= 90.0 and inner.encloses(input.get_global_rect()) and inner.encloses(voice.get_global_rect()), "Compact composer must expose text entry and voice: %s" % [input.get_global_rect()]):
		return
	input.text = "Проверка компактного ввода"
	for i in range(4):
		await process_frame
	var send := main.find_child("ComposerActionButton", true, false) as Button
	if not _require(send.is_visible_in_tree() and send.get_meta(&"composer_action_mode", "") == "send" and inner.encloses(send.get_global_rect()), "Send must remain within the small window when a draft exists"):
		return
	Layout.toggle_sidebar(main, sidebar)
	if not _require(sidebar.visible and Layout.message_bubble_budget(main, Vector2(Layout.MIN_DESKTOP_WINDOW)) > 250, "Temporary sidebar should float rather than squeeze compact chat"):
		return
	await _size(main, Vector2i(1440, 900))
	if not _require(sidebar.visible, "Automatically collapsed sidebar did not restore the expanded wide preference"):
		return
	Layout.toggle_sidebar(main, sidebar)
	await _size(main, Layout.MIN_DESKTOP_WINDOW)
	await _size(main, Vector2i(1440, 900))
	if not _require(not sidebar.visible and rail.visible, "Automatically collapsed sidebar lost the intentionally collapsed wide preference"):
		return
	main.call("_add_message_card", {"role": "user", "content": "Как дела?"})
	await _size(main, Layout.MIN_DESKTOP_WINDOW)
	if not _assert_message_and_composer_edge(main, composer, Layout.MIN_DESKTOP_WINDOW, "fresh chat"):
		return
	await _size(main, Vector2i(1440, 900))
	for i in range(7):
		main.call("_add_message_card", {"role": "assistant", "content": ("Длинный ответ с кнопками рядом. " + "На другой строке есть текст. ").repeat(12)})
	main.call("_add_message_card", {"role": "user", "content": "Как дела?"})
	for width: int in [560, 600, 960, 1440, 560]:
		var dims := Vector2i(width, 460)
		await _size(main, dims)
		if not _assert_message_and_composer_edge(main, composer, dims, "populated"):
			return
	print("TRENVOQ_POPULATED_WINDOW_RIGHT_GAP_OK")
	print("TRENVOQ_RESPONSIVE_WINDOW_SMOKE_OK min=560x460 compact_click_targets=true wide_preference_restored=true")
	quit(0)
