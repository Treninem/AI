extends "res://tests/ui_real_input_smoke.gd"

const OLD := "Попросить пользователя назвать фильм"
const FIX := "Назови подходящий фильм сам, не спрашивай название"

const NOTE := "Ответ не советует фильм."

class ReviewerFixture extends AgentCore:
	var calls: Array[Dictionary] = []
	var allowed := true

	func analyze_user_feedback(prompt: String, answer: String, score: int, owner_note := "", owner_correction := "", previous_review: Dictionary = {}) -> Dictionary:
		calls.append({"prompt": prompt, "answer": answer, "score": score, "note": owner_note,
			"correction": owner_correction, "previous": previous_review.duplicate(true)})
		await get_tree().process_frame
		return {"ok": true, "summary": "Проверочный разбор", "observed": "Тестовое наблюдение",
			"proposed_lesson": OLD if owner_correction.is_empty() else owner_correction,
			"safe_to_save": allowed}

func _require(ok: bool, why: String) -> bool:
	if not ok:
		push_error(why)
		quit(1)
	return ok

func _open_dislike(main: Control, chats: ChatStore, dialog: ConfirmationDialog, field: LineEdit, fixture: ReviewerFixture) -> String:
	chats.add_message("user", "Какой фильм посмотреть?")
	var id := chats.add_message("assistant", "Фильм не указан.")
	var before := fixture.calls.size()
	main.call("_on_message_feedback", id, -1)
	if not _require(dialog.visible and dialog.get_ok_button().text == "Разобрать" and field.text.is_empty() and fixture.calls.size() == before,
		"Dislike must first open the note without running analysis"):
		return ""
	return id

func _run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280, 820)
	root.content_scale_size = Vector2i(1280, 820)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	var fixture := ReviewerFixture.new()
	var original_agent := main.get("agent") as AgentCore
	main.set("agent", fixture)
	original_agent.free()
	root.add_child(main)
	await process_frame
	await process_frame
	var chats := main.get("chats") as ChatStore
	var dialog := main.get("feedback_dialog") as ConfirmationDialog
	var field := main.get("feedback_owner_correction") as LineEdit
	var experience := fixture.experience as ExperienceStore
	var failures_before := experience.recent_failures(30).size()
	var retry := dialog.find_child("FeedbackReanalyze", true, false) as Button
	chats.create_chat("Synthetic owner correction")
	var id := _open_dislike(main, chats, dialog, field, fixture)
	if id.is_empty():
		return
	field.text = NOTE
	await process_frame
	await process_frame
	if not await _real_click(dialog.get_ok_button(), "Разобрать"):
		return
	if not _require(dialog.visible and field.is_visible_in_tree() and field.text.is_empty() and field.max_length == 500
		and dialog.get_ok_button().text == "Сохранить" and retry.is_visible_in_tree()
		and fixture.calls.size() == 1 and fixture.calls[0]["note"] == NOTE
		and experience.recent_failures(30).size() == failures_before,
		"First submitted note must open the review without persisting experience"):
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
		var retry_rect := retry.get_global_rect()
		if not _require(scroll.get_v_scroll_bar().max_value > scroll.get_v_scroll_bar().page
			and scroll_rect.size.y >= 72.0 and inside.encloses(scroll_rect) and inside.encloses(field_rect)
			and inside.encloses(ok_rect) and inside.encloses(cancel_rect) and inside.encloses(retry_rect)
			and retry_rect.position.y >= field_rect.end.y and not retry_rect.intersects(ok_rect) and not retry_rect.intersects(cancel_rect)
			and scroll_rect.end.y < field_rect.position.y and field_rect.end.y <= minf(ok_rect.position.y, cancel_rect.position.y)
			and not ok_rect.intersects(cancel_rect),
			"Long review exceeded its scroll area or hid correction/consent at %s: %s %s %s %s" % [target, scroll_rect, field_rect, ok_rect, cancel_rect]):
			return
		for button: Button in [dialog.get_ok_button(), dialog.get_cancel_button(), retry]:
			var font := button.get_theme_font(&"font")
			var text_width := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, button.get_theme_font_size(&"font_size")).x
			var style := button.get_theme_stylebox(&"normal")
			var margins := style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
			if not _require((button == retry or not button.clip_text) and button.size.x + 0.5 >= text_width + margins, "Clipped review action at %s: %s" % [target, button.text]):
				return
		var output_directory := OS.get_environment("TRENVOQ_FEEDBACK_CAPTURE_DIR")
		if not output_directory.is_empty() and DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var capture_file := output_directory.path_join("TRENVOQ-feedback-%d.png" % target.x)
			if not _require(root.get_texture().get_image().save_png(capture_file) == OK, "Could not capture feedback dialog"):
				return
	field.text = FIX
	if not _require(experience.recent_failures(30).size() == failures_before, "Correction entered experience before explicit consent"):
		return
	if not await _real_click(dialog.get_cancel_button(), "Не сохранять"):
		return
	if not _require(experience.recent_failures(30).size() == failures_before and field.text.is_empty()
		and chats.feedback_context(id).get("feedback", {}).get("state") == "declined", "Cancellation retained or applied the correction"):
		return

	fixture.allowed = false
	var rejected := _open_dislike(main, chats, dialog, field, fixture)
	await process_frame
	await process_frame
	if rejected.is_empty() or not await _real_click(dialog.get_ok_button(), "Разобрать (unsafe fixture)"):
		return
	if not await _real_click(dialog.get_ok_button(), "Сохранить (unsafe fixture)"):
		return
	if not _require(experience.recent_failures(30).size() == failures_before and not dialog.visible
		and chats.feedback_context(rejected).get("feedback", {}).get("state") == "declined", "Unsafe review bypassed the saving guard"):
		return

	fixture.allowed = true
	var accepted := _open_dislike(main, chats, dialog, field, fixture)
	if accepted.is_empty():
		return
	field.text = NOTE
	await process_frame
	await process_frame
	if not await _real_click(dialog.get_ok_button(), "Разобрать (correction fixture)"):
		return
	field.text = FIX
	if not await _real_click(retry, "Разобрать заново"):
		return
	var before_commit: Dictionary = chats.feedback_context(accepted).get("feedback", {})
	var review: Dictionary = fixture.calls.back()
	if not _require(fixture.calls.size() == 4 and review["note"] == NOTE and review["correction"] == FIX
		and review["prompt"] == "Какой фильм посмотреть?" and review["answer"] == "Фильм не указан."
		and review["previous"].get("proposed_lesson") == OLD and before_commit.get("state") == "awaiting_confirmation"
		and before_commit.get("analysis", {}).is_empty() and experience.recent_failures(30).size() == failures_before,
		"Retry must use the same answer and correction without saving experience"):
		return
	if not await _real_click(dialog.get_ok_button(), "Сохранить (latest reviewed lesson)"):
		return
	var rows := experience.recent_failures(30)
	var saved: Dictionary = chats.feedback_context(accepted).get("feedback", {})
	var lesson: Dictionary = saved.get("analysis", {})
	if not _require(rows.size() == failures_before + 1 and str(rows[0].get("note", "")).contains(FIX)
		and not str(rows[0].get("note", "")).contains(OLD) and saved.get("state") == "accepted"
		and lesson.get("proposed_lesson") == FIX and field.text.is_empty() and not dialog.visible,
		"Explicitly approving the revised proposal must save only that review"):
		return
	print("TRENVOQ_OWNER_CORRECTION_OK consent=true discard=true guard=true replace=true retry=true")
	quit(0)
