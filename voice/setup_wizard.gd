class_name AuroraVoiceSetupWizard
extends Node

const STATE_PATH := "user://aurora_voice_setup_state"
const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
var operation := TrenvoqModuleSetupOperation.new()
var popup: Window
var content: VBoxContainer
var inline_host: VBoxContainer
var progress: ProgressBar
var stage_label: Label
var detail_label: Label
var install_button: Button
var advanced_button: Button
var cancel_button: Button
var later_button: Button
var test_button: Button
var listen_button: Button
var mic_test_button: Button
var setup_pid := 0 # compatibility read-back; operation owns actual PID
var poll_timer := 0.0
var shown := false
var xtts_file_dialog: FileDialog
var _xtts_consent: VBoxContainer
var _xtts_epoch := 0
var _xtts_picker_pending := false
var _action_row: HFlowContainer
var pending_xtts_wav := ""
var _repair_required := false
var _expected_backend := ""

func _supports_setup_platform() -> bool:
	return OS.get_name() == "Windows"

func _ready() -> void:
	if not _supports_setup_platform(): return
	_build_ui()
	set_process(true)

func _process(delta: float) -> void:
	if operation.pid <= 0: return
	poll_timer -= delta
	if poll_timer <= 0.0:
		poll_timer = 0.35
		_read_real_state()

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
	shown = true
	if is_instance_valid(inline_host) and inline_host.is_visible_in_tree():
		install_button.grab_focus()
		return
	if content.get_parent() != popup: content.reparent(popup, false)
	later_button.show()
	PersistentDialog.open(popup, get_window(), Vector2i(610, 300), Vector2i(440, 240))
	_sync()

func _restore_inline_after_popup() -> void:
	if not is_instance_valid(popup) or popup.visible or not is_instance_valid(content) or not is_instance_valid(inline_host): return
	if content.get_parent() == popup:
		content.reparent(inline_host, false)
		later_button.hide()

func _build_ui() -> void:
	if popup != null: return
	var layer := CanvasLayer.new()
	layer.layer = 90
	add_child(layer)
	var theme := preload("res://ui/themes/AuroraFoxTheme.tres")
	popup = PersistentDialog.create(layer, "Голосовой модуль", Vector2i(610, 300), theme.get_stylebox(&"panel", &"PopupPanel") as StyleBoxFlat)
	popup.visibility_changed.connect(func():
		if not popup.visible: _restore_inline_after_popup.call_deferred()
	)
	content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 8)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	content.visibility_changed.connect(func():
		if not content.is_visible_in_tree(): _cancel_xtts_selection(true)
	)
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
	row.name = "VoiceSetupActions"
	_action_row = row
	row.add_theme_constant_override("h_separation", 8)
	content.add_child(row)
	later_button = _action(row, "VoiceSetupLater", "Закрыть", func(): popup.hide())
	install_button = _action(row, "VoiceSetupInstall", "Подготовить базовый голос", func(): _start_install("", false))
	advanced_button = _action(row, "VoiceSetupAdvanced", "XTTS-v2 по WAV", _open_xtts_file)
	test_button = _action(row, "VoiceSetupTest", "Проверить синтез", _test_only)
	listen_button = _action(row, "VoiceSetupListen", "Прослушать фразу", _listen_test)
	mic_test_button = _action(row, "VoiceSetupMicTest", "Проверить микрофон", _mic_test)
	cancel_button = _action(row, "VoiceSetupCancel", "Отмена", _cancel_install)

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

# Every file request and consent card owns a ticket. An abandoned picker or
# confirmation cannot authorize a later selection, even after reopening Settings.
func _open_xtts_file() -> void:
	if not content.is_visible_in_tree() or operation.busy() or advanced_button.disabled: return
	_cancel_xtts_selection()
	var ticket := _xtts_epoch
	_xtts_picker_pending = true
	var picker := FileDialog.new()
	xtts_file_dialog = picker
	picker.title = "Выбрать WAV-образец для XTTS-v2"
	picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.use_native_dialog = true
	picker.transient = true
	picker.exclusive = true
	picker.filters = PackedStringArray(["*.wav ; WAV"])
	picker.file_selected.connect(_on_xtts_wav_selected.bind(ticket))
	picker.canceled.connect(func():
		if ticket == _xtts_epoch: _cancel_xtts_selection()
	)
	content.get_window().add_child(picker)
	_show_xtts_picker(picker)

func _show_xtts_picker(picker: FileDialog) -> void:
	picker.popup_centered_ratio(0.8)

func _dispose_xtts_picker(defer_ui := false) -> void:
	if not is_instance_valid(xtts_file_dialog): return
	var picker := xtts_file_dialog
	xtts_file_dialog = null
	if defer_ui: picker.call_deferred("hide")
	else: picker.hide()
	picker.queue_free()

func _on_xtts_wav_selected(path: String, ticket: int) -> void:
	if ticket != _xtts_epoch or not _xtts_picker_pending: return
	_xtts_picker_pending = false
	_dispose_xtts_picker()
	if not content.is_visible_in_tree() or operation.busy() or path.get_extension().to_lower() != "wav" or not FileAccess.file_exists(path):
		_cancel_xtts_selection()
		return
	pending_xtts_wav = path
	_action_row.hide()
	var card := VBoxContainer.new()
	card.name = "VoiceSetupXttsConsent"
	card.add_theme_constant_override("separation", 8)
	_xtts_consent = card
	content.add_child(card)
	var heading := Label.new()
	heading.text = "XTTS-v2: лицензия и права на голос"
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(heading)
	var description := Label.new()
	description.text = "Выбранный WAV: %s\nПринимаю Coqui Public Model License (CPML/TOS) и подтверждаю право использовать выбранную запись." % path.get_file()
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(description)
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	card.add_child(row)
	var cancel := _action(row, "VoiceSetupXttsCancel", "Отмена", func():
		if ticket == _xtts_epoch: _cancel_xtts_selection()
	)
	_action(row, "VoiceSetupXttsAccept", "Принимаю и установить", _confirm_xtts_install.bind(ticket))
	cancel.grab_focus()

func _cancel_xtts_selection(defer_ui := false) -> void:
	_xtts_epoch += 1
	_xtts_picker_pending = false
	pending_xtts_wav = ""
	_dispose_xtts_picker(defer_ui)
	if is_instance_valid(_xtts_consent):
		var card := _xtts_consent
		_xtts_consent = null
		# Visibility notifications can be emitted during engine traversal.
		# Revoke the ticket now; do not mutate a traversed tree synchronously.
		if defer_ui: card.set_deferred("visible", false)
		else:
			card.hide()
			card.get_parent().remove_child(card)
		card.queue_free()
	if is_instance_valid(_action_row):
		if defer_ui: _restore_xtts_actions.call_deferred()
		else: _action_row.show()

func _restore_xtts_actions() -> void:
	if is_instance_valid(_action_row) and not is_instance_valid(_xtts_consent): _action_row.show()

func _confirm_xtts_install(ticket: int) -> void:
	if ticket != _xtts_epoch or not is_instance_valid(_xtts_consent) or not _xtts_consent.is_visible_in_tree(): return
	var chosen := pending_xtts_wav
	_cancel_xtts_selection()
	if not operation.busy() and not chosen.is_empty() and FileAccess.file_exists(chosen): _start_install(chosen, true)

func _setup_process_running(pid: int) -> bool:
	return OS.is_process_running(pid)

func _launch_setup_process(args: PackedStringArray) -> int:
	return OS.create_process("powershell.exe", args, false)

func _voice_manager() -> AuroraVoiceManager:
	return get_node_or_null("/root/AuroraVoice") as AuroraVoiceManager

func _voice_in_use() -> bool:
	var manager := _voice_manager()
	if manager == null or manager.speech_queue.is_busy_for_setup() or not manager.bridge.capture_available_for_new_session():
		return true
	var main := get_parent()
	var overlay := main.get_node_or_null("VoiceOverlay") if main != null else null
	return overlay != null and overlay.has_method("is_voice_session_busy_for_setup") and bool(overlay.call("is_voice_session_busy_for_setup"))

func _start_install(xtts_wav: String = "", enable_xtts := false) -> void:
	if _voice_in_use():
		operation.message = "Сначала завершите озвучивание или голосовой сеанс."
		_sync()
		return
	if not operation.claim():
		_sync()
		return
	_expected_backend = "xtts" if enable_xtts else ""
	if not enable_xtts and not _repair_required and _runtime_ready_on_disk():
		operation.begin_verify()
		_sync()
		await _verify(false)
		return
	var extra := PackedStringArray([])
	if enable_xtts:
		extra.append_array(PackedStringArray(["-EnableXtts", "-AcceptXttsCpml", "-XttsSpeakerWav", xtts_wav]))
	operation.begin_install(STATE_PATH, _installer_path(), extra, _launch_setup_process)
	poll_timer = 0.0
	_sync()

func _test_only() -> void:
	if _voice_in_use():
		operation.message = "Сначала завершите озвучивание или голосовой сеанс."
		_sync()
		return
	if not operation.claim():
		_sync()
		return
	_expected_backend = ""
	operation.begin_verify()
	_sync()
	await _verify(false)

func _listen_test() -> void:
	if operation.busy() or _voice_in_use(): return
	var manager := _voice_manager()
	if manager != null and manager.say_explicit("Проверка голоса."):
		detail_label.text = "Отправлена пробная фраза. Проверьте, слышен ли звук."
	else:
		detail_label.text = "Не удалось запустить озвучивание."

func _mic_test() -> void:
	if operation.busy(): return
	var main := get_parent()
	var overlay := main.get_node_or_null("VoiceOverlay") if main != null else null
	if overlay == null or not overlay.has_method("toggle_microphone_test"):
		detail_label.text = "Проверка микрофона недоступна."
		return
	if not overlay.microphone_test_status.is_connected(_on_mic_test_status):
		overlay.microphone_test_status.connect(_on_mic_test_status)
	overlay.call("toggle_microphone_test")

func _on_mic_test_status(message: String) -> void:
	detail_label.text = message
	_set_inline_action_caption(mic_test_button, "Завершить проверку" if message.begins_with("Идёт запись") or message.begins_with("Подготавливаю") else "Проверить микрофон")

func _cancel_install() -> void:
	operation.cancel()
	_sync()

func _read_real_state() -> void:
	var next := operation.poll(_setup_process_running)
	_sync()
	if next == "verify": await _verify(true)

func _verify(after_install: bool) -> void:
	var manager := _voice_manager()
	var result := {"ok":false, "error":"Голосовой модуль недоступен."}
	if manager != null: result = await manager.bridge.verify_voice_module()
	var ok: bool = result.get("ok") == true
	if not _expected_backend.is_empty() and result.get("engine") != _expected_backend:
		ok = false
	if after_install and (result.get("runtime_kind") != "managed" or (not _expected_backend.is_empty() and result.get("engine") != _expected_backend)):
		ok = false
		result["restart_required"] = true
		result["error"] = "Компоненты подготовлены. Перезапустите приложение и повторите проверку выбранного профиля."
	_repair_required = not ok and not bool(result.get("restart_required", false)) and not operation.cancel_requested
	operation.finish(ok, "Контрольная проверка отменена; установленные компоненты сохранены." if operation.cancel_requested else ("Синтез проверен. Микрофон не проверялся." if ok else str(result.get("error", "Проверка выбранного голосового профиля не подтверждена. Перезапустите модуль и повторите."))))
	_sync()

func _sync() -> void:
	setup_pid = operation.pid
	if stage_label == null: return
	var busy := operation.busy()
	stage_label.text = {"idle":"Голосовой модуль", "install":"Подготовка компонентов", "verify":"Проверка синтеза", "stopping":"Ожидание остановки", "ready":"Синтез работает", "error":"Ошибка подготовки", "cancelled":"Подготовка отменена"}.get(operation.phase, "Голосовой модуль")
	progress.value = operation.progress
	progress.visible = busy or operation.progress > 0
	detail_label.text = "Проверка установленных компонентов. Восстановление может потребовать загрузки; объём зависит от состояния." if operation.phase == "idle" and operation.message.is_empty() else operation.message
	detail_label.tooltip_text = operation.diagnostic_detail
	_set_inline_action_caption(install_button, "Восстановить" if _repair_required else "Подготовить базовый голос")
	install_button.disabled = busy
	advanced_button.disabled = busy
	test_button.disabled = busy
	listen_button.disabled = busy
	mic_test_button.disabled = busy
	cancel_button.visible = busy
	cancel_button.disabled = operation.cancel_requested

func _runtime_ready_on_disk() -> bool:
	for root in _voice_roots():
		if FileAccess.file_exists(root.path_join("AuroraVoiceBackend/AuroraVoiceBackend.exe")): return true
		if FileAccess.file_exists(root.path_join(".venv/Scripts/python.exe")) and FileAccess.file_exists(root.path_join("python/aurora_voice_server.py")): return true
	return false

func _installer_path() -> String:
	for root in _voice_roots():
		var path := root.path_join("install_voice.ps1")
		if FileAccess.file_exists(path): return path
	return ""

func _voice_roots() -> Array[String]:
	return [OS.get_executable_path().get_base_dir().path_join("voice"), ProjectSettings.globalize_path("res://voice")]
