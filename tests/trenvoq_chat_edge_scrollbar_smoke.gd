extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _frames(count := 5) -> void:
	for frame in count:
		await process_frame

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)

func _wheel(point: Vector2, button: MouseButton) -> void:
	_button(point, button, true)
	_button(point, button, false)

func _button(point: Vector2, button: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = button
	event.pressed = pressed
	root.push_input(event)

func _measure_user_frame_gap(content: VBoxContainer, scroll: ScrollContainer, rail: VScrollBar, context: String) -> float:
	var largest_user: PanelContainer
	for row in content.get_children():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card != null and card.get_meta(&"author_is_user", false) and not card.is_queued_for_deletion():
			largest_user = card
	if largest_user == null:
		_expect(false, "Expected visible wide user bubble at %s." % context)
		return -1.0
	var rect := largest_user.get_global_rect()
	var style := largest_user.get_theme_stylebox(&"panel") as StyleBoxFlat
	if style == null or style.border_width_right <= 0 or style.shadow_size <= 0 or not rect.intersects(scroll.get_global_rect()):
		_expect(false, "Must test the actual, visible violet user frame and glow at %s." % context)
		return -1.0
	var outward := style.expand_margin_right
	outward += maxf(0.0, style.shadow_size + style.shadow_offset.x)
	if style.anti_aliasing:
		outward += style.anti_aliasing_size
	var gap := rail.get_global_rect().position.x - rect.end.x - outward
	_expect(gap >= 1.0, "Purple user frame/glow overlaps the rail at %s (gap=%s)." % [context, gap])
	return gap

func _resize_exact(dimensions: Vector2i) -> bool:
	root.size = dimensions
	var deadline := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < deadline:
		if root.size == dimensions and Vector2i(root.get_visible_rect().size) == dimensions:
			await _frames()
			if root.size == dimensions and Vector2i(root.get_visible_rect().size) == dimensions:
				return true
		await process_frame
	_expect(false, "Resize did not settle: requested=%s window=%s viewport=%s." % [dimensions, root.size, root.get_visible_rect()])
	return false

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", true)
	root.content_scale_size = Vector2i.ZERO
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await _frames()
	if not OS.get_name() == "Windows":
		_expect(Chrome.install(main), "Custom Windows caption and resize grips must install.")
	await _frames()
	# Size the already borderless client. A native bordered startup window can
	# be clamped differently from the same size requested after chrome install.
	var wide := Vector2i(1465, 800)
	if DisplayServer.get_name() != "headless":
		var work_area := DisplayServer.screen_get_usable_rect(root.current_screen)
		if work_area.size.x < 861 or work_area.size.y < 540:
			push_error("Desktop too small for the 859/860/861 breakpoint checks: %s." % work_area)
			quit(1)
			return
		wide = wide.min(work_area.size)
		root.position = work_area.position
	if not await _resize_exact(wide):
		quit(1)
		return
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Scrollbar smoke")
	chats.add_message("user", "Короткое сообщение")
	main.call("_render_active_chat")
	await _frames()
	var scroll := main.get("message_scroll") as ScrollContainer
	var margin := scroll.get_parent() as MarginContainer
	var rail := margin.get_node_or_null("TrenvoqChatScrollOverlay/TrenvoqChatScrollbar") as VScrollBar
	if rail == null:
		push_error("Missing desktop external scrollbar")
		quit(1)
		return
	_expect(not rail.is_visible_in_tree(), "Scrollbar must stay hidden on a short chat.")
	var content := main.get("message_list") as VBoxContainer
	var original_x := content.get_global_rect().position.x
	var original_width := content.size.x
	var field := main.find_child("TrenvoqComposerField", true, false) as Control
	var composer_before := field.get_global_rect()
	var sidebar := main.find_child("Sidebar", true, false) as Control
	var sidebar_initial := sidebar.visible
	print("TRENVOQ_RAIL_COMPOSER_BASELINE window=", root.size, " viewport=", root.get_visible_rect().size, " sidebar=", sidebar_initial, " composer=", composer_before)
	for i in 45:
		chats.add_message("assistant", "%s: %s" % [i, "строка ответа\n".repeat(4)])
	chats.add_message("user", "ДлинноеНеразрывноеСообщение".repeat(12))
	main.call("_render_active_chat")
	await _frames(12)
	_expect(is_equal_approx(content.size.x, original_width) and is_equal_approx(content.get_global_rect().position.x, original_x) and field.get_global_rect().is_equal_approx(composer_before),
		"Introducing overflow must not move the conversation or composer: expected=%s actual=%s window=%s." % [composer_before, field.get_global_rect(), root.size])
	var min_user_gap := INF
	var toggle := main.find_child("DesktopSidebarToggle", true, false) as Button
	for dimensions in [wide, Vector2i(861, 540), Vector2i(860, 540), Vector2i(859, 540), Vector2i(560, 460), wide]:
		if not await _resize_exact(dimensions):
			quit(1)
			return
		scroll.scroll_vertical = int(rail.max_value)
		await _frames()
		var width: int = dimensions.x
		var right_gap := root.get_visible_rect().end.x - rail.get_global_rect().end.x
		_expect(rail.is_visible_in_tree() and is_equal_approx(right_gap, Chrome.RESIZE_EDGE_WIDTH) and rail.size.x >= 12.0, "Scrollbar must be at the right edge at width %s (gap=%s)." % [width, right_gap])
		_expect(not content.get_global_rect().intersects(rail.get_global_rect()), "New rail must not cover chat text or cards at width %s." % width)
		_expect(not field.get_global_rect().intersects(rail.get_global_rect()), "Rail must not overlap composer at width %s." % width)
		_expect(rail.max_value > rail.page, "An overflowing native ScrollContainer must have a scrollbar range.")
		min_user_gap = minf(min_user_gap, _measure_user_frame_gap(content, scroll, rail, "%s %s" % [dimensions, "expanded" if sidebar.visible else "compact"]))
		var sidebar_was_open := sidebar.visible
		toggle.pressed.emit()
		await _frames()
		_expect(sidebar.visible != sidebar_was_open, "Sidebar must exercise both compact and expanded/peek modes at %s." % dimensions)
		scroll.scroll_vertical = int(rail.max_value)
		await _frames()
		min_user_gap = minf(min_user_gap, _measure_user_frame_gap(content, scroll, rail, "%s %s" % [dimensions, "expanded/peek" if sidebar.visible else "compact"]))
		toggle.pressed.emit()
		await _frames()
	var original_page := rail.page
	var original_max := rail.max_value
	scroll.scroll_vertical = 40
	await _frames()
	_expect(is_equal_approx(rail.value, 40.0), "Native scroll should update the edge scrollbar.")
	rail.value = 120
	await _frames()
	_expect(scroll.scroll_vertical == 120, "Edge scrollbar must update the native container.")
	_expect(is_equal_approx(rail.max_value, original_max) and is_equal_approx(rail.page, original_page), "Scrolling must not alter shared max/page.")
	var wheel_point := scroll.get_global_rect().get_center()
	_wheel(wheel_point, MOUSE_BUTTON_WHEEL_DOWN)
	await _frames()
	_expect(scroll.scroll_vertical > 120, "Wheel over the conversation must still scroll.")
	var old_value := scroll.scroll_vertical
	var edge := rail.get_global_rect()
	_wheel(Vector2(edge.end.x - 1, edge.get_center().y), MOUSE_BUTTON_WHEEL_DOWN)
	await _frames()
	_expect(scroll.scroll_vertical > old_value, "Wheel over the rightmost pixel of the rail must scroll.")
	old_value = scroll.scroll_vertical
	_wheel(Vector2(edge.end.x + 1, edge.get_center().y), MOUSE_BUTTON_WHEEL_DOWN)
	await _frames()
	_expect(scroll.scroll_vertical == old_value, "The remaining window inset must not catch rail wheel input.")
	rail.value = rail.min_value
	await _frames()
	var top := rail.get_global_rect().position + Vector2(rail.size.x * 0.5, 12.0)
	var motion := InputEventMouseMotion.new()
	motion.position = top + Vector2(0, 130)
	motion.relative = Vector2(0, 130)
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	_button(top, MOUSE_BUTTON_LEFT, true)
	root.push_input(motion)
	_button(motion.position, MOUSE_BUTTON_LEFT, false)
	await _frames()
	_expect(scroll.scroll_vertical > 0, "Dragging the edge scrollbar must move the native scroll.")
	chats.create_chat("Scrollbar hidden on short chat")
	chats.add_message("user", "Короткое сообщение")
	main.call("_render_active_chat")
	await _frames(12)
	_expect(not rail.is_visible_in_tree(), "Switching back to a short chat must hide the rail.")
	var composer_after := field.get_global_rect()
	print("TRENVOQ_RAIL_COMPOSER_RESTORED window=", root.size, " viewport=", root.get_visible_rect().size, " sidebar=", sidebar.visible, " composer=", composer_after)
	_expect(sidebar.visible == sidebar_initial and is_equal_approx(content.size.x, original_width) and is_equal_approx(content.get_global_rect().position.x, original_x),
		"Conversation and sidebar must restore their initial geometry at the same width.")
	_expect(composer_after.is_equal_approx(composer_before),
		"Composer geometry must survive overflow and width changes: expected=%s actual=%s window=%s." % [composer_before, composer_after, root.size])
	if not _failed:
		print("TRENVOQ_CHAT_EDGE_SCROLLBAR_OK widths=%s,861,860,859,560 min_window=560x460 inset=8 min_user_frame_glow_gap=%s overflow=true wheel=true drag=true" % [wide.x, min_user_gap])
	main.queue_free()
	await _frames()
	quit(1 if _failed else 0)
