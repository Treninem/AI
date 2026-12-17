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
	var like := feedback.get_node("FeedbackPositive") as Button
	var dislike := feedback.get_node("FeedbackNegative") as Button
	var passed := _require(feedback.get_parent() == message_list and not card.is_ancestor_of(feedback)
		and feedback.get_global_rect().position.y >= card.get_global_rect().end.y
		and reply.get_global_rect().position.x >= card.get_global_rect().end.x,
		"Desktop layout must put votes below the card and reply outside right")
	passed = _require(like.text.is_empty() and dislike.text.is_empty()
		and like.icon.resource_path.ends_with("/icon_like.png") and dislike.icon.resource_path.ends_with("/icon_dislike.png")
		and reply.icon.resource_path.ends_with("/icon_reply.png"),
		"Actions do not use the owner's exact cropped PNGs") and passed

	var cards := message_list.find_children("MessageCard", "PanelContainer", true, false)
	var user_row: Node = cards.front().get_parent() if cards.size() == 2 else null
	passed = _require(user_row != null and user_row != card.get_parent()
		and user_row.find_child("ReplyToAssistantMessage", true, false) == null
		and user_row.find_child("FeedbackControls*", true, false) == null,
		"User messages must not gain reply or feedback actions") and passed
	passed = _require(message_list.find_children("ReplyToAssistantMessage", "Button", true, false).size() == 1
		and message_list.find_children("FeedbackControls*", "HBoxContainer", true, false).size() == 1,
		"Only the single assistant message may add action rows") and passed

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
	like.pressed.emit()
	passed = _require(int(store.feedback_context(assistant_id).get("feedback", {}).get("score", 0)) == 0,
		"Moved like button lost its production feedback handler") and passed
	store.create_chat()
	main.call("_render_active_chat")
	passed = _require(main.call("_take_desktop_reply_context") == "" and not quote.is_visible_in_tree(),
		"Quote leaked into another chat") and passed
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
