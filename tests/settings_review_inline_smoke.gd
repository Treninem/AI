extends SceneTree

var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame
func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1050,620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var kb := main.get_node("KnowledgeBase") as KnowledgeBaseOverlay
	var ai := main.get("ai") as AIClient
	var stats := ai.knowledge_stats().duplicate(true)
	settings.show_settings("tools")
	await settle()
	for btn in settings.popup.find_children("*","Button",true,false):
		if btn.text == "Открыть базу знаний":
			btn.pressed.emit()
			break
	await settle()
	var launch := settings.popup.find_child("OpenHelperReviewDraft",true,false) as Button
	var back := settings.popup.find_child("SettingsDoneButton",true,false) as Button
	launch.pressed.emit()
	await settle()
	var draft: Node = kb._review_draft
	check(settings.popup.visible and not kb.popup.visible and not draft.window.visible and draft._page_margin.is_visible_in_tree(), "Same Settings window, no note popup")
	check(not kb._page_margin.visible and back.text.contains("Назад к базе знаний") and not draft._close_button.visible, "One Back, underlying page hidden")
	check(draft.path_picker.get_parent()==settings.popup, "Save chooser belongs to Settings")
	var reference: TextEdit = draft.reference_edit
	var note: TextEdit = draft.note_edit
	var reviewed: CheckBox = draft._reviewed
	var save: Button = draft.export_button
	var picker: FileDialog = draft.path_picker
	var path := "user://reviewed-note-synthetic.txt"
	var stale := "user://review-late-synthetic.txt"
	reference.text="PRIVATE_REFERENCE_FIXTURE_ONLY"
	check(note.text.is_empty() and save.disabled, "No automatic copy")
	note.text="Verified test note"
	check(save.disabled, "Explicit attestation")
	reviewed.button_pressed=true
	check(not save.disabled, "Reviewed note enables export")
	save.pressed.emit()
	check(picker.visible and not FileAccess.file_exists(path), "Chooser not automatic write")
	picker.file_selected.emit(ProjectSettings.globalize_path(path))
	picker.hide()
	check(FileAccess.get_file_as_string(path)=="Verified test note\n" and ai.knowledge_stats()==stats, "Only reviewed note exported, knowledge unchanged")
	note.text="New note"
	check(save.disabled and not reviewed.button_pressed, "Modification revokes approval")
	reviewed.button_pressed=true
	save.pressed.emit()
	back.pressed.emit()
	picker.file_selected.emit(ProjectSettings.globalize_path(stale))
	check(not FileAccess.file_exists(stale) and not picker.visible and reference.text.is_empty() and note.text.is_empty(), "Back clears draft and rejects delayed chooser")
	check(settings.popup.visible and kb._page_margin.visible and back.text.contains("Назад к настройкам"), "Back to Knowledge, not chat")
	check(draft._page_margin.get_parent()==draft.window and picker.get_parent()==draft.window, "Standalone structure restored")
	launch.pressed.emit()
	note.text="Must not persist"
	reviewed.button_pressed=true
	save.pressed.emit()
	settings.popup.hide()
	picker.file_selected.emit(ProjectSettings.globalize_path(stale))
	check(not FileAccess.file_exists(stale) and note.text.is_empty() and not picker.visible, "Hide settings revokes pending save")
	check(not is_instance_valid(kb._review_host) and kb._page_margin.get_parent()==kb.popup, "Hide restores Knowledge")
	kb.show_knowledge_base()
	await settle()
	launch.pressed.emit()
	await settle()
	check(draft.window.visible and draft._close_button.visible and draft._surface_visible(), "Standalone draft stays available")
	draft.window.hide()
	check(not draft._surface_visible() and note.text.is_empty() and reference.text.is_empty(), "Standalone close clears")
	main.queue_free()
	await settle()
	print("SETTINGS_REVIEW_INLINE %d/%d" % [checks-failures,checks])
	quit(0 if failures == 0 else 1)
