extends SceneTree

class ReviewerFixture extends AgentCore:
	var calls: Array[Dictionary] = []
	func analyze_user_feedback(prompt: String, answer: String, score: int, owner_note := "", owner_correction := "", previous_review: Dictionary = {}) -> Dictionary:
		calls.append({"prompt": prompt, "answer": answer, "score": score, "note": owner_note,
			"correction": owner_correction, "previous": previous_review.duplicate(true)})
		await get_tree().process_frame
		return {"ok": true, "summary": "Проверка %d" % calls.size(), "observed": "Нужны единицы",
			"proposed_lesson": "Указывать единицы", "confidence": 0.7, "safe_to_save": true}

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var fixture := ReviewerFixture.new()
	var original_agent := main.get("agent") as AgentCore
	main.set("agent", fixture)
	original_agent.free()
	root.add_child(main)
	for i in range(3):
		await process_frame
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Локальная проверка")
	chats.add_message("user", "Какие единицы нужны?")
	var answer_id := chats.add_message("assistant", "Десять.")
	main.call("_render_active_chat")
	await process_frame
	var history_before := fixture.experience.failures.size()
	var menu := main.find_child("AssistantRatingMenu", true, false) as MenuButton
	var dialog := main.find_child("FeedbackReviewDialog", true, false) as ConfirmationDialog
	var field := main.find_child("FeedbackOwnerCorrection", true, false) as LineEdit
	var retry := main.find_child("FeedbackReanalyze", true, false) as Button
	menu.get_popup().id_pressed.emit(2)
	if not _check(dialog.visible and field.visible and retry.visible == false and fixture.calls.is_empty(),
		"Dislike must first open its existing note dialog without calling the reviewer"):
		return
	dialog.canceled.emit()
	if not _check(fixture.calls.is_empty() and fixture.experience.failures.size() == history_before
		and (chats.feedback_context(answer_id).get("feedback", {}) as Dictionary).is_empty(),
		"Dismissing the note must not persist a vote or start analysis"):
		return
	menu.get_popup().id_pressed.emit(2)
	field.text = "Пропущены граммы."
	dialog.confirmed.emit()
	for i in range(4):
		await process_frame
	if not _check(fixture.calls.size() == 1 and fixture.calls[0].note == "Пропущены граммы."
		and fixture.calls[0].prompt == "Какие единицы нужны?" and fixture.calls[0].answer == "Десять."
		and retry.is_visible_in_tree() and fixture.experience.failures.size() == history_before,
		"First submitted note must analyze the exact message and not save experience"):
		return
	field.text = "Надо указать вес."
	retry.pressed.emit()
	for i in range(4):
		await process_frame
	var before_commit: Dictionary = chats.feedback_context(answer_id).get("feedback", {})
	if not _check(fixture.calls.size() == 2 and fixture.calls[1].note == "Пропущены граммы."
		and fixture.calls[1].correction == "Надо указать вес." and fixture.calls[1].previous.summary == "Проверка 1"
		and fixture.calls[1].prompt == fixture.calls[0].prompt and fixture.calls[1].answer == fixture.calls[0].answer
		and (before_commit.get("analysis", {}) as Dictionary).is_empty()
		and fixture.experience.failures.size() == history_before,
		"Retry must use the exact same message and the correction, without committing either review"):
		return
	dialog.confirmed.emit()
	var committed: Dictionary = chats.feedback_context(answer_id).get("feedback", {})
	if not _check(committed.get("state") == "accepted" and committed.get("analysis", {}).get("summary") == "Проверка 2"
		and fixture.experience.failures.size() == history_before + 1 and not dialog.visible,
		"Only explicit approval may save the latest proposal once"):
		return
	print("TRENVOQ_FEEDBACK_REVISION_SMOKE_OK reviewer_fixture_calls=2")
	quit(0)
