class_name AuroraWorkOverlay
extends Node

var popup: Window
var manager: AuroraWorkManager
var project_select: OptionButton
var title_edit: LineEdit
var instructions_edit: TextEdit
var files_label: Label
var prompt_edit: TextEdit
var output_edit: LineEdit
var progress_bar: ProgressBar
var status_label: Label
var result_edit: TextEdit
var file_dialog: FileDialog
var run_button: Button
var work_button: Button
var _launch_inflight := false
# Unsaved form belongs to the project displayed, not whichever project the
# store later selects. Drafts are session-only and never written implicitly.
var _form_project_id := ""
var _form_saved_title := ""
var _form_saved_instructions := ""
var _project_drafts: Dictionary = {}
var _file_dialog_project_id := ""

func _ready() -> void:
	if OS.get_name() == "Android":
		return
	await get_tree().process_frame
	manager = get_parent().get_node_or_null("WorkManager") as AuroraWorkManager
	if manager == null:
		return
	_build_ui()
	_inject_work_button()
	manager.task_progress.connect(_on_task_progress)
	manager.task_finished.connect(_on_task_finished)
	manager.task_failed.connect(_on_task_failed)
	manager.task_state_changed.connect(_on_task_state_changed)

func _inject_work_button() -> void:
	var main := get_parent()
	if main == null:
		return
	var existing := main.find_child("WorkButton", true, false) as Button
	if existing != null:
		work_button = existing
		return
	var host := main.find_child("SidebarContent", true, false) as VBoxContainer
	if host == null:
		return
	work_button = Button.new()
	work_button.name = "WorkButton"
	work_button.text = "Работа"
	work_button.tooltip_text = "Проекты и длинные задачи TRENVOQ AI"
	work_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	work_button.custom_minimum_size.y = 44
	work_button.pressed.connect(show_work)
	host.add_child(work_button)
	var settings_button := host.get_node_or_null("SettingsButton") as Button
	if settings_button != null:
		host.move_child(work_button, settings_button.get_index())
	if main.has_method("_apply_button"):
		main.call("_apply_button", work_button, false, false, false)

func show_work() -> void:
	if popup == null:
		return
	_refresh_projects()
	_fit_popup()
	var desktop_dialog := preload("res://scripts/trenvoq_persistent_dialog.gd")
	desktop_dialog.open(popup, get_window(), popup.size, Vector2i(720, 560))

func _fit_popup() -> void:
	var viewport := get_viewport().get_visible_rect().size
	popup.size = Vector2i(
		maxi(720, mini(1180, int(viewport.x - 48.0))),
		maxi(560, mini(780, int(viewport.y - 48.0)))
	)

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 125
	add_child(layer)
	popup = Window.new()
	popup.name = "AuroraWorkPopup"
	popup.size = Vector2i(1180, 780)
	popup.visible = false
	popup.title = "Работа TRENVOQ AI"
	popup.borderless = true
	popup.close_requested.connect(_close_work)
	layer.add_child(popup)
	var background := Panel.new()
	background.name = "WorkWindowBackground"
	background.add_to_group("desktop_popup_background")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dialog_style := preload("res://scripts/trenvoq_persistent_dialog.gd")
	background.add_theme_stylebox_override("panel", dialog_style.window_background_style(_panel_style()))
	popup.add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 22)
	popup.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	margin.add_child(root)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	root.add_child(header)
	var heading := Label.new()
	heading.text = "Работа TRENVOQ AI"
	heading.add_theme_font_size_override("font_size", 28)
	heading.add_theme_color_override("font_color", Color("f4f6ff"))
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading)
	var new_project := Button.new()
	new_project.name = "WorkNewProjectButton"
	new_project.text = "Новый проект"
	new_project.pressed.connect(_create_project)
	header.add_child(new_project)
	var close := Button.new()
	close.name = "WorkCloseButton"
	close.text = "Закрыть"
	close.pressed.connect(_close_work)
	header.add_child(close)

	var body := HSplitContainer.new()
	body.name = "WorkSplit"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.split_offset = 300
	root.add_child(body)

	var left_scroll := ScrollContainer.new()
	left_scroll.name = "WorkProjectScroll"
	left_scroll.custom_minimum_size.x = 280
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(left_scroll)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 9)
	left_scroll.add_child(left)

	_add_label(left, "Рабочее пространство", 18)
	project_select = OptionButton.new()
	project_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	project_select.item_selected.connect(_on_project_selected)
	left.add_child(project_select)
	title_edit = LineEdit.new()
	title_edit.placeholder_text = "Название проекта"
	left.add_child(title_edit)
	instructions_edit = TextEdit.new()
	instructions_edit.placeholder_text = "Постоянные инструкции проекта"
	instructions_edit.custom_minimum_size.y = 120
	instructions_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	left.add_child(instructions_edit)
	var save_project := Button.new()
	save_project.text = "Сохранить инструкции"
	save_project.size_flags_horizontal = Control.SIZE_SHRINK_END
	save_project.pressed.connect(_save_project)
	left.add_child(save_project)

	_add_label(left, "Источники", 18)
	files_label = Label.new()
	files_label.text = "Файлы не добавлены"
	files_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(files_label)
	var add_files := Button.new()
	add_files.text = "Добавить файлы"
	add_files.size_flags_horizontal = Control.SIZE_SHRINK_END
	add_files.pressed.connect(_open_file_dialog)
	left.add_child(add_files)

	var right_scroll := ScrollContainer.new()
	right_scroll.name = "WorkTaskScroll"
	right_scroll.custom_minimum_size.x = 360
	right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(right_scroll)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 9)
	right_scroll.add_child(right)
	_add_label(right, "Длинная задача", 18)
	prompt_edit = TextEdit.new()
	prompt_edit.placeholder_text = "Опиши, какой результат нужен."
	prompt_edit.custom_minimum_size.y = 160
	prompt_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	right.add_child(prompt_edit)
	output_edit = LineEdit.new()
	output_edit.placeholder_text = "Имя результата, например report.md (необязательно)"
	right.add_child(output_edit)

	var run_row := HBoxContainer.new()
	run_row.add_theme_constant_override("separation", 10)
	right.add_child(run_row)
	run_button = Button.new()
	run_button.text = "Запустить задачу"
	run_button.disabled = true
	run_button.custom_minimum_size = Vector2(170, 44)
	run_button.pressed.connect(_run_work)
	run_row.add_child(run_button)
	progress_bar = ProgressBar.new()
	progress_bar.min_value = 0
	progress_bar.max_value = 100
	progress_bar.value = 0
	progress_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	progress_bar.show_percentage = true
	run_row.add_child(progress_bar)

	status_label = Label.new()
	status_label.text = "Выберите или создайте проект."
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_color_override("font_color", Color("8ddfff"))
	right.add_child(status_label)
	_add_label(right, "Последний результат", 18)
	result_edit = TextEdit.new()
	result_edit.editable = false
	result_edit.custom_minimum_size.y = 170
	result_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	right.add_child(result_edit)

	file_dialog = _make_file_dialog(true)

func _make_file_dialog(native: bool) -> FileDialog:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = native
	dialog.transient = true
	dialog.files_selected.connect(_on_files_selected.bind(dialog))
	dialog.canceled.connect(_on_file_dialog_cancelled.bind(dialog))
	popup.add_child(dialog)
	return dialog

func _invalidate_file_dialog() -> void:
	_file_dialog_project_id = ""
	if is_instance_valid(file_dialog):
		file_dialog.hide()

func _close_work() -> void:
	_remember_project_form()
	_invalidate_file_dialog()
	popup.hide()

func _on_file_dialog_cancelled(source: FileDialog) -> void:
	if source == file_dialog:
		_file_dialog_project_id = ""

func _open_file_dialog() -> void:
	if not _file_dialog_project_id.is_empty():
		return
	var project_id := manager.store.active_project_id
	if project_id.is_empty() or project_id != _form_project_id or not manager.store.project_persistence_confirmed(project_id):
		status_label.text = "Выбор проекта не подтверждён."
		return
	# A fresh dialog identity fences delayed callbacks from earlier native
	# selections, even if a different project opens a new dialog.
	var native := file_dialog.use_native_dialog
	var prior_dir := file_dialog.current_dir
	file_dialog.hide()
	file_dialog.queue_free()
	file_dialog = _make_file_dialog(native)
	file_dialog.current_dir = prior_dir
	_file_dialog_project_id = project_id
	file_dialog.popup_centered_ratio(0.75)

func _remember_project_form() -> void:
	if _form_project_id.is_empty():
		return
	var draft := {"prompt": prompt_edit.text, "output": output_edit.text}
	if title_edit.text != _form_saved_title:
		draft["title"] = title_edit.text
	if instructions_edit.text != _form_saved_instructions:
		draft["instructions"] = instructions_edit.text
	_project_drafts[_form_project_id] = draft

func _refresh_projects() -> void:
	project_select.clear()
	var projects := manager.store.all_projects()
	for project in projects:
		project_select.add_item(str(project.get("title", "Проект")))
		project_select.set_item_metadata(project_select.item_count - 1, str(project.get("id", "")))
	if projects.is_empty():
		if manager.store.recovery_blocked:
			status_label.text = "Хранилище проектов недоступно. Исходные данные сохранены."
			run_button.disabled = true
			return
		_create_project()
		return
	var active := manager.store.active_project_id
	for i in range(project_select.item_count):
		if str(project_select.get_item_metadata(i)) == active:
			project_select.selected = i
			break
	_load_selected_project()

func _create_project() -> void:
	_invalidate_file_dialog()
	var project := manager.store.create_project("Новый проект", "")
	var id := str(project.get("id", ""))
	if id.is_empty() or not manager.store.project_persistence_confirmed(id):
		status_label.text = "Создание проекта не подтверждено. Не повторяйте до проверки хранилища."
		run_button.disabled = true
		return
	_refresh_projects()
	_load_selected_project()

func _on_project_selected(index: int) -> void:
	if index < 0:
		return
	var id := str(project_select.get_item_metadata(index))
	if id != _form_project_id:
		_invalidate_file_dialog()
	if not manager.store.set_active(id) or not manager.store.project_persistence_confirmed(id):
		status_label.text = "Не удалось подтвердить выбор проекта."
		run_button.disabled = true
		return
	_load_selected_project()

func _load_selected_project() -> void:
	_remember_project_form()
	var project := manager.store.get_active_project()
	var project_id := str(project.get("id", ""))
	if _form_project_id != project_id:
		_invalidate_file_dialog()
	if project_id.is_empty():
		_form_project_id = ""
		title_edit.clear()
		instructions_edit.clear()
		prompt_edit.clear()
		output_edit.clear()
		status_label.text = "Нет доступного проекта."
		run_button.disabled = true
		return
	_form_project_id = project_id
	_form_saved_title = str(project.get("title", ""))
	_form_saved_instructions = str(project.get("instructions", ""))
	var draft: Dictionary = _project_drafts.get(project_id, {})
	title_edit.text = str(draft.get("title", _form_saved_title))
	instructions_edit.text = str(draft.get("instructions", _form_saved_instructions))
	prompt_edit.text = str(draft.get("prompt", ""))
	output_edit.text = str(draft.get("output", ""))
	_show_confirmed_sources(project)
	var tasks: Array = project.get("tasks", [])
	if not manager.store.project_persistence_confirmed(project_id):
		progress_bar.visible = false
		progress_bar.value = 0
		result_edit.clear()
		status_label.text = "Состояние задачи не подтверждено. Проверьте хранилище."
		_update_run_availability()
		return
	if not tasks.is_empty():
		var latest: Dictionary = tasks[0]
		_show_task_progress(latest)
		status_label.text = _task_status_text(latest)
		result_edit.text = str(latest.get("result", ""))
	else:
		progress_bar.visible = true
		progress_bar.value = 0
		status_label.text = "Проект выбран. Работоспособность ядра ещё не проверена."
		result_edit.clear()
	_update_run_availability(not manager.running and not _launch_inflight)

func _show_confirmed_sources(project: Dictionary) -> void:
	var files: Array = project.get("files", [])
	files_label.text = "Файлы не добавлены" if files.is_empty() else "• " + "\n• ".join(files)

func _show_task_progress(task: Dictionary) -> void:
	var progress := float(task.get("progress", 0))
	var confirmed := progress < 100 or manager.store.project_persistence_confirmed(str(task.get("project_id", "")))
	progress_bar.visible = confirmed
	progress_bar.value = progress if confirmed else 0.0

func _task_status_text(task: Dictionary) -> String:
	if bool(task.get("requires_user_action", false)):
		return "Требуется проверка результата перед повтором."
	match str(task.get("status", "")):
		AuroraWorkStore.STATE_COMPLETED:
			if not manager.store.project_persistence_confirmed(str(task.get("project_id", ""))):
				return "Сохранение результата не подтверждено."
			return "Готово • %s" % str(task.get("artifact_path", ""))
		AuroraWorkStore.STATE_FAILED:
			return "Не удалось выполнить задачу."
		AuroraWorkStore.STATE_CANCELLED:
			return "Задача отменена."
		AuroraWorkStore.STATE_PAUSED:
			return "Задача приостановлена."
		AuroraWorkStore.STATE_INTERRUPTED:
			return "Выполнение прервано."
		AuroraWorkStore.STATE_PARTIAL:
			return "Задача выполнена частично."
		AuroraWorkStore.STATE_RUNNING:
			return "Локальный ИИ выполняет задачу."
		AuroraWorkStore.STATE_QUEUED:
			return "Задача в очереди."
	return "Состояние задачи не подтверждено."

func _project_unavailable_reason() -> String:
	if manager == null or _form_project_id != manager.store.active_project_id or manager.store.recovery_blocked or not manager.store.project_persistence_confirmed(manager.store.active_project_id):
		return "Проект недоступен."
	if not ComputerClient.master_enabled_from(self):
		return "Общий стоп включён."
	var main := get_parent()
	var ai = main.get("ai") if main != null else null
	if not ai is AIClient or not ai.is_available():
		return "Локальное ядро недоступно."
	return ""

func _start_block_reason() -> String:
	if _launch_inflight or (manager != null and manager.running):
		return "Идёт выполнение задачи."
	return _project_unavailable_reason()

func _can_start_project() -> bool:
	return _start_block_reason().is_empty()

func _update_run_availability(show_reason := false) -> void:
	var reason := _start_block_reason()
	run_button.disabled = not reason.is_empty()
	run_button.tooltip_text = reason
	if show_reason and not reason.is_empty():
		status_label.text = reason

func _save_project() -> bool:
	var id := manager.store.active_project_id
	if id.is_empty() or id != _form_project_id or not manager.store.project_persistence_confirmed(id):
		status_label.text = "Запись инструкций не подтверждена. Исходный текст остаётся в поле."
		return false
	if not manager.store.update_project(id, title_edit.text, instructions_edit.text) or not manager.store.project_persistence_confirmed(id):
		status_label.text = "Запись инструкций не подтверждена. Исходный текст остаётся в поле."
		return false
	var saved := manager.store.get_project(id)
	_form_saved_title = str(saved.get("title", ""))
	_form_saved_instructions = str(saved.get("instructions", ""))
	title_edit.text = _form_saved_title
	instructions_edit.text = _form_saved_instructions
	_refresh_projects()
	status_label.text = "Инструкции проекта сохранены"
	return true

func _on_files_selected(paths: PackedStringArray, source: FileDialog) -> void:
	if source != file_dialog or _file_dialog_project_id.is_empty():
		return
	var id := _file_dialog_project_id
	_file_dialog_project_id = ""
	if not popup.visible or id != manager.store.active_project_id or id != _form_project_id or not manager.store.project_persistence_confirmed(id):
		status_label.text = "Проект изменился. Выберите файлы заново."
		return
	if paths.is_empty():
		status_label.text = "Файлы не выбраны."
		return
	for path in paths:
		if not manager.store.add_file(id, path) or not manager.store.project_persistence_confirmed(id):
			status_label.text = "Добавление файлов подтверждено не полностью. Проверьте список перед повтором."
			run_button.disabled = not _can_start_project()
			return
		# Each successful read-back updates only the source list; a subsequent
		# failed add must not hide the already-confirmed subset.
		_show_confirmed_sources(manager.store.get_project(id))
	_load_selected_project()
	status_label.text = "Источники добавлены в проект"

func submit_composer_text(value: String) -> bool:
	var prompt := value.strip_edges()
	if prompt.is_empty() or popup == null or run_button == null or _launch_inflight or manager.running:
		return false
	if not popup.visible:
		show_work()
	if not popup.visible or not _can_start_project():
		return false
	prompt_edit.text = prompt
	return _begin_work()

func _run_work() -> void:
	_begin_work()

func _begin_work() -> bool:
	if not _can_start_project():
		_update_run_availability(true)
		return false
	var prompt := prompt_edit.text.strip_edges()
	if prompt.is_empty():
		status_label.text = "Сначала опиши задачу"
		return false
	var project_id := manager.store.active_project_id
	var output_name := output_edit.text
	_launch_inflight = true
	_update_run_availability()
	if not _save_project():
		_launch_inflight = false
		_update_run_availability()
		return false
	if project_id != manager.store.active_project_id or manager.running or not _project_unavailable_reason().is_empty():
		_launch_inflight = false
		_update_run_availability(true)
		return false
	progress_bar.visible = true
	progress_bar.value = 2
	status_label.text = "Запускаю задачу TRENVOQ AI…"
	_execute_work(project_id, prompt, output_name)
	return true

func _execute_work(project_id: String, prompt: String, output_name: String) -> void:
	var result: Dictionary = await manager.run_task(project_id, prompt, output_name)
	_launch_inflight = false
	_update_run_availability()
	if manager.store.active_project_id != project_id or _form_project_id != project_id:
		return
	var completed_id := str(result.get("task_id", ""))
	var task := _selected_event_task(project_id, completed_id)
	if not completed_id.is_empty() and task.is_empty():
		return
	if not task.is_empty():
		_show_task_progress(task)
		status_label.text = _task_status_text(task)
		result_edit.text = str(task.get("result", ""))
	elif result.get("ok", false):
		status_label.text = "Результат не подтверждён хранилищем."
	else:
		progress_bar.visible = true
		progress_bar.value = 0
		status_label.text = "Не удалось запустить задачу."

# Render only the selected project's latest persisted task. A terminal event
# from another project must still refresh the shared busy gate, not its form.
func _selected_event_task(project_id: String, task_id: String) -> Dictionary:
	if manager.store.active_project_id != project_id or _form_project_id != project_id:
		return {}
	if not manager.store.project_persistence_confirmed(project_id):
		status_label.text = "Состояние задачи не подтверждено. Проверьте хранилище."
		progress_bar.visible = false
		progress_bar.value = 0
		result_edit.clear()
		run_button.disabled = true
		return {}
	var tasks: Array = manager.store.get_project(project_id).get("tasks", [])
	if tasks.is_empty() or str(tasks[0].get("id", "")) != task_id:
		return {}
	return tasks[0]

func _on_task_state_changed(project_id: String, task_id: String, _state: String) -> void:
	_update_run_availability()
	var task := _selected_event_task(project_id, task_id)
	if task.is_empty():
		return
	_show_task_progress(task)
	status_label.text = _task_status_text(task)
	result_edit.text = str(task.get("result", ""))

func _on_task_progress(project_id: String, task_id: String, progress: int, message: String) -> void:
	var task := _selected_event_task(project_id, task_id)
	if task.is_empty() or int(task.get("progress", -1)) != progress:
		return
	if task.get("status", "") not in [AuroraWorkStore.STATE_RUNNING, AuroraWorkStore.STATE_COMPLETED]:
		return
	if progress >= 100:
		_show_task_progress(task)
		status_label.text = _task_status_text(task)
		return
	progress_bar.visible = true
	progress_bar.value = progress
	status_label.text = message.replace("AuroraFox", "TRENVOQ AI")

func _on_task_finished(project_id: String, task_id: String, artifact_path: String) -> void:
	_update_run_availability()
	var task := _selected_event_task(project_id, task_id)
	if task.is_empty() or task.get("status", "") != AuroraWorkStore.STATE_COMPLETED or task.get("artifact_path", "") != artifact_path:
		return
	_show_task_progress(task)
	status_label.text = _task_status_text(task)
	result_edit.text = str(task.get("result", ""))

func _on_task_failed(project_id: String, task_id: String, _message: String) -> void:
	_update_run_availability()
	var task := _selected_event_task(project_id, task_id)
	if task.is_empty() or task.get("status", "") not in [AuroraWorkStore.STATE_FAILED, AuroraWorkStore.STATE_INTERRUPTED]:
		return
	_show_task_progress(task)
	status_label.text = _task_status_text(task)
	result_edit.text = str(task.get("result", ""))

func _add_label(parent: Control, text: String, size: int) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color("f4f6ff"))
	parent.add_child(label)

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.03, 0.055, 1.0)
	style.border_color = Color(0.38, 0.65, 1.0, 0.72)
	style.set_border_width_all(1)
	style.set_corner_radius_all(18)
	style.shadow_color = Color(0, 0, 0, 0.72)
	style.shadow_size = 18
	return style
