extends SceneTree
var checks := 0
var failures := 0

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures += 1

func settle() -> void:
	for i in range(8): await process_frame

func has_source(ai: AIClient, path: String) -> bool:
	for source in ai.knowledge_sources():
		if str(source.get("source")) == path: return true
	return false

func open_knowledge(settings: AuroraSettingsOverlay) -> void:
	settings.show_settings("tools")
	await settle()
	for node in settings.popup.find_children("*", "Button", true, false):
		if str(node.get_meta("settings_action_label",node.text)) == "Открыть базу знаний":
			node.pressed.emit()
			break
	await settle()

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1103,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var kb := main.get_node("KnowledgeBase") as KnowledgeBaseOverlay
	var ai := main.get("ai") as AIClient
	var input := main.get("input") as TextEdit
	input.text = "Черновик"
	var path := "user://inline_source.txt"
	var other := "user://late.txt"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("Синтетическое содержимое: единственный янтарный фонарь.")
	f.close()
	f = FileAccess.open(other, FileAccess.WRITE)
	f.store_string("Другой источник: тест позднего события.")
	f.close()
	var hash := FileAccess.get_sha256(path)
	await open_knowledge(settings)
	var content := settings.popup.find_child("SettingsContent", true, false) as Control
	var host := settings.popup.find_child("SettingsInlineSurface", true, false) as Control
	var back := settings.popup.find_child("SettingsDoneButton", true, false) as Button
	check(host != null and host.is_visible_in_tree() and settings.popup.visible and not kb.popup.visible, "Actual knowledge button opens inside Settings only")
	check(kb.compact_button.text.is_empty() and kb.compact_button.accessibility_name=="Очистить дубликаты" and kb.compact_button.icon.resource_path.ends_with("/dedupe.png") and kb.compact_button.tooltip_text.begins_with("Очистить дубликаты"), "Dedicated duplicate removal icon")
	check(not content.visible and not kb._page_close.visible and back.accessibility_name.contains("Назад к настройкам"), "One clear back and no second close")
	check(kb.file_picker.get_parent() == settings.popup and kb.folder_picker.get_parent() == settings.popup, "Native pickers owned by current Settings")
	await kb._on_files_selected(PackedStringArray([path]))
	await settle()
	check(has_source(ai,path), "Real isolated import via inline entry")
	var grammar_ok := false
	for label in kb.sources_box.find_children("*", "Label", true, false):
		if label.text == "1 фрагмент": grammar_ok = true
	check(grammar_ok, "Correct singular")
	var reindex := false
	for btn in kb.sources_box.find_children("*", "Button", true, false):
		if btn.accessibility_name == "Обновить знания":
			reindex = btn.text.is_empty() and btn.icon != null and btn.icon.resource_path.ends_with("/knowledge_refresh.png") and btn.get_combined_minimum_size().x >= 44 and btn.tooltip_text.begins_with("Обновить знания")
	check(reindex, "Reindex label not clipped by button policy")
	var research := "autonomous_research:arxiv:abc123"
	var legacy := "autonomous_research:arxiv:missing"
	var result := ai.import_knowledge_text("[UNTRUSTED_EXTERNAL_RESEARCH_DATA]\nИсточник: arxiv\nЗаголовок: Исследование янтарного света\nURL: https://example.invalid\nДанные: Тест.", research, {"kind":"research_knowledge","untrusted_external":true})
	check(result.get("ok",false), "Real isolated research record")
	ai.import_knowledge_text("Заголовок: не настоящий", legacy, {"kind":"research_knowledge","untrusted_external":true})
	kb._refresh()
	await settle()
	var real_title := false
	var fallback := false
	for label in kb.sources_box.find_children("*", "Label", true, false):
		if label.text == "Исследование янтарного света" and label.tooltip_text.contains(research): real_title = true
		if label.text == "Материал исследования (arxiv)" and label.tooltip_text.contains(legacy): fallback = true
	check(real_title and fallback and has_source(ai,research) and has_source(ai,legacy), "Research display title and truthful fallback retain original IDs")
	kb._delete_source(path)
	await settle()
	var yes := settings.popup.find_child("SettingsConfirmationAccept", true, false) as Button
	var no := settings.popup.find_child("SettingsConfirmationCancel", true, false) as Button
	check(yes != null and no != null and not host.visible and not kb._maintenance_confirmation.visible, "Delete confirmed in same Settings, underlying hidden")
	kb._maintenance_confirmation.confirmed.emit()
	kb._maintenance_confirmation.canceled.emit()
	await kb._on_files_selected(PackedStringArray([other]))
	check(has_source(ai,path) and not has_source(ai,other), "Legacy signals and delayed chooser cannot bypass confirmation")
	back.pressed.emit()
	yes.pressed.emit()
	check(host.visible and has_source(ai,path) and settings.popup.visible, "Back cancels and stale confirm cannot delete")
	kb._delete_source(path)
	yes = settings.popup.find_child("SettingsConfirmationAccept", true, false) as Button
	yes.pressed.emit()
	yes.pressed.emit()
	check(not has_source(ai,path) and FileAccess.get_sha256(path) == hash and host.visible, "One explicit confirm deletes database record, file preserved")
	kb._compact()
	yes = settings.popup.find_child("SettingsConfirmationAccept", true, false) as Button
	check(yes != null and not kb._maintenance_confirmation.visible, "Compaction also inline")
	settings.popup.hide()
	yes.pressed.emit()
	await settle()
	check(not is_instance_valid(settings._inline_surface_host) and kb._page_margin.get_parent() == kb.popup and kb.file_picker.get_parent() == kb.popup, "Closing Settings restores all controls")
	await kb._on_files_selected(PackedStringArray([other]))
	check(not has_source(ai,other), "Late selection on closed page rejected")
	await open_knowledge(settings)
	host = settings.popup.find_child("SettingsInlineSurface", true, false) as Control
	check(host != null and host.visible and not kb.popup.visible and not kb.import_busy, "Reopen reuses existing surface")
	back.pressed.emit()
	check(settings.popup.visible and content.visible and settings.page_stack.current_tab == int(settings.nav_indices["tools"]), "Back returns exactly to Tools")
	back.pressed.emit()
	check(not settings.popup.visible and input.text == "Черновик", "Second Back returns to unchanged chat")
	kb.show_knowledge_base()
	await settle()
	check(kb.popup.visible and kb._page_close.visible, "Standalone compatibility remains")
	await kb._on_files_selected(PackedStringArray([other]))
	check(has_source(ai,other), "Standalone isolated import still works")
	kb.popup.hide()
	print("SETTINGS_KNOWLEDGE_INLINE %d/%d" % [checks-failures,checks])
	quit(0 if failures == 0 else 1)
