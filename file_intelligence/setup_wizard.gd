class_name AuroraFileSetupWizard
extends Node

const STATE_PATH := "user://aurora_file_setup_state"
const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
var operation := TrenvoqModuleSetupOperation.new()
var popup: Window
var content: VBoxContainer
var inline_host: VBoxContainer
var progress: ProgressBar
var stage_label: Label
var detail_label: Label
var install_button: Button
var cancel_button: Button
var later_button: Button
var test_button: Button
var setup_pid := 0
var poll_timer := 0.0
var _repair_required := false

func _supports_setup_platform() -> bool:
	return OS.get_name() == "Windows"

func _ready() -> void:
	if not _supports_setup_platform(): return
	_build_ui()
	set_process(true)
	call_deferred("_connect_manager")

func _connect_manager() -> void:
	var manager := _manager()
	if manager != null and not manager.file_setup_required.is_connected(show_setup):
		manager.file_setup_required.connect(show_setup)

func _manager() -> AttachmentManager:
	var main := get_parent()
	return main.get("attachments") as AttachmentManager if main != null else null

func _process(delta: float) -> void:
	if operation.pid <= 0: return
	poll_timer -= delta
	if poll_timer <= 0.0:
		poll_timer = 0.35
		_read_state()

func build_inline(parent: VBoxContainer) -> void:
	if not _supports_setup_platform() or parent == null: return
	if popup == null: _build_ui()
	if content == null: return
	if inline_host == parent and content.get_parent() == parent:
		_sync()
		return
	inline_host = parent
	_set_inline_action_caption(cancel_button, "Отменить подготовку")
	if content.get_parent() != parent: content.reparent(parent, false)
	later_button.hide()
	popup.hide()
	parent.tree_exiting.connect(func():
		if is_instance_valid(content) and is_instance_valid(popup) and content.get_parent() == parent:
			content.reparent(popup, false)
		if inline_host == parent: inline_host = null
	, CONNECT_ONE_SHOT)
	_sync()

func show_setup() -> void:
	if popup == null: return
	# First use can open the same settings block directly without nested wizard.
	var settings := get_parent().get_node_or_null("SettingsOverlay")
	if settings != null and settings.has_method("show_module_setup") and bool(settings.call("show_module_setup", "FileSetup")):
		return
	if is_instance_valid(inline_host) and inline_host.is_visible_in_tree():
		install_button.grab_focus()
		return
	if content.get_parent() != popup: content.reparent(popup, false)
	later_button.show()
	PersistentDialog.open(popup, get_window(), Vector2i(610, 280), Vector2i(440, 220))
	_sync()

func _build_ui() -> void:
	if popup != null: return
	var layer := CanvasLayer.new()
	layer.layer = 92
	add_child(layer)
	var theme := preload("res://ui/themes/AuroraFoxTheme.tres")
	popup = PersistentDialog.create(layer, "Обработка файлов", Vector2i(610, 280), theme.get_stylebox(&"panel", &"PopupPanel") as StyleBoxFlat)
	popup.visibility_changed.connect(func():
		if not popup.visible and is_instance_valid(inline_host) and content.get_parent() == popup:
			content.reparent(inline_host, false)
			later_button.hide()
	)
	content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 8)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	popup.add_child(content)
	stage_label = Label.new()
	stage_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(stage_label)
	progress = ProgressBar.new()
	progress.max_value = 100
	progress.custom_minimum_size.y = 20
	content.add_child(progress)
	detail_label = Label.new()
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(detail_label)
	var row := HFlowContainer.new()
	row.name = "FileSetupActions"
	row.add_theme_constant_override("h_separation", 8)
	content.add_child(row)
	later_button = _action(row, "FileSetupLater", "Закрыть", func(): popup.hide())
	install_button = _action(row, "FileSetupInstall", "Подготовить модуль", _start_install)
	test_button = _action(row, "FileSetupTest", "Проверить обработку", _test_only)
	cancel_button = _action(row, "FileSetupCancel", "Отмена", _cancel_install)
	_sync()

# Dynamic captions must not restore visible text over an icon-only action.
func _set_inline_action_caption(button: Button, caption: String) -> void:
	var settings := get_parent().get_node_or_null("SettingsOverlay")
	if (is_instance_valid(inline_host) or button.has_meta(&"settings_action_label")) and settings != null and settings.has_method("apply_premium_action"):
		settings.call("apply_premium_action", button, caption)
		if button.has_meta(&"settings_action_label"): return
	button.text = caption

func _action(parent: Control, name_value: String, text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.name = name_value
	button.text = text
	button.custom_minimum_size.y = 28
	button.pressed.connect(callback)
	parent.add_child(button)
	return button

func _setup_process_running(pid: int) -> bool:
	return OS.is_process_running(pid)

func _launch_setup_process(args: PackedStringArray) -> int:
	return OS.create_process("powershell.exe", args, false)

func _start_install() -> void:
	var active_manager := _manager()
	if active_manager != null and active_manager.intelligence.is_processing_busy():
		operation.message = "Предыдущая обработка ещё не завершена."
		_sync()
		return
	if not operation.claim():
		_sync()
		return
	var manager := _manager()
	if manager != null and manager.file_runtime_ready() and not _repair_required:
		operation.begin_verify()
		_sync()
		await _verify()
		return
	operation.begin_install(STATE_PATH, _installer_path(), PackedStringArray([]), _launch_setup_process)
	poll_timer = 0.0
	_sync()

func _test_only() -> void:
	if not operation.claim():
		_sync()
		return
	operation.begin_verify()
	_sync()
	await _verify()

func _cancel_install() -> void:
	operation.cancel()
	_sync()

func _read_state() -> void:
	var next := operation.poll(_setup_process_running)
	_sync()
	if next == "verify": await _verify()

func _verify() -> void:
	var manager := _manager()
	var result := {"ok":false, "error":"Модуль обработки файлов не подключён."}
	if manager != null: result = await manager.intelligence.verify_file_module()
	var ok: bool = result.get("ok") == true
	_repair_required = not ok and not bool(result.get("busy", false)) and not bool(result.get("restart_required", false)) and not operation.cancel_requested
	var detail := "Контрольный DOCX прочитан. OCR: " + ("компоненты найдены, распознавание не проверялось." if result.get("local_ocr", false) else "компоненты не подтверждены.")
	operation.finish(ok, "Контрольная проверка отменена; установленные компоненты сохранены." if operation.cancel_requested else (detail if ok else str(result.get("error", "Обработка файлов не подтверждена."))))
	_sync()
	# Do not replay pending attachments from a mutable chat/list after await.
	# The user retries the explicitly selected attachment separately.

func _sync() -> void:
	setup_pid = operation.pid
	if stage_label == null: return
	var busy := operation.busy()
	stage_label.text = {"idle":"Обработка файлов", "install":"Подготовка компонентов", "verify":"Проверка контрольного документа", "stopping":"Ожидание остановки", "ready":"Обработка проверена", "error":"Ошибка подготовки", "cancelled":"Подготовка отменена"}.get(operation.phase, "Обработка файлов")
	progress.value = operation.progress
	progress.visible = busy or operation.progress > 0
	detail_label.text = "Проверка установленных компонентов. Восстановление может потребовать загрузки; объём зависит от состояния." if operation.phase == "idle" and operation.message.is_empty() else operation.message
	detail_label.tooltip_text = operation.diagnostic_detail
	_set_inline_action_caption(install_button, "Восстановить" if _repair_required else "Подготовить модуль")
	install_button.disabled = busy
	test_button.disabled = busy
	cancel_button.visible = busy
	cancel_button.disabled = operation.cancel_requested

func _installer_path() -> String:
	for root in _candidate_roots():
		var path := root.path_join("install_files.ps1")
		if FileAccess.file_exists(path): return path
	return ""

func _candidate_roots() -> Array[String]:
	return [OS.get_executable_path().get_base_dir().path_join("file_intelligence"), ProjectSettings.globalize_path("res://file_intelligence")]
