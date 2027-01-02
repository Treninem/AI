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

func _run() -> void:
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
