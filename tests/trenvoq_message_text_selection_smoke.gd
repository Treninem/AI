extends SceneTree

var _failed := false
var _owns_clipboard := false
var _original_clipboard := ""
const USER_LINES := ["Мой текст", "Первая фраза", "Эту третью строку не копировать"]
const AI_LINES := ["Точный ответ", "Вторая фраза", "Эта третья строка остаётся"]
const DRAFT := "Черновик остаётся в поле"

func _initialize() -> void:
	_run.call_deferred()

func _frames(count := 5) -> void:
	for frame in count:
		await process_frame

func _expect(condition: bool, details: String) -> void:
	if not condition:
		_failed = true
		push_error(details)

func _expect_clipboard(expected: String, marker: String) -> void:
	var actual := DisplayServer.clipboard_get()
	# Godot's Windows CF_UNICODETEXT clipboard converts LF to CRLF.
	var normalized := actual.replace("\r\n", "\n") if OS.get_name() == "Windows" else actual
	# Only length and newline counts are recorded; do not dump clipboard text.
	var diagnostic := "%s; expected length=%d raw clipboard length=%d CRLF pairs=%d" % [marker, expected.length(), actual.length(), actual.count("\r\n")]
	_expect(normalized == expected, diagnostic)
	if expected.contains("\n"):
		print("TRENVOQ_CLIPBOARD_LINE_ENDINGS ", diagnostic)

func _finish(code: int) -> void:
	if _owns_clipboard:
		DisplayServer.clipboard_set(_original_clipboard)
		_owns_clipboard = false
	quit(code)

func _mouse_button(point: Vector2, button: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = point
	event.pressed = pressed
	if pressed and button == MOUSE_BUTTON_LEFT:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event)

func _drag(from: Vector2, to: Vector2) -> void:
	# RichTextLabel reads the display cursor on motion and updates selection
	# from a timer while the press is held. Synthetic coordinates alone do
	# not move that cursor, and immediately releasing misses the timer.
	root.warp_mouse(from)
	await _frames(2)
	_mouse_button(from, MOUSE_BUTTON_LEFT, true)
	root.warp_mouse(to)
	await _frames(2)
	var event := InputEventMouseMotion.new()
	event.position = to
	event.relative = to - from
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event)
	await create_timer(0.15).timeout
	_mouse_button(to, MOUSE_BUTTON_LEFT, false)

func _copy_key() -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = KEY_C
		event.physical_keycode = KEY_C
		event.ctrl_pressed = true
		event.pressed = pressed
		root.push_input(event)

func _select_label(label: RichTextLabel, lines: Array, marker: String, has_clipboard: bool) -> void:
	var rect := label.get_global_rect()
	var font := label.get_theme_font(&"normal_font")
	var size := label.get_theme_font_size(&"normal_font_size")
	var line_half := font.get_height(size) * 0.5
	var finish_x := font.get_string_size(lines[1], HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var from := rect.position + Vector2(0.5, label.get_line_offset(0) + line_half)
	var to := rect.position + Vector2(finish_x + 2.0, label.get_line_offset(1) + line_half)
	_expect(label.get_line_count() == 3 and rect.has_point(from) and rect.has_point(to), "Selection test coordinates off label %s: %s %s %s" % [marker, rect, from, to])
	if not has_clipboard:
		_mouse_button(from, MOUSE_BUTTON_LEFT, true)
		_mouse_button(from, MOUSE_BUTTON_LEFT, false)
		await _frames()
		_expect(label.has_focus(), "Headless pointer click could not focus the selectable label: %s." % marker)
		return
	DisplayServer.clipboard_set("TRENVOQ_CLIPBOARD_UNCHANGED")
	await _drag(from, to)
	await _frames()
	var expected: String = lines[0] + "\n" + lines[1]
	var selected := label.get_selected_text()
	# The platform caret may land immediately before or after the second
	# line break; either must exclude every character of the third line.
	_expect(label.has_focus() and (selected == expected or selected == expected + "\n"),
		"Pointer drag must isolate the first two Russian lines (%s), actual: %s" % [marker, selected])
	_copy_key()
	await _frames()
	_expect(not selected.is_empty(), "A fragment must still be selected before the clipboard check.")
	_expect_clipboard(selected, "Ctrl+C copies the exact selected fragment (%s)" % marker)

func _selection_action(main: Control) -> Button:
	return main.get_node_or_null("TrenvoqSelectionAddDraft") as Button

func _expect_draft_action(main: Control, label: RichTextLabel, is_user: bool, has_clipboard: bool) -> void:
	if not has_clipboard:
		# Portable composition proof only. The native branch above instead
		# supplies the precise fragment created by a real viewport drag.
		label.select_all()
		var start := label.get_global_rect().get_center()
		main.call("_show_desktop_selection_action", start, start, main.get("_desktop_selection_epoch"))
		await _frames()
	var action := _selection_action(main)
	if is_user:
		_expect(action == null or not action.visible, "User message selection must not offer a quote action.")
		return
	if action == null or not action.is_visible_in_tree():
		_expect(false, "Assistant selection must offer Добавить в черновик.")
		return
	var scroll := main.get("message_scroll") as ScrollContainer
	_expect(scroll.get_global_rect().encloses(action.get_global_rect()) and not action.disabled and action.text == "Добавить в черновик",
		"Selection action must fit inside the conversation and be actionable.")
	var selection := label.get_selected_text()
	var input := main.get("input") as TextEdit
	var chats := main.get("chats") as ChatStore
	input.text = DRAFT
	var attachments := [{"name": "fixture.txt", "size": 6}]
	main.set("pending_attachments", attachments.duplicate(true))
	var before: Array = chats.get_active_chat().get("messages", []).duplicate(true)
	var point := action.get_global_rect().get_center()
	_mouse_button(point, MOUSE_BUTTON_LEFT, true)
	_mouse_button(point, MOUSE_BUTTON_LEFT, false)
	await _frames()
	var preview := main.find_child("DesktopReplyPreview", true, false) as Control
	var quote := main.find_child("DesktopReplyQuote", true, false) as Label
	_expect(main.get("_desktop_reply_quote") == selection and not selection.is_empty() and preview != null and preview.is_visible_in_tree()
		and quote != null and quote.tooltip_text == selection, "Clicking draft action must stage the exact selected fragment.")
	_expect(input.text == DRAFT and main.get("pending_attachments") == attachments
		and chats.get_active_chat().get("messages", []) == before and not bool(main.get("request_busy")),
		"Quoting selection must not change draft, attachments, message history or start a request.")
	_expect(input.has_focus() and not action.visible, "After staging the draft must be focused and the selection action hidden.")
	var dismiss := main.find_child("DesktopReplyDismiss", true, false) as Button
	if dismiss != null:
		dismiss.pressed.emit()
	_expect(main.get("_desktop_reply_quote").is_empty() and (preview == null or not preview.visible), "The existing dismiss action must clear the quote and preview.")
	main.set("pending_attachments", [])

func _check_draft_hide_and_limit(main: Control, chats: ChatStore, scroll: ScrollContainer) -> void:
	chats.create_chat("Закрытие команды выбора")
	chats.add_message("assistant", "Короткий ответ")
	main.call("_render_active_chat")
	await _frames(8)
	var label := _find_bubble(main, false)
	if label == null:
		_expect(false, "Missing assistant label for dismissal proof.")
		return
	# Programmatic selection sets up specific dismissal and size-limit paths;
	# it does not replace the real native pointer gesture tested separately.
	label.grab_focus()
	label.select_all()
	var point := label.get_global_rect().get_center()
	main.call("_show_desktop_selection_action", point, point, main.get("_desktop_selection_epoch"))
	var action := _selection_action(main)
	if action == null or not action.visible:
		_expect(false, "Could not stage an open quote action to test dismissal.")
		return
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	root.push_input(escape)
	await _frames()
	_expect(not action.visible, "Escape hides the selection action.")
	label.grab_focus()
	label.select_all()
	main.call("_show_desktop_selection_action", point, point, main.get("_desktop_selection_epoch"))
	_expect(action.visible, "Quote action can reopen after Escape.")
	_mouse_button(Vector2(50, 180), MOUSE_BUTTON_LEFT, true)
	_mouse_button(Vector2(50, 180), MOUSE_BUTTON_LEFT, false)
	await _frames()
	_expect(not action.visible, "Clicking away from the quote and selection dismisses the action.")
	label.grab_focus()
	label.select_all()
	main.call("_show_desktop_selection_action", point, point, main.get("_desktop_selection_epoch"))
	_expect(action.visible, "Quote action can reopen after a click-away.")
	chats.create_chat("Длинное выделение")
	var oversized := "С".repeat(4001)
	chats.add_message("assistant", oversized)
	main.call("_render_active_chat")
	await _frames(10)
	_expect(not action.visible, "Switching chats dismisses the stale action.")
	label = _find_bubble(main, false)
	if label == null:
		_expect(false, "Missing assistant label for size-limit proof.")
		return
	label.grab_focus()
	label.select_all()
	point = label.get_global_rect().intersection(scroll.get_global_rect()).get_center()
	main.call("_show_desktop_selection_action", point, point, main.get("_desktop_selection_epoch"))
	_expect(label.get_selected_text() == oversized and action.visible and action.disabled and action.text.contains("4000"),
		"A selection beyond the existing limit must show an explicit bound and not offer a truncated quote.")
	main.call("_add_desktop_selection_to_draft")
	_expect(main.get("_desktop_reply_quote").is_empty(), "An oversized selection may not be silently truncated into the draft.")

func _find_bubble(main: Control, user: bool) -> RichTextLabel:
	for row in (main.get("message_list") as VBoxContainer).get_children():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card != null and not row.is_queued_for_deletion() and bool(card.get_meta(&"author_is_user", false)) == user:
			return card.find_child("MessageContent", true, false) as RichTextLabel
	return null

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.content_scale_size = Vector2i.ZERO
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	# The unrelated Computer overlay asynchronously polls its Windows service
	# during startup. This test owns only chat, so keep that fixture service
	# out of the tree and do not leave a pending request on test shutdown.
	var computer_overlay := main.get_node_or_null("ComputerOverlay")
	if computer_overlay != null:
		var client := computer_overlay.get("computer") as Node
		if client != null and client.get_parent() == null:
			client.free()
		computer_overlay.free()
	root.add_child(main)
	await _frames()
	var has_clipboard := DisplayServer.get_name() != "headless"
	if has_clipboard:
		_original_clipboard = DisplayServer.clipboard_get()
		_owns_clipboard = true
	var chats := main.get("chats") as ChatStore
	var input := main.get("input") as TextEdit
	var scroll := main.get("message_scroll") as ScrollContainer
	chats.create_chat("Нативный выбор текста")
	chats.add_message("user", "\n".join(USER_LINES))
	chats.add_message("assistant", "\n".join(AI_LINES))
	main.call("_render_active_chat")
	await _frames(10)
	var wide := Vector2i(1050, 620)
	if has_clipboard:
		wide = wide.min(DisplayServer.screen_get_usable_rect(root.current_screen).size)
	_expect(wide.x >= 861, "A wide window above sidebar collapse threshold is required.")
	for dimensions in [wide, Vector2i(560, 460)]:
		root.size = dimensions
		await _frames(10)
		var user := _find_bubble(main, true)
		var assistant := _find_bubble(main, false)
		if user == null or assistant == null:
			push_error("Missing one of the two rendered roles.")
			_finish(1)
			return
		_expect(user.selection_enabled and assistant.selection_enabled, "Both rendered roles must enable selection.")
		for details in [[user, USER_LINES, "user"], [assistant, AI_LINES, "assistant"]]:
			var label := details[0] as RichTextLabel
			var target_y := label.get_global_rect().position.y - scroll.get_global_rect().position.y
			scroll.scroll_vertical = clampi(scroll.scroll_vertical + roundi(target_y) - 8, 0, int(scroll.get_v_scroll_bar().max_value))
			await _frames()
			_expect(scroll.get_global_rect().encloses(label.get_global_rect()), "Label must not be clipped during the pointer proof at width %s." % dimensions.x)
			await _select_label(label, details[1], "%s %s" % [details[2], dimensions.x], has_clipboard)
			await _expect_draft_action(main, label, details[2] == "user", has_clipboard)
		input.text = DRAFT
		input.grab_focus()
		input.select(0, 0, 0, 8)
		_copy_key()
		await _frames()
		_expect(input.has_focus() and input.text == DRAFT and input.get_selected_text() == DRAFT.left(8), "Composer selection and draft must be untouched.")
		if has_clipboard:
			_expect_clipboard(DRAFT.left(8), "Ctrl+C keeps the composer selection")
		input.clear()
	var copy := main.find_child("AssistantCopyAnswer", true, false) as Button
	_expect(copy != null and not copy.disabled, "Separate full-answer copy action must still exist.")
	if has_clipboard and copy != null:
		copy.pressed.emit()
		_expect_clipboard("\n".join(AI_LINES), "Separate copy button still copies the entire answer")
	for index in 16:
		chats.add_message("assistant", "Прокручиваемая строка %s" % index)
	main.call("_render_active_chat")
	await _frames(10)
	var rows := main.get("message_list") as VBoxContainer
	var last_label: RichTextLabel
	for row in rows.get_children():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card != null and not row.is_queued_for_deletion():
			last_label = card.find_child("MessageContent", true, false) as RichTextLabel
	if last_label == null:
		push_error("Missing visible label in wheel proof.")
		_finish(1)
		return
	var before := scroll.scroll_vertical
	var point := last_label.get_global_rect().get_center()
	_expect(before > 0 and scroll.get_global_rect().has_point(point), "Wheel test requires a visible selectable message in a scrolled transcript.")
	_mouse_button(point, MOUSE_BUTTON_WHEEL_UP, true)
	_mouse_button(point, MOUSE_BUTTON_WHEEL_UP, false)
	await _frames()
	_expect(scroll.scroll_vertical < before, "Wheel over selectable text must scroll the transcript.")
	await _check_draft_hide_and_limit(main, chats, scroll)
	if not _failed:
		if has_clipboard:
			print("TRENVOQ_MESSAGE_TEXT_SELECTION_OK roles=2 widths=%s,420 russian_multiline=true pointer_drag=true ctrl_c=true clipboard=true wheel=true draft_quote=true dismissal=true bound=true" % wide.x)
		else:
			print("TRENVOQ_MESSAGE_TEXT_SELECTION_HEADLESS roles=2 widths=%s,420 click_focus=true composer_selection=true pointer_drag=false clipboard=false wheel=true draft_quote=true dismissal=true bound=true" % wide.x)
	_finish(1 if _failed else 0)
