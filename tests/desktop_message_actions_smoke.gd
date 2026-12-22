extends SceneTree

const QUOTE := "Выбранный ответ: уточните, что сделать дальше."

func _init() -> void:
	call_deferred("_run")

func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
	return condition

func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.size = Vector2i(1671, 941)
	root.content_scale_size = Vector2i(1671, 941)
	var scene := load("res://main.tscn") as PackedScene
	var main := scene.instantiate() as Control
	root.add_child(main)
	await create_timer(0.35).timeout
	var store := main.get("chats") as ChatStore
	var message_list := main.find_child("MessageList", true, false) as VBoxContainer
	var field := main.find_child("MessageInput", true, false) as TextEdit
	store.create_chat()
	store.add_message("user", "Начальное сообщение")
	var assistant_id := store.add_message("assistant", QUOTE)
	store.set_message_feedback(assistant_id, 1)
	main.call("_render_active_chat")
	await process_frame
	await process_frame
	var feedback_rows := main.find_children("FeedbackControls*", "HBoxContainer", true, false)
	var feedback := feedback_rows.front() as HBoxContainer if not feedback_rows.is_empty() else null
	var reply := main.find_child("ReplyToAssistantMessage", true, false) as Button
	if not _require(feedback != null and reply != null and field != null,
		"Desktop actions or composer are missing"):
		quit(1)
		return
	var card := reply.get_parent().get_node("MessageCard") as PanelContainer
	var rating := feedback.get_node_or_null("AssistantRatingMenu") as MenuButton
	var copy := feedback.get_node_or_null("AssistantCopyAnswer") as Button
	var speak := feedback.get_node_or_null("AssistantSpeakAnswer") as Button
	if not _require(rating != null and copy != null and speak != null,
		"Desktop reply must offer unified rating, copy and speak"):
		quit(1)
		return
	var passed := _require(feedback.get_parent().name == &"TrenvoqFeedbackInset" and feedback.get_parent().get_parent() == message_list and not card.is_ancestor_of(feedback)
		and feedback.get_global_rect().position.y >= card.get_global_rect().end.y - 0.5
		and feedback.get_global_rect().position.y <= card.get_global_rect().end.y + 5.0
		and rating.get_global_rect().position.x >= copy.get_global_rect().end.x
		and speak.get_global_rect().position.x >= rating.get_global_rect().end.x
		and reply.get_global_rect().position.x >= card.get_global_rect().end.x,
		"Desktop layout must put answer tools below the card and reply outside right")
	passed = _require(rating.icon.resource_path.ends_with("/icon_rating_pair_owner.png")
		and rating.get_popup().get_item_icon(0).resource_path.ends_with("/icon_rating_like_flat.svg")
		and rating.get_popup().get_item_icon(1).resource_path.ends_with("/icon_rating_dislike_flat.svg")
		and copy.icon.resource_path.ends_with("/icon_copy.svg")
		and speak.icon.resource_path.ends_with("/icon_speaker.svg")
		and reply.icon.resource_path.ends_with("/icon_reply.svg"),
		"Actions do not use the approved transparent kit glyphs") and passed

	var forward := main.find_child("ForwardAssistantMessage", true, false) as MenuButton
	var dots := main.find_child("DesktopThinkingDots", true, false) as Label
	var dots_timer := main.get("_desktop_thinking_timer") as Timer
	passed = _require(forward != null and forward.icon.resource_path.ends_with("/icon_forward.svg")
		and absf(reply.get_global_rect().position.x - card.get_global_rect().end.x - 3.0) <= 1.0
		and absf(forward.get_global_rect().position.x - reply.get_global_rect().end.x - 3.0) <= 1.0
		and absf(forward.get_global_rect().get_center().y - reply.get_global_rect().get_center().y) <= 1.0
		and forward.size == reply.size and forward.focus_mode == Control.FOCUS_ALL
		and forward.get_theme_stylebox(&"normal") is StyleBoxEmpty
		and forward.get_theme_stylebox(&"hover") is StyleBoxEmpty
		and forward.get_theme_stylebox(&"pressed") is StyleBoxEmpty
		and rating.get_theme_stylebox(&"normal") is StyleBoxEmpty
		and copy.get_theme_stylebox(&"normal") is StyleBoxEmpty
		and speak.get_theme_stylebox(&"normal") is StyleBoxEmpty
		and reply.get_theme_stylebox(&"normal") is StyleBoxEmpty,
		"Forward is on the outside and votes/reply must not have a frame") and passed
	if forward != null:
		passed = _require(reply.modulate.a == 0.0 and forward.modulate.a == 0.0
			and reply.mouse_filter == Control.MOUSE_FILTER_IGNORE,
			"Reply and forward must be invisible by default") and passed
		main.call("_update_desktop_message_hover", card.get_global_rect().get_center())
		passed = _require(reply.modulate.a == 1.0 and forward.modulate.a == 1.0
			and forward.mouse_filter == Control.MOUSE_FILTER_STOP,
			"Hovering the assistant bubble must reveal both adjacent actions") and passed
		main.call("_update_desktop_message_hover", Vector2(-1, -1))
		passed = _require(reply.modulate.a == 0.0 and forward.modulate.a == 0.0,
			"Moving away must hide reply and forward again") and passed
	passed = _require(dots != null and dots_timer != null and not dots.is_visible_in_tree(),
		"Thinking indicator must be hidden until work starts") and passed
	if dots != null and dots_timer != null:
		main.call("_begin_composer_request", true)
		main.emit_signal("ai_working_started", "AI_WORKING")
		passed = _require(dots.is_visible_in_tree() and dots.text == "•", "Thinking starts with one dot visible=%s text=%s" % [str(dots.is_visible_in_tree()), dots.text]) and passed
		var reserved_height := dots.get_combined_minimum_size().y
		for expected in ["••", "•••", "•", "••", "•••"]:
			dots_timer.timeout.emit()
			passed = _require(dots.text == expected and reserved_height > 0 and is_equal_approx(reserved_height, dots.get_combined_minimum_size().y), "Thinking dots must cycle 1–2–3 without changing height") and passed
		main.emit_signal("ai_working_finished")
		main.set("request_busy", false)
		passed = _require(not dots.is_visible_in_tree() and dots_timer.is_stopped(),
			"Thinking dots must stop when the response ends") and passed

	var cards := message_list.find_children("MessageCard", "PanelContainer", true, false)
	var user_row: Node = cards.front().get_parent() if cards.size() == 2 else null
	passed = _require(user_row != null and user_row != card.get_parent()
		and user_row.find_child("ReplyToAssistantMessage", true, false) == null
		and user_row.find_child("FeedbackControls*", true, false) == null,
		"User messages must not gain reply or feedback actions") and passed
	passed = _require(message_list.find_children("ReplyToAssistantMessage", "Button", true, false).size() == 1
		and message_list.find_children("FeedbackControls*", "HBoxContainer", true, false).size() == 1,
		"Only the single assistant message may add action rows") and passed

	var user_copies := message_list.find_children("UserCopyMessage", "Button", true, false)
	var user_copy := user_copies.front() as Button if user_copies.size() == 1 else null
	var user_card := cards.front() as PanelContainer if cards.size() == 2 else null
	var user_edit := message_list.find_child("UserEditMessage", true, false) as Button
	var user_footer := message_list.find_child("TrenvoqUserTools", true, false) as Control
	passed = _require(user_copy != null and user_card != null and user_edit != null and user_footer != null
		and user_copy.icon.resource_path.ends_with("/icon_copy.svg")
		and user_copy.accessibility_name == "Скопировать сообщение"
		and not user_copy.pressed.get_connections().is_empty()
		and user_footer.modulate.a == 0.0,
		"User message must have one copy and edit action in the hidden idle hover footer") and passed
	if user_copy != null and user_card != null and user_edit != null and user_footer != null:
		main.call("_update_desktop_message_hover", user_card.get_global_rect().get_center())
		passed = _require(user_footer.modulate.a == 1.0 and user_copy.mouse_filter == Control.MOUSE_FILTER_STOP
			and user_copy.get_global_rect().position.y >= user_card.get_global_rect().end.y
			and user_edit.get_global_rect().position.x >= user_copy.get_global_rect().end.x,
			"Hover must reveal ordered copy and edit controls below the user bubble") and passed
	if user_copy != null and DisplayServer.get_name() != "headless":
		var before := DisplayServer.clipboard_get()
		user_copy.pressed.emit()
		passed = _require(DisplayServer.clipboard_get() == "Начальное сообщение",
			"Copying a user message must copy only that original text") and passed
		DisplayServer.clipboard_set(before)

	field.text = "Мой неотправленный черновик"
	var message_count := (store.get_active_chat().get("messages") as Array).size()
	reply.pressed.emit()
	var quote := main.find_child("DesktopReplyQuote", true, false) as Label
	var dismiss := main.find_child("DesktopReplyDismiss", true, false) as Button
	passed = _require(quote != null and quote.is_visible_in_tree() and quote.text.contains(QUOTE)
		and field.text == "Мой неотправленный черновик"
		and (store.get_active_chat().get("messages") as Array).size() == message_count,
		"Local reply must show exact selected text without overwriting or submitting the draft") and passed
	if dismiss != null:
		dismiss.pressed.emit()
	passed = _require(main.call("_take_desktop_reply_context") == "", "Dismiss did not discard the quote") and passed
	reply.pressed.emit()
	passed = _require(main.call("_take_desktop_reply_context") == QUOTE
		and main.call("_take_desktop_reply_context") == "", "Explicit send hook did not consume the quote once") and passed
	reply.pressed.emit()
	# The stored like already exists. Clicking it again must run the same
	# production feedback handler and clear the vote without calling a model.
	rating.get_popup().id_pressed.emit(1)
	passed = _require(int(store.feedback_context(assistant_id).get("feedback", {}).get("score", 0)) == 0,
		"Unified rating menu lost its production feedback handler") and passed
	store.create_chat()
	main.call("_render_active_chat")
	passed = _require(main.call("_take_desktop_reply_context") == "" and not quote.is_visible_in_tree(),
		"Quote leaked into another chat") and passed
	var destination := store.active_chat_id
	var destination_count := (store.get_active_chat().get("messages") as Array).size()
	var origin := store.create_chat("Чат-источник")
	field.text = "Несохранённый черновик"
	main.call("_stage_desktop_forward", origin, destination, QUOTE)
	passed = _require(store.active_chat_id == origin, "Forward must not overwrite an existing draft") and passed
	field.clear()
	main.call("_stage_desktop_forward", origin, destination, QUOTE)
	passed = _require(store.active_chat_id == destination and field.text == "Пересылаю ответ TRENVOQ AI."
		and main.call("_take_desktop_reply_context") == QUOTE
		and (store.get_active_chat().get("messages") as Array).size() == destination_count,
		"Forward must stage and quote locally without sending") and passed
	main.queue_free()
	await process_frame

	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", true)
	var mobile := scene.instantiate() as Control
	root.add_child(mobile)
	await create_timer(0.35).timeout
	var mobile_store := mobile.get("chats") as ChatStore
	mobile_store.create_chat()
	mobile_store.add_message("assistant", QUOTE)
	mobile.call("_render_active_chat")
	await process_frame
	var mobile_like := mobile.find_child("FeedbackPositive", true, false) as Button
	passed = _require(mobile_like != null and mobile_like.text == "+"
		and mobile_like.icon == null and mobile.find_child("ReplyToAssistantMessage", true, false) == null,
		"Desktop actions changed the mobile chat") and passed
	mobile.queue_free()
	await process_frame
	if passed:
		print("TRENVOQ_DESKTOP_MESSAGE_ACTIONS_SMOKE_OK")
	quit(0 if passed else 1)
