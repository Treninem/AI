class_name KnowledgeBaseOverlay
extends Node

const HelperReviewDraft = preload("res://scripts/helper_review_draft.gd")
const Brand = preload("res://ui/display_brand.gd")

var popup: Window
var stats_label: Label
var progress_label: Label
var sources_box: VBoxContainer
var file_picker: FileDialog
var folder_picker: FileDialog
var import_busy := false
var import_cancel_requested := false
var add_files_button: Button
var add_folder_button: Button
var compact_button: Button
var refresh_button: Button
var cancel_import_button: Button
var _maintenance_confirmation: ConfirmationDialog
var _maintenance_action := ""
var _maintenance_source := ""
var _page_margin: MarginContainer
var _page_close: Button
var _inline_host: Control
var _inline_confirm: Callable
var _review_draft: Node
var _review_host: VBoxContainer
var _settings_window: Window
const MAX_FOLDER_FILES := 750

func _ready() -> void:
	_build_ui()

func show_knowledge_base() -> void:
	if is_instance_valid(_inline_host): return
	_refresh()
	_fit_popup()
	if popup is PopupPanel:
		popup.popup_centered()
	else:
		var desktop_dialog := preload("res://scripts/trenvoq_persistent_dialog.gd")
		desktop_dialog.open(popup, get_window(), popup.size, Vector2i(640, 520))

# Move the existing content, not a clone, so import state and callbacks are
# shared across entry points. Native file dialogs remain separate by necessity.
func mount_settings_page(host: Control, settings_window: Window, confirm: Callable) -> bool:
	if popup == null or popup.visible or is_instance_valid(_inline_host) or not is_instance_valid(_page_margin) or not confirm.is_valid():
		return false
	_inline_host = host
	_settings_window = settings_window
	_inline_confirm = confirm
	_page_margin.reparent(host, false)
	_page_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page_close.hide()
	for picker in [file_picker, folder_picker]:
		picker.hide()
		picker.reparent(settings_window, false)
	_refresh()
	return true

func unmount_settings_page() -> void:
	if not is_instance_valid(_inline_host): return
	back_inline_page()
	_settings_window = null
	_inline_host = null
	_inline_confirm = Callable()
	_cancel_maintenance()
	for picker in [file_picker, folder_picker]:
		picker.hide()
		picker.reparent(popup, false)
	_page_margin.reparent(popup, false)
	_page_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page_close.show()

func inline_picker_visible() -> bool:
	return (file_picker != null and file_picker.visible) or (folder_picker != null and folder_picker.visible) or (is_instance_valid(_review_host) and _review_draft.path_picker.visible)

func _open_review_draft() -> void:
	if not _surface_visible() or import_busy or not is_instance_valid(_review_draft): return
	if not is_instance_valid(_inline_host):
		_review_draft.show_draft()
		return
	if is_instance_valid(_review_host): return
	var host := VBoxContainer.new()
	host.name = "SettingsInlineReviewDraft"
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inline_host.add_child(host)
	if not _review_draft.mount_inline(host, _settings_window):
		host.queue_free()
		return
	_review_host = host
	_page_margin.hide()
	var back := _settings_window.find_child("SettingsDoneButton", true, false) as Button
	if back != null: _premium_action(back, "← Назад к базе знаний")

func back_inline_page() -> bool:
	if not is_instance_valid(_review_host): return false
	var host := _review_host
	_review_host = null
	_review_draft.unmount_inline()
	host.hide()
	host.get_parent().remove_child(host)
	host.queue_free()
	_page_margin.show()
	if is_instance_valid(_settings_window):
		var back := _settings_window.find_child("SettingsDoneButton", true, false) as Button
		if back != null: _premium_action(back, "← Назад к настройкам")
	return true

func _surface_visible() -> bool:
	if is_instance_valid(_inline_host):
		return _inline_host.is_visible_in_tree() and _page_margin.is_visible_in_tree()
	return popup != null and popup.visible

func _fit_popup() -> void:
	var viewport := get_viewport().get_visible_rect().size
	var gap := 28.0 if OS.get_name() == "Android" else 48.0
	popup.size = Vector2i(
		maxi(360, mini(900, int(viewport.x - gap))),
		maxi(520, mini(760, int(viewport.y - gap)))
	)

func _main_ai() -> AIClient:
	var main := get_parent()
	if main == null:
		return null
	var value = main.get("ai")
	return value if value is AIClient else null

func _attachments() -> AttachmentManager:
	var main := get_parent()
	if main == null:
		return null
	var value = main.get("attachments")
	return value if value is AttachmentManager else null

func _premium_action(button: Button, caption: String) -> void:
	var settings := get_parent().get_node_or_null("SettingsOverlay")
	if settings != null and settings.has_method("apply_premium_action"):
		settings.call("apply_premium_action", button, caption)

func _apply_main_button(button: Button, danger := false) -> void:
	var main := get_parent()
	if main != null and main.has_method("_apply_button"):
		main.call("_apply_button", button, false, danger, false)
	_premium_action(button, button.text)

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.022, 0.027, 0.048, 0.995)
	style.border_color = Color(0.38, 0.61, 0.92, 0.78)
	style.set_border_width_all(1)
	style.set_corner_radius_all(18)
	style.shadow_color = Color(0, 0, 0, 0.72)
	style.shadow_size = 18
	return style

func _source_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.047, 0.075, 0.96)
	style.border_color = Color(0.25, 0.31, 0.45, 0.62)
	style.set_border_width_all(1)
	style.set_corner_radius_all(11)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 11
	style.content_margin_bottom = 11
	return style

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 112
	add_child(layer)
	popup = PopupPanel.new() if OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false)) else Window.new()
	popup.name = "KnowledgeBasePopup"
	popup.size = Vector2i(900, 760)
	popup.wrap_controls = false
	popup.visible = false
	if popup is PopupPanel:
		(popup as PopupPanel).add_theme_stylebox_override("panel", _panel_style())
	else:
		popup.title = Brand.KNOWLEDGE_TITLE
		popup.borderless = true
		popup.close_requested.connect(func(): popup.hide())
	layer.add_child(popup)
	if not popup is PopupPanel:
		var background := Panel.new()
		background.name = "KnowledgeWindowBackground"
		background.add_to_group("desktop_popup_background")
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		background.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var dialog_style := preload("res://scripts/trenvoq_persistent_dialog.gd")
		background.add_theme_stylebox_override("panel", dialog_style.window_background_style(_panel_style()))
		popup.add_child(background)

	var margin := MarginContainer.new()
	_page_margin = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 12)
	popup.add_child(margin)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)
	margin.add_child(root)

	var header := HBoxContainer.new()
	header.name = "KnowledgeHeader"
	header.add_theme_constant_override("separation", 10)
	root.add_child(header)
	var title := Label.new()
	title.name = "KnowledgeHeading"
	title.text = Brand.KNOWLEDGE_TITLE
	title.accessibility_name = title.text
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.add_theme_font_size_override("font_size", 20)
	header.add_child(title)
	var close := Button.new()
	_page_close = close
	close.name = "KnowledgeCloseButton"
	close.tooltip_text = "Закрыть базу знаний"
	close.accessibility_name = close.tooltip_text
	close.icon = preload("res://assets/ui/caption/close.png")
	close.custom_minimum_size = Vector2(30, 30)
	close.expand_icon = true
	close.add_theme_constant_override("icon_max_width", 25)
	close.pressed.connect(func(): popup.hide())
	_apply_main_button(close)
	# General button styling resets expand_icon; restore the compact icon policy.
	close.expand_icon = true
	for state in ["normal", "hover", "pressed"]:
		close.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	header.add_child(close)

	var scroll := ScrollContainer.new()
	scroll.name = "KnowledgeContentScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)

	var intro := Label.new()
	intro.text = "Добавляйте документы и код в локальную базу знаний."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(intro)
	var safety := Label.new()
	safety.text = "Файлы не отправляются и не выполняются автоматически."
	safety.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	safety.add_theme_font_size_override("font_size", 12)
	safety.add_theme_color_override("font_color", Color("9fabc0"))
	body.add_child(safety)

	var actions := HFlowContainer.new()
	actions.name = "KnowledgeActions"
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	body.add_child(actions)
	add_files_button = Button.new()
	add_files_button.text = "Добавить файлы…"
	add_files_button.pressed.connect(func(): file_picker.popup_centered_ratio(0.78))
	_apply_main_button(add_files_button)
	actions.add_child(add_files_button)
	if OS.get_name() != "Android" and not bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false)):
		_review_draft = HelperReviewDraft.new()
		add_child(_review_draft)
		var review_button := Button.new()
		review_button.name = "OpenHelperReviewDraft"
		review_button.text = "Сохранить проверенную заметку (.txt)"
		review_button.tooltip_text = "Сохранить проверенную заметку отдельно. Без импорта и отправки."
		review_button.pressed.connect(_open_review_draft)
		_apply_main_button(review_button)
		actions.add_child(review_button)
	add_folder_button = Button.new()
	add_folder_button.text = "Добавить папку…"
	add_folder_button.visible = OS.get_name() == "Windows"
	add_folder_button.pressed.connect(func(): folder_picker.popup_centered_ratio(0.78))
	_apply_main_button(add_folder_button)
	actions.add_child(add_folder_button)
	compact_button = Button.new()
	compact_button.text = "Очистить дубликаты"
	compact_button.pressed.connect(_compact)
	_apply_main_button(compact_button)
	actions.add_child(compact_button)
	refresh_button = Button.new()
	refresh_button.text = "Обновить список"
	refresh_button.pressed.connect(_refresh)
	_apply_main_button(refresh_button)
	actions.add_child(refresh_button)
	cancel_import_button = Button.new()
	cancel_import_button.name = "KnowledgeCancelImportButton"
	cancel_import_button.text = "Остановить после текущего файла"
	cancel_import_button.visible = false
	cancel_import_button.tooltip_text = "Текущий файл завершается безопасно; следующие файлы не запускаются."
	cancel_import_button.pressed.connect(_request_import_cancel)
	_apply_main_button(cancel_import_button, true)
	actions.add_child(cancel_import_button)

	stats_label = Label.new()
	stats_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(stats_label)
	progress_label = Label.new()
	progress_label.name = "KnowledgeProgress"
	progress_label.text = "Готово к импорту."
	progress_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(progress_label)
	body.add_child(HSeparator.new())
	var source_title := Label.new()
	source_title.text = "Источники знаний"
	source_title.add_theme_font_size_override("font_size", 19)
	body.add_child(source_title)
	sources_box = VBoxContainer.new()
	sources_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sources_box.add_theme_constant_override("separation", 7)
	body.add_child(sources_box)

	_maintenance_confirmation = ConfirmationDialog.new()
	_maintenance_confirmation.title = "Подтверждение"
	_maintenance_confirmation.ok_button_text = "Подтвердить"
	_maintenance_confirmation.cancel_button_text = "Отмена"
	_maintenance_confirmation.confirmed.connect(func():
		if not is_instance_valid(_inline_host): _confirm_maintenance())
	_maintenance_confirmation.canceled.connect(func():
		if not is_instance_valid(_inline_host): _cancel_maintenance())
	_maintenance_confirmation.close_requested.connect(func():
		if not is_instance_valid(_inline_host): _cancel_maintenance())
	popup.add_child(_maintenance_confirmation)
	popup.visibility_changed.connect(func():
		if not popup.visible:
			_cancel_maintenance()
			_maintenance_confirmation.hide()
			if file_picker != null and file_picker.visible: file_picker.hide()
			if folder_picker != null and folder_picker.visible: folder_picker.hide())

	file_picker = FileDialog.new()
	file_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	file_picker.access = FileDialog.ACCESS_FILESYSTEM
	file_picker.use_native_dialog = true
	file_picker.files_selected.connect(_on_files_selected)
	if popup is PopupPanel:
		add_child(file_picker)
	else:
		file_picker.transient = true
		popup.add_child(file_picker)
	folder_picker = FileDialog.new()
	folder_picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	folder_picker.access = FileDialog.ACCESS_FILESYSTEM
	folder_picker.use_native_dialog = true
	folder_picker.dir_selected.connect(_on_folder_selected)
	if popup is PopupPanel:
		add_child(folder_picker)
	else:
		folder_picker.transient = true
		popup.add_child(folder_picker)

func _set_import_busy(value: bool) -> void:
	import_busy = value
	if add_files_button != null:
		add_files_button.disabled = value
	if add_folder_button != null:
		add_folder_button.disabled = value
	if compact_button != null:
		compact_button.disabled = value
	if refresh_button != null:
		refresh_button.disabled = value
	if sources_box != null:
		for card in sources_box.get_children():
			for control in card.find_children("*", "Button", true, false):
				var button := control as Button
				# Only the explicitly registered source actions belong to this busy gate.
				if not button.has_meta("knowledge_source_action"):
					continue
				var path := str(button.get_meta("knowledge_reindex_path", ""))
				button.disabled = value or (not path.is_empty() and not FileAccess.file_exists(path))
	if cancel_import_button != null:
		cancel_import_button.visible = value
		cancel_import_button.disabled = not value
	if not value:
		import_cancel_requested = false

func _request_import_cancel() -> void:
	if not import_busy:
		return
	import_cancel_requested = true
	if cancel_import_button != null:
		cancel_import_button.disabled = true
	if progress_label != null:
		progress_label.text = "Остановка запрошена • текущий файл будет завершён безопасно."

func _can_begin_visible_action() -> bool:
	return not import_busy and _surface_visible() and _maintenance_action.is_empty()

func _on_files_selected(paths: PackedStringArray) -> void:
	if not _can_begin_visible_action(): return
	var selected: Array = []
	for path in paths:
		selected.append(path)
	await _import_paths(selected)

func _on_folder_selected(path: String) -> void:
	if not _can_begin_visible_action(): return
	_set_import_busy(true)
	progress_label.text = "Сканирую выбранную папку…"
	var paths: Array = []
	var coverage := await _collect_supported(path, paths, OwnerResourcePolicy.value("knowledge_folder_files"))
	_set_import_busy(false)
	if bool(coverage.cancelled):
		progress_label.text = "Сканирование остановлено пользователем; импорт не запущен."
		return
	if paths.is_empty():
		progress_label.text = "Не найдено доступных поддерживаемых файлов. Ошибок обхода: %d" % coverage.errors.size()
		return
	await _import_paths(paths)
	if bool(coverage.limit_reached): progress_label.text += " • Обход неполный: достигнут предел файлов из папки; измените его в настройках."
	if not coverage.errors.is_empty(): progress_label.text += " • Непрочитанных папок: %d" % coverage.errors.size()
	if int(coverage.skipped_links) > 0: progress_label.text += " • Пропущено ссылок: %d" % coverage.skipped_links

func _collect_supported(path: String, out: Array, limit: int, state: Dictionary = {}) -> Dictionary:
	if state.is_empty(): state = {"limit_reached": false, "cancelled": false, "errors": [], "skipped_links": 0, "visited": 0}
	if bool(state.limit_reached) or bool(state.cancelled): return state
	if limit < 0:
		state.errors.append("Invalid negative folder budget")
		return state
	var dir := DirAccess.open(path)
	if dir == null:
		state.errors.append(path)
		return state
	dir.list_dir_begin()
	while true:
		if import_cancel_requested:
			state.cancelled = true
			break
		var name := dir.get_next()
		if name.is_empty(): break
		if name in [".", ".."] or name.begins_with("."): continue
		state.visited = int(state.visited) + 1
		var is_directory := dir.current_is_dir()
		var full := path.path_join(name)
		if dir.is_link(full):
			state.skipped_links = int(state.skipped_links) + 1
		elif is_directory:
			await _collect_supported(full, out, limit, state)
		elif _is_supported(full):
			if limit > 0 and out.size() >= limit:
				state.limit_reached = true
				break
			out.append(full)
		if bool(state.limit_reached) or bool(state.cancelled): break
		if int(state.visited) % 128 == 0 and is_inside_tree(): await get_tree().process_frame
	dir.list_dir_end()
	return state

func _is_supported(path: String) -> bool:
	var ai := _main_ai()
	return ai != null and ai.supported_learning_files().has(path.get_extension().to_lower())

func _import_paths(paths: Array) -> void:
	if import_busy or not _maintenance_action.is_empty():
		return
	var ai := _main_ai()
	if ai == null:
		progress_label.text = "База знаний недоступна."
		return
	_set_import_busy(true)
	var ok_count := 0
	var duplicate_count := 0
	var failures: PackedStringArray = PackedStringArray()
	var processed_count := 0
	for i in range(paths.size()):
		if import_cancel_requested:
			break
		var path := str(paths[i])
		progress_label.text = "Импорт %d/%d • %s" % [i + 1, paths.size(), path.get_file()]
		await get_tree().process_frame
		# Cancellation before the extraction/import call must not dispatch another file.
		if import_cancel_requested:
			break
		var result := await _import_one(path)
		processed_count += 1
		if _true_flag(result, "ok"):
			ok_count += 1
			if _true_flag(result, "duplicate") or _true_flag(result, "skipped"):
				duplicate_count += 1
		else:
			failures.append("%s: %s" % [path.get_file(), str(result.get("error", "ошибка"))])
		await get_tree().process_frame
	var stopped := import_cancel_requested
	_set_import_busy(false)
	var failure_text := ""
	if not failures.is_empty():
		var visible_failures := failures.slice(0, OwnerResourcePolicy.count(failures.size(), "knowledge_failure_items"))
		failure_text = " • Ошибки: " + " | ".join(visible_failures)
		if failures.size() > visible_failures.size():
			failure_text += " • ещё %d" % (failures.size() - visible_failures.size())
	var duplicate_text := ""
	if duplicate_count > 0:
		duplicate_text = " • Уже были в базе: %d" % duplicate_count
	var stop_text := " • Остановлено пользователем" if stopped else ""
	progress_label.text = "Обработано: %d/%d • успешно %d%s%s%s" % [processed_count, paths.size(), ok_count, duplicate_text, stop_text, failure_text]
	_refresh()

func _import_one(path: String, force_reindex := false) -> Dictionary:
	var ai := _main_ai()
	if ai == null:
		return {"ok": false, "error": "AIClient недоступен"}
	if not _is_supported(path):
		return {"ok": false, "error": "Формат не поддерживается для базы знаний"}
	var base_meta := {"scope": "core_knowledge", "imported_by": "knowledge_base", "force_reindex": force_reindex}
	var direct := ai.learn_from_file(path, base_meta)
	if bool(direct.get("ok", false)):
		return direct
	if not bool(direct.get("requires_extractor", false)):
		return direct
	var files := _attachments()
	if files == null:
		return {"ok": false, "error": "File Intelligence не подключён"}
	var analyzed: Dictionary = await files.extract_for_knowledge(path)
	if not bool(analyzed.get("ok", false)) or not bool(analyzed.get("analyzed", false)):
		return {"ok": false, "error": str(analyzed.get("analysis_error", analyzed.get("error", "Не удалось извлечь содержимое")))}
	var content := str(analyzed.get("content", "")).strip_edges()
	if content.is_empty():
		return {"ok": false, "error": "File Intelligence не извлёк текст"}
	return ai.learn_from_extracted_file(path, content, {
		"scope": "core_knowledge",
		"imported_by": "file_intelligence_local",
		"detected_kind": analyzed.get("kind", "document"),
		"document_metadata": analyzed.get("metadata", {}),
		"truncated": analyzed.get("truncated", false),
		"visual_used": false,
		"external_ai_required": false,
		"force_reindex": force_reindex
	})

func _refresh() -> void:
	# Leave the current list and progress stable until the pending operation settles.
	if import_busy:
		return
	var ai := _main_ai()
	if ai == null or stats_label == null:
		return
	var stats: Dictionary = ai.knowledge_stats()
	stats_label.text = "Источников: %d • фрагментов: %d • %s" % [int(stats.get("sources", 0)), int(stats.get("chunks", 0)), _human_size(int(stats.get("bytes", 0)))]
	stats_label.tooltip_text = "Копий: %d • редакций: %d • структурированных записей: %d • категории: %s" % [int(stats.get("source_aliases", 0)), int(stats.get("source_revisions_total", 0)), int(stats.get("structured_records", 0)), _format_kinds(stats.get("kinds", {}))]
	for child in sources_box.get_children():
		sources_box.remove_child(child)
		child.queue_free()
	var sources: Array = ai.knowledge_sources()
	if sources.is_empty():
		var empty := Label.new()
		empty.text = "База знаний пока пуста. Добавьте файл или папку."
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sources_box.add_child(empty)
		return
	for source in sources:
		if source is Dictionary:
			_add_source_card(source)

func _add_source_card(source: Dictionary) -> void:
	var source_path := str(source.get("source", "manual"))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _source_style())
	sources_box.add_child(panel)
	var card := VBoxContainer.new()
	card.add_theme_constant_override("separation", 9)
	panel.add_child(card)

	var name := Label.new()
	name.text = source_path.get_file() if source_path != "manual" else "Ручные знания"
	if source_path.begins_with("autonomous_research:"):
		var heading := str(source.get("display_title", "")).strip_edges()
		var components := source_path.split(":")
		var provider := components[1] if components.size() > 1 else ""
		name.text = heading if not heading.is_empty() else "Материал исследования" + (" (%s)" % provider.left(40) if not provider.is_empty() else "")
	name.tooltip_text = name.text + "\n" + source_path
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.add_theme_font_size_override("font_size", 16)
	card.add_child(name)
	var registry_details := ""
	var fingerprint := str(source.get("fingerprint_sha256", ""))
	if not fingerprint.is_empty():
		registry_details = " • rev:%d • SHA:%s" % [int(source.get("revision", 1)), fingerprint.substr(0, 10)]
	var aliases = source.get("aliases", [])
	if aliases is Array and not aliases.is_empty():
		registry_details += " • копий:%d" % aliases.size()
	var details := Label.new()
	var count := int(source.get("chunks", 0))
	var noun := "фрагментов"
	if count % 100 < 11 or count % 100 > 14:
		if count % 10 == 1: noun = "фрагмент"
		elif count % 10 >= 2 and count % 10 <= 4: noun = "фрагмента"
	details.text = "%d %s" % [count, noun]
	details.tooltip_text = "%s\n%s%s" % [source_path, _format_kinds(source.get("kinds", {})), registry_details]
	details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_theme_font_size_override("font_size", 11)
	details.add_theme_color_override("font_color", Color("a9b4c8"))
	card.add_child(details)

	var source_actions := HFlowContainer.new()
	source_actions.add_theme_constant_override("h_separation", 8)
	source_actions.add_theme_constant_override("v_separation", 4)
	card.add_child(source_actions)
	if source_path != "manual":
		var reindex := Button.new()
		reindex.text = "Обновить знания"
		reindex.custom_minimum_size = Vector2(150, 34)
		reindex.tooltip_text = "Повторно прочитать исходный файл и обновить знания"
		reindex.set_meta("knowledge_source_action", true)
		reindex.set_meta("knowledge_reindex_path", source_path)
		reindex.disabled = import_busy or not FileAccess.file_exists(source_path)
		reindex.pressed.connect(_reindex.bind(source_path))
		_apply_main_button(reindex)
		if not reindex.has_meta(&"settings_action_label"): reindex.custom_minimum_size.x = 0
		reindex.clip_text = false
		source_actions.add_child(reindex)
	var remove := Button.new()
	remove.icon = preload("res://assets/ui/icon_delete.svg")
	remove.custom_minimum_size = Vector2(30, 30)
	remove.expand_icon = true
	remove.add_theme_constant_override("icon_max_width", 25)
	remove.accessibility_name = "Удалить источник из базы знаний"
	remove.tooltip_text = "Удалить этот источник из локальной базы знаний"
	remove.set_meta("knowledge_source_action", true)
	remove.disabled = import_busy
	remove.pressed.connect(_delete_source.bind(source_path))
	_apply_main_button(remove, true)
	for state in ["normal", "hover", "pressed"]:
		remove.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	_premium_action(remove, "Удалить источник из базы знаний")
	source_actions.add_child(remove)

func _cancel_maintenance() -> void:
	_maintenance_action = ""
	_maintenance_source = ""

func _delete_source(source: String) -> void:
	if import_busy or not _surface_visible() or not _maintenance_action.is_empty():
		return
	_maintenance_action = "delete"
	_maintenance_source = source
	_present_maintenance("Удалить только запись из базы знаний? Исходный файл не удаляется.\n" + source)

func _present_maintenance(message: String) -> void:
	if is_instance_valid(_inline_host):
		_inline_confirm.call("Подтверждение", message, _confirm_maintenance, _cancel_maintenance)
		return
	_maintenance_confirmation.dialog_text = message
	_maintenance_confirmation.popup_centered(Vector2i(380, 160))

func _confirm_maintenance() -> void:
	var action := _maintenance_action
	var source := _maintenance_source
	_cancel_maintenance()
	if import_busy or not _surface_visible():
		return
	if action == "delete":
		_perform_delete(source)
	elif action == "compact":
		_perform_compact()

func _perform_delete(source: String) -> void:
	var ai := _main_ai()
	if ai == null or import_busy:
		return
	var result := ai.remove_knowledge_source(source)
	progress_label.text = "Источник удалён из базы знаний." if _true_flag(result, "ok") else "Не удалось удалить источник: " + str(result.get("error", "ошибка"))
	_refresh()

func _reindex(source: String) -> void:
	if not _can_begin_visible_action() or not FileAccess.file_exists(source):
		return
	_set_import_busy(true)
	progress_label.text = "Обновление знаний • %s" % source.get_file()
	await get_tree().process_frame
	if import_cancel_requested:
		_set_import_busy(false)
		progress_label.text = "Отменено до начала обновления знаний."
		_refresh()
		return
	var result := await _import_one(source, true)
	_set_import_busy(false)
	progress_label.text = "Переиндексация завершена." if _true_flag(result, "ok") else "Ошибка переиндексации: %s" % str(result.get("error", ""))
	_refresh()

func _compact() -> void:
	if import_busy or not _surface_visible() or not _maintenance_action.is_empty():
		return
	_maintenance_action = "compact"
	_present_maintenance("Удалить повторяющиеся записи внутри базы знаний? Исходные файлы не меняются.")

func _perform_compact() -> void:
	var ai := _main_ai()
	if ai == null or import_busy:
		return
	var result := ai.compact_knowledge()
	progress_label.text = "Удалено дубликатов: %d" % int(result.get("duplicates_removed", 0)) if _true_flag(result, "ok") else "Не удалось очистить дубликаты: " + str(result.get("error", "ошибка"))
	_refresh()

func _true_flag(result: Dictionary, key: String) -> bool:
	var value: Variant = result.get(key, false)
	return value is bool and value

func _format_kinds(value: Variant) -> String:
	if not value is Dictionary or value.is_empty():
		return "knowledge"
	var parts: PackedStringArray = PackedStringArray()
	for key in value.keys():
		parts.append("%s:%d" % [str(key), int(value.get(key, 0))])
	parts.sort()
	return ", ".join(parts)

func _human_size(bytes: int) -> String:
	if bytes < 1024:
		return "%d B" % bytes
	if bytes < 1024 * 1024:
		return "%.1f KB" % (float(bytes) / 1024.0)
	if bytes < 1024 * 1024 * 1024:
		return "%.1f MB" % (float(bytes) / 1048576.0)
	return "%.2f GB" % (float(bytes) / 1073741824.0)
