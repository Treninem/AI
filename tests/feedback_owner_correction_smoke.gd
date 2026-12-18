extends SceneTree

const OLD := "Попросить пользователя назвать фильм"
const FIX := "Назови подходящий фильм сам, не спрашивай название"

func _init() -> void:
	call_deferred("_run")

func _require(ok: bool, why: String) -> bool:
	if not ok:
		push_error(why)
		quit(1)
	return ok

func _review(main: Control, chats: ChatStore, id: String, allowed: bool) -> void:
	var context := chats.feedback_context(id)
	context["message_id"] = id
	main.set("pending_feedback_context", context)
	main.set("pending_feedback_analysis", {
		"summary": "Отрицательная оценка", "observed": "Тестовое наблюдение",
		"proposed_lesson": OLD, "safe_to_save": allowed,
	})
	main.set("pending_feedback_score", -1)
	main.call("_show_pending_feedback_review")

func _run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280, 820)
	root.content_scale_size = Vector2i(1280, 820)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await process_frame
	var chats := main.get("chats") as ChatStore
	var dialog := main.get("feedback_dialog") as ConfirmationDialog
	var field := main.get("feedback_owner_correction") as LineEdit
	var experience := main.get("agent").get("experience") as ExperienceStore
	chats.create_chat("Synthetic owner correction")
	chats.add_message("user", "Какой фильм посмотреть?")
	var id := chats.add_message("assistant", "Фильм не указан.")
	_review(main, chats, id, true)
	await process_frame
	if not _require(dialog.visible and field.is_visible_in_tree() and field.text.is_empty() and field.max_length == 500,
		"Correction field missing, hidden or unbounded"):
		return
	# A long real Russian review must scroll without widening the dialog or hiding consent.
	main.get("feedback_review_text").text = "Развёрнутый тестовый разбор, который проверяет перенос и прокрутку. ".repeat(120)
	for target in [Vector2i(1280, 820), Vector2i(420, 400)]:
		root.size = target
		root.content_scale_size = target
		await process_frame
		await process_frame
		await process_frame
		var dialog_bounds := Rect2i(dialog.position, dialog.size)
		var parent_bounds := Rect2i(root.get_visible_rect())
		var scroll := dialog.find_child("FeedbackReviewScroll", true, false) as ScrollContainer
		if not _require(parent_bounds.size == target and parent_bounds.encloses(dialog_bounds) and dialog.size.x <= 550 and dialog.size.y <= 354
			and (dialog_bounds.get_center() - parent_bounds.get_center()).length() <= 2.0,
			"Review dialog is not compact and centered at " + str(target) + ": " + str(dialog_bounds) + " within " + str(parent_bounds)):
			return
		var inside := Rect2(Vector2.ZERO, Vector2(dialog.size))
		var scroll_rect := scroll.get_global_rect()
		var field_rect := field.get_global_rect()
		var ok_rect := dialog.get_ok_button().get_global_rect()
		var cancel_rect := dialog.get_cancel_button().get_global_rect()
		if not _require(scroll.get_v_scroll_bar().max_value > scroll.get_v_scroll_bar().page
			and scroll_rect.size.y >= 72.0 and inside.encloses(scroll_rect) and inside.encloses(field_rect)
			and inside.encloses(ok_rect) and inside.encloses(cancel_rect)
			and scroll_rect.end.y < field_rect.position.y and field_rect.end.y <= minf(ok_rect.position.y, cancel_rect.position.y)
			and not ok_rect.intersects(cancel_rect),
			"Long review exceeded its scroll area or hid correction/consent at %s: %s %s %s %s" % [target, scroll_rect, field_rect, ok_rect, cancel_rect]):
			return
		for button: Button in [dialog.get_ok_button(), dialog.get_cancel_button()]:
			var font := button.get_theme_font(&"font")
			var text_width := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, button.get_theme_font_size(&"font_size")).x
			var style := button.get_theme_stylebox(&"normal")
			var margins := style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
			if not _require(not button.clip_text and button.size.x + 0.5 >= text_width + margins, "Clipped review action at %s: %s" % [target, button.text]):
				return
		var output_directory := OS.get_environment("TRENVOQ_FEEDBACK_CAPTURE_DIR")
		if not output_directory.is_empty() and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var capture_file := output_directory.path_join("TRENVOQ-feedback-%d.png" % target.x)
			if not _require(root.get_texture().get_image().save_png(capture_file) == OK, "Could not capture feedback dialog"):
				return
	field.text = FIX
	if not _require(experience.recent_failures(10).is_empty(), "Correction entered experience before explicit consent"):
		return
	dialog.get_cancel_button().pressed.emit()
	if not _require(experience.recent_failures(10).is_empty() and field.text.is_empty()
		and chats.feedback_context(id).get("feedback", {}).get("state") == "declined", "Cancellation retained or applied the correction"):
		return
	_review(main, chats, id, false)
	field.text = FIX
	dialog.get_ok_button().pressed.emit()
	if not _require(experience.recent_failures(10).is_empty() and field.text.is_empty(), "Correction bypassed guard for rejected review"):
		return
	_review(main, chats, id, true)
	field.text = FIX
	dialog.get_ok_button().pressed.emit()
	var rows := experience.recent_failures(10)
	var saved: Dictionary = chats.feedback_context(id).get("feedback", {})
	var lesson: Dictionary = saved.get("analysis", {})
	if not _require(rows.size() == 1 and str(rows[0].get("note", "")).contains(FIX)
		and not str(rows[0].get("note", "")).contains(OLD) and saved.get("state") == "accepted"
		and lesson.get("lesson_source") == "owner_correction" and field.text.is_empty(),
		"Explicitly approved correction did not replace the proposed lesson"):
		return
	print("TRENVOQ_OWNER_CORRECTION_OK consent=true discard=true guard=true replace=true")
	quit(0)
