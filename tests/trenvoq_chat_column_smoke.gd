extends SceneTree

const Preview = preload("res://scripts/trenvoq_window_chrome_preview.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1900, 980)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	for frame in 4:
		await process_frame
	Preview.install(main)
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Проверка центральной колонки")
	chats.add_message("user", "Что изменилось в интерфейсе?")
	chats.add_message("assistant", "Ответы теперь идут без подложки, а твои сообщения остаются в фиолетовой рамке. Поле ввода и текст выровнены по одной центральной колонке.", [], {"composer_activity": ["Открываю сайт: example.org"]})
	main.call("_render_active_chat")
	for frame in 8:
		await process_frame
	var field := main.find_child("TrenvoqComposerField", true, false) as Control
	var messages := main.find_child("MessagesMargin", true, false) as MarginContainer
	var tint := main.find_child("TrenvoqChatPaneTint", true, false) as ColorRect
	if tint == null or tint.color.a <= 0.0 or tint.color.a >= 1.0 or not _has_chat_pane_edges(tint, messages.get_parent() as Control):
		push_error("Tint must be translucent and restricted to the chat pane.")
		quit(1)
		return
	var rows := main.get("message_list") as VBoxContainer
	var cards: Array[PanelContainer] = []
	for row in rows.get_children():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card != null and not row.is_queued_for_deletion():
			cards.append(card)
	var status := main.find_child("MainStatus", true, false) as Label
	var badge := main.find_child("CurrentModeSymbol", true, false) as TextureRect
	if cards.size() != 2 or not cards[1].get_theme_stylebox(&"panel") is StyleBoxEmpty or cards[0].get_theme_stylebox(&"panel") is StyleBoxEmpty:
		push_error("Only assistant is transparent.")
		quit(1)
		return
	var user := cards[0].get_global_rect()
	var ai := cards[1].find_child("MessageContent", true, false) as RichTextLabel
	var chat_rect := field.get_global_rect()
	if absf(chat_rect.size.x - 736.0) > 3 or absf(ai.get_global_rect().position.x - chat_rect.position.x) > 3 or absf(user.end.x - chat_rect.end.x) > 20 or ai.get_theme_font_size(&"normal_font_size") != 14:
		push_error("Layout: %s %s %s %s" % [chat_rect, ai.get_global_rect(), user, messages.get_global_rect()])
		quit(1)
		return
	var status_font := status.get_theme_font(&"font")
	var status_px := status.get_theme_font_size(&"font_size")
	var baseline := roundf(status.get_global_rect().get_center().y - status_font.get_height(status_px) * 0.5 + status_font.get_ascent(status_px))
	if not is_equal_approx(tint.get_global_rect().position.y, baseline) or badge.get_global_rect().position.y <= baseline:
		push_error("The tint must start at the status baseline and contain the mode label.")
		quit(1)
		return
	if badge.get_global_rect().intersects(status.get_global_rect()):
		push_error("Status and mode overlap: %s %s" % [status.get_global_rect(), badge.get_global_rect()])
		quit(1)
		return
	var sidebar := main.find_child("Sidebar", true, false) as Control
	var sidebar_toggle := main.find_child("DesktopSidebarToggle", true, false) as Button
	var open_left := tint.get_global_rect().position.x
	sidebar_toggle.pressed.emit()
	for frame in 5:
		await process_frame
	if sidebar.visible or tint.get_global_rect().position.x >= open_left or not _has_chat_pane_edges(tint, messages.get_parent() as Control):
		push_error("Collapsed sidebar must move the tint boundary and give space back to the chat.")
		quit(1)
		return
	sidebar_toggle.pressed.emit()
	for frame in 5:
		await process_frame
	if not sidebar.visible or not is_equal_approx(tint.get_global_rect().position.x, open_left):
		push_error("Expanded sidebar must restore the tint boundary.")
		quit(1)
		return
	var folder := OS.get_environment("TRENVOQ_COLUMN_CAPTURE_DIR")
	if not folder.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		if img.save_png(folder.path_join("TRENVOQ-центральная-колонка.png")) != OK:
			quit(1)
			return
	var motion := folder.path_join("motion") if not folder.is_empty() and DisplayServer.get_name() != "headless" else ""
	if not motion.is_empty():
		DirAccess.make_dir_recursive_absolute(motion)
		if not await _capture_motion(motion, 0, 3):
			quit(1)
			return
	chats.add_message("user", "Открой example.org")
	main.call("_render_active_chat")
	for frame in 3:
		await process_frame
	main.call("_begin_composer_request", true)
	main.emit_signal("ai_working_started", "AI_WORKING")
	var line := main.find_child("DesktopThinkingActivity", true, false) as Label
	var dots := main.find_child("DesktopThinkingDots", true, false) as Label
	if not line.is_visible_in_tree() or line.text != "Ход работы" or dots.text.is_empty():
		push_error("Waiting row and animation not visible")
		quit(1)
		return
	if not motion.is_empty() and not await _capture_motion(motion, 3, 7):
		quit(1)
		return
	main.call("_record_web_activity", "example.org")
	var disclosure := main.find_child("DesktopThinkingDisclosure", true, false) as Button
	if main.find_child("DesktopActivityDisclosure", true, false) != null:
		push_error("A completed answer must have no activity row, even when it contains a recorded step.")
		quit(1)
		return
	if not line.visible or line.text != "Ход работы" or not disclosure.is_visible_in_tree() or (disclosure.get_node("ActivityChevron") as Label).text != "›" or dots.text.is_empty() or not rows.is_ancestor_of(disclosure):

		push_error("Tracked website must replace status, not dots")
		quit(1)
		return
	for frame in 3:
		await process_frame
	if line.get_global_rect().position.x <= dots.get_global_rect().end.x or absf(line.get_global_rect().get_center().y - dots.get_global_rect().get_center().y) > 2.0 or line.get_global_rect().size.x < 55.0 or disclosure.get_global_rect().size.x < 18.0:
		push_error("Live action belongs immediately right of the dots on the same row.")
		quit(1)
		return
	if not folder.is_empty() and DisplayServer.get_name() != "headless":
		await create_timer(0.35).timeout
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png(folder.path_join("TRENVOQ-ход-работы.png")) != OK:
			quit(1)
			return
	var details := main.find_child("DesktopThinkingDetails", true, false) as Label
	if details == null or details.is_visible_in_tree() or details.text != "Открываю сайт: example.org":
		push_error("Collapsed progress must hide the actual step.")
		quit(1)
		return
	if not motion.is_empty() and not await _capture_motion(motion, 10, 7):
		quit(1)
		return
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = false
	line.gui_input.emit(click)
	if not details.is_visible_in_tree() or (disclosure.get_node("ActivityChevron") as Label).text != "⌄":
		push_error("Clicking the arrow must reveal the real step.")
		quit(1)
		return
	if not folder.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png(folder.path_join("TRENVOQ-шаги-раскрыты.png")) != OK:
			quit(1)
			return
	if not motion.is_empty() and not await _capture_motion(motion, 17, 8):
		quit(1)
		return
	main.emit_signal("ai_working_finished")
	if line.is_visible_in_tree():
		push_error("Final response must hide the animation.")
		quit(1)
		return
	if not motion.is_empty():
		chats.add_message("assistant", "Тестовый шаг завершён.", [], {"composer_activity": ["Открываю сайт: example.org"]})
		main.call("_render_active_chat")
		if main.find_child("DesktopActivityDisclosure", true, false) != null or line.is_visible_in_tree():
			push_error("No activity indicator may remain after the final answer is rendered.")
			quit(1)
			return
		if not await _capture_motion(motion, 25, 7):
			quit(1)
			return
	print("TRENVOQ_CHAT_COLUMN_PASS field=%s text_x=%s user_right=%s" % [chat_rect, ai.get_global_rect().position.x, user.end.x])
	quit(0)


func _has_chat_pane_edges(tint: Control, pane: Control) -> bool:
	var a := tint.get_global_rect()
	var b := pane.get_global_rect()
	return is_equal_approx(a.position.x, b.position.x) and is_equal_approx(a.end.x, b.end.x) and is_equal_approx(a.end.y, b.end.y)

func _capture_motion(folder: String, first: int, count: int) -> bool:
	for i in range(first, first + count):
		await create_timer(0.055).timeout
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		frame.resize(1140, 588, Image.INTERPOLATE_LANCZOS)
		if frame.save_jpg(folder.path_join("frame-%03d.jpg" % i), 0.88) != OK:
			push_error("Could not save an activity animation verification frame.")
			return false
	return true
