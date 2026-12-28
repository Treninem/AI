extends "res://tests/ui_real_input_smoke.gd"

const Probe = preload("res://scripts/local_file_probe.gd")

func _require(pass_check: bool, message: String) -> bool:
	return pass_check or _fail(message, 31)

func _write_fixture(path: String, data: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(data)
	file.close()

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	_write_fixture("user://readable.txt", "Тестовый текст. PRIVATE_FIXTURE_MARKER".to_utf8_buffer())
	_write_fixture("user://empty.txt", PackedByteArray())
	_write_fixture("user://not-a-pdf.pdf", "Not a PDF".to_utf8_buffer())
	_write_fixture("user://pdf-like.pdf", "%PDF-1.7".to_utf8_buffer())
	_write_fixture("user://broken-utf8.txt", PackedByteArray([0xED, 0xA0, 0x80]))
	_write_fixture("user://long.txt", ("a".repeat(4095) + "ж").to_utf8_buffer())
	for pair: Array in [["readable.txt", "text_readable"], ["empty.txt", "empty"], ["not-a-pdf.pdf", "header_mismatch"], ["pdf-like.pdf", "header_match"], ["broken-utf8.txt", "not_utf8_text"], ["long.txt", "text_prefix"], ["missing.txt", "unreadable"]]:
		var status := Probe.inspect("user://" + str(pair[0]), "Linux")
		if not _require(status.get("state") == pair[1], "Unexpected preflight state for %s: %s" % [pair[0], status]):
			return
		if not _require(int(status.get("bytes_read", 0)) <= Probe.HEADER_BYTES and not str(status.get("message", "")).contains("PRIVATE_FIXTURE_MARKER"), "Probe read too much or displayed private text"):
			return
	var main := await _instantiate(load("res://main.tscn") as PackedScene, Vector2i(1280, 900))
	var panel := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	if not await _open_settings_from_account(main) or not await _wait_visible(panel.popup, "Settings before checking a local file"):
		return
	if not await _real_click(panel.popup.find_child("SettingsNav_files", true, false), "Файлы и проекты"):
		return
	var fold := panel.popup.find_child("SettingsFileDiagnosticsToggle", true, false) as Button
	if not await _ensure_target_in_scroll(fold, "Диагностика файла") or not await _real_click(fold, "Диагностика файла"):
		return
	var button := panel.popup.find_child("SettingsLocalFileCheck", true, false) as Button
	if not await _ensure_target_in_scroll(button, "Проверка выбранного файла") or not await _real_click(button, "Проверка выбранного файла"):
		return
	var picker := panel.popup.find_child("SettingsLocalFilePicker", true, false) as FileDialog
	if not await _wait_visible(picker, "Диалог выбора файла"):
		return
	var ai := main.get("ai") as AIClient
	var stats := ai.knowledge_stats().duplicate(true)
	# Exercise the exact FileDialog callback with an isolated chosen path.
	picker.file_selected.emit(ProjectSettings.globalize_path("user://readable.txt"))
	picker.hide()
	var label := panel.popup.find_child("SettingsLocalFileCheckResult", true, false) as Label
	if not _require(label.text.contains("UTF‑8") and not label.text.contains("PRIVATE_FIXTURE_MARKER") and ai.knowledge_stats() == stats, "Real picker callback should show format only and leave knowledge unchanged"):
		return
	if OS.get_name() == "Linux":
		var cache := _button_by_text(panel.popup, "Очистить кэш")
		var index := _button_by_text(panel.popup, "Обновить индекс")
		if not _require(cache != null and cache.disabled and index != null and index.disabled, "Linux offered unavailable cache/index actions"):
			return
		var choose := _button_by_text(panel.popup, "Добавить папку")
		panel.popup.grab_focus()
		await process_frame
		await process_frame
		if not await _ensure_target_in_scroll(choose, "Доверенная папка") or not await _real_click(choose, "Доверенная папка"):
			return
		if not await _wait_visible(panel.project_picker, "Диалог доверенной папки"):
			return
		var project_path := ProjectSettings.globalize_path("user://fixture-local-project")
		DirAccess.make_dir_recursive_absolute(project_path)
		panel.project_picker.dir_selected.emit(project_path)
		panel.project_picker.hide()
		var bridge := main.get_node("ProjectIndexTools") as ProjectIndexToolBridge
		if not _require(bridge.access.is_trusted_root(project_path) and bridge.index.backend_pid == 0 and panel.project_status.text.contains("Индексирование в этой сборке недоступно"), "Linux folder approval must persist locally without index startup"):
			return
		panel.popup.grab_focus()
		await process_frame
		await process_frame
		var remove := _button_by_text(panel.popup, "Убрать доступ")
		if not await _ensure_target_in_scroll(remove, "Убрать доступ") or not await _real_click(remove, "Убрать доступ"):
			return
		var confirm: ConfirmationDialog
		for child in panel.popup.get_children():
			if child is ConfirmationDialog and child.visible and child.title == "Убрать доступ к папке?": confirm = child
		if not _require(confirm != null and bridge.access.is_trusted_root(project_path), "Must request confirmation before revoking"): return
		confirm.confirmed.emit()
		await process_frame
		if not _require(not bridge.access.is_trusted_root(project_path) and bridge.index.backend_pid == 0, "Revocation must remain local"):
			return
	print("TRENVOQ_LOCAL_FILE_SETTINGS_OK real_pointer=true file_signal_fixture=true bytes_4096=true no_import=true linux_honest=true local_folders=true")
	main.queue_free()
	await process_frame
	quit(0)
