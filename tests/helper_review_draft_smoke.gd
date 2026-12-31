extends "res://tests/ui_real_input_smoke.gd"

const Draft = preload("res://scripts/helper_review_draft.gd")

func _require(value: bool, message: String) -> bool:
	return value or _fail(message, 31)

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var packed := load("res://main.tscn") as PackedScene
	var main := await _instantiate(packed, Vector2i(1280, 900))
	var settings := await _open_tools_real(main)
	if settings == null:
		return
	var launch := _button_by_text(settings.popup, "Открыть базу знаний")
	if not await _ensure_target_in_scroll(launch, "Knowledge") or not await _real_click(launch, "Knowledge"):
		return
	var knowledge := main.get_node("KnowledgeBase") as KnowledgeBaseOverlay
	var control := knowledge.find_child("OpenHelperReviewDraft", true, false) as Button
	if not await _real_click(control, "Open local helper draft"):
		return
	var draft: Node
	for child in knowledge.get_children():
		if child.get_script() == Draft:
			draft = child
	if not _require(draft != null and not draft.get("window").visible and draft.get("_page_margin").is_visible_in_tree() and settings.popup.visible, "Helper draft did not open inside Settings"):
		return
	var reference := draft.get("reference_edit") as TextEdit
	var note := draft.get("note_edit") as TextEdit
	var review := draft.get("_reviewed") as CheckBox
	var save := draft.get("export_button") as Button
	var ai := main.get("ai") as AIClient
	var stats := ai.knowledge_stats().duplicate(true)
	var working := "user://reviewed-note-fixture.txt"
	reference.text = "PRIVATE_REFERENCE_FIXTURE_ONLY"
	if not _require(note.text.is_empty() and save.disabled, "Pasting a private reference auto-populated the note"):
		return
	note.text = "Independent verified note fixture"
	if not _require(save.disabled, "Editing a note did not require a separate check"):
		return
	if not await _real_click(review, "Review attestation"):
		return
	if not await _real_click(save, "Choose explicit local destination"):
		return
	var picker := draft.get("path_picker") as FileDialog
	if not await _wait_visible(picker, "Local save dialog"):
		return
	if not _require(not FileAccess.file_exists(working), "Opening the destination picker exported before a path was selected"):
		return
	# Simulate the OS/portal selection, without touching any owner files.
	picker.file_selected.emit(ProjectSettings.globalize_path(working))
	picker.hide()
	if not _require(FileAccess.get_file_as_string(working) == "Independent verified note fixture\n", "Only the reviewed note may leave the dialog"):
		return
	if not _require(ai.knowledge_stats() == stats, "Draft unexpectedly changed the shared knowledge store"):
		return
	note.text = "Newly edited unapproved note"
	if not _require(save.disabled and not review.button_pressed, "Approval survived editing"):
		return
	var back := settings.popup.find_child("SettingsDoneButton", true, false) as Button
	if not await _real_click(back, "Back to Knowledge"):
		return
	if not _require(reference.text.is_empty() and note.text.is_empty(), "Closing a draft retained private text"):
		return
	print("TRENVOQ_HELPER_REVIEW_DRAFT_OK local_export=true reference_omitted=true confirmation=true knowledge_unchanged=true")
	quit(0)
