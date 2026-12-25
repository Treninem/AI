extends Node

signal microphone_test_status(message: String)

const ICON_MIC: Texture2D = preload("res://assets/ui/icon_mic.svg")

var mic_player: AudioStreamPlayer
var record_effect: AudioEffectRecord
var recording := false
var _dictation_starting := false
var _dictation_transcribing := false
var _dictation_epoch := 0
var _dictation_test_only := false
var explicit_listen_until_ms := 0
var _explicit_listen_chat_id := ""
var _ptt_chat_id := ""
var mic_button: Button
var status_label: Label

func _voice() -> Node:
	return get_node_or_null("/root/AuroraVoice")

func _voice_settings() -> Dictionary:
	var voice := _voice()
	if voice == null:
		return {}
	var raw = voice.get("settings")
	return raw if raw is Dictionary else {}

func _ready() -> void:
	await get_tree().process_frame
	_build_overlay()
	_bind_voice_runtime()
	_refresh_buttons()

func _bind_voice_runtime() -> void:
	var voice := _voice()
	if voice == null:
		if mic_button != null:
			mic_button.disabled = true
			mic_button.tooltip_text = "Голосовой модуль сейчас не подключён"
		if status_label != null:
			status_label.text = ""
		return
	if voice.has_method("bind_avatar"):
		voice.call("bind_avatar", null)
	if voice.has_signal("transcript_ready"):
		voice.connect("transcript_ready", Callable(self, "_submit_transcript"))
	if voice.has_signal("backend_status"):
		voice.connect("backend_status", Callable(self, "_on_backend_status"))
	if voice.has_signal("listening_started"):
		voice.connect("listening_started", func(): if status_label != null: status_label.text = "Слушаю")
	if voice.has_signal("listening_finished"):
		voice.connect("listening_finished", func(): if status_label != null: status_label.text = "")
	if voice.has_signal("speech_started"):
		voice.connect("speech_started", func(): if status_label != null: status_label.text = "Говорю")
	if voice.has_signal("speech_finished"):
		voice.connect("speech_finished", func(): if status_label != null: status_label.text = "")
	if voice.has_signal("voice_error"):
		voice.connect("voice_error", func(message): _voice_notice(str(message)))

func _style(fill: Color, border: Color, radius := 12) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 9
	style.content_margin_right = 9
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	return style

func _apply_button(button: Button, accent: bool) -> void:
	var border := Color(0.30, 0.34, 0.46, 0.62)
	if accent:
		border = Color(0.27, 0.83, 1.0, 0.82)
	button.add_theme_stylebox_override("normal", _style(Color(0.055, 0.066, 0.10, 0.98), border))
	button.add_theme_stylebox_override("hover", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.38, 0.83, 1.0, 0.90)))
	button.add_theme_stylebox_override("pressed", _style(Color(0.14, 0.11, 0.22, 1.0), Color(0.66, 0.54, 1.0, 0.92)))
	button.add_theme_stylebox_override("focus", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.38, 0.83, 1.0, 0.90)))
	button.add_theme_color_override("font_color", Color("eef5ff"))
	button.expand_icon = false
	button.clip_text = true

func _build_overlay() -> void:
	var main := get_parent()
	if main == null:
		return
	var voice_dock := main.find_child("VoiceDock", true, false) as HBoxContainer
	if voice_dock == null:
		voice_dock = HBoxContainer.new()
		voice_dock.name = "VoiceDock"
		main.add_child(voice_dock)
	for child in voice_dock.get_children():
		child.queue_free()

	mic_button = Button.new()
	mic_button.name = "VoiceMicButton"
	mic_button.icon = ICON_MIC
	mic_button.tooltip_text = "Нажмите, чтобы разрешить одну голосовую отправку"
	mic_button.custom_minimum_size = Vector2(46, 46)
	mic_button.pressed.connect(_microphone_button_pressed)
	_apply_button(mic_button, true)
	voice_dock.add_child(mic_button)

	status_label = Label.new()
	status_label.name = "VoiceStatus"
	status_label.custom_minimum_size.x = 0
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.clip_text = true
	status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_label.add_theme_font_size_override("font_size", 10)
	status_label.add_theme_color_override("font_color", Color("8993aa"))
	voice_dock.add_child(status_label)

func _setup_microphone() -> void:
	var bus_name := "AuroraFoxRecord"
	var bus_idx := AudioServer.get_bus_index(bus_name)
	if bus_idx < 0:
		AudioServer.add_bus()
		bus_idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus_idx, bus_name)
	AudioServer.set_bus_mute(bus_idx, true)
	for i in range(AudioServer.get_bus_effect_count(bus_idx)):
		var effect := AudioServer.get_bus_effect(bus_idx, i)
		if effect is AudioEffectRecord:
			record_effect = effect
	if record_effect == null:
		record_effect = AudioEffectRecord.new()
		AudioServer.add_bus_effect(bus_idx, record_effect)
	mic_player = AudioStreamPlayer.new()
	mic_player.stream = AudioStreamMicrophone.new()
	mic_player.bus = bus_name
	add_child(mic_player)

func _voice_notice(message: String) -> void:
	if _dictation_test_only: microphone_test_status.emit(message)
	if status_label != null: status_label.text = message
	var main := get_parent()
	if main != null and main.has_method("_set_status"):
		main.call("_set_status", message)

func is_dictation_busy() -> bool:
	return recording or _dictation_starting or _dictation_transcribing

func _microphone_button_pressed() -> void:
	if not is_dictation_busy(): _dictation_test_only = false
	await _mic_pressed()

func toggle_microphone_test() -> void:
	if is_dictation_busy() and not _dictation_test_only:
		microphone_test_status.emit("Сначала завершите текущую диктовку.")
		return
	if not is_dictation_busy(): _dictation_test_only = true
	await _mic_pressed()

func _mic_pressed() -> void:
	if recording:
		await _stop_ptt()
		return
	if _dictation_starting or _dictation_transcribing:
		_cancel_dictation()
		return
	if TrenvoqModuleSetupOperation.any_busy():
		_voice_notice("Дождитесь завершения подготовки модуля.")
		return
	var voice := _voice()
	if voice == null or OS.get_name() not in ["Windows", "Android"]:
		_voice_notice("Голосовой модуль недоступен.")
		return
	var bridge = voice.get("bridge")
	if bridge == null or not bridge.capture_available_for_new_session():
		_voice_notice("Предыдущий сеанс микрофона ещё не завершён.")
		return
	_dictation_epoch += 1
	var epoch := _dictation_epoch
	_ptt_chat_id = _active_voice_chat_id()
	_dictation_starting = true
	_voice_notice("Подготавливаю диктовку…")
	_refresh_buttons()
	var ready := true
	if OS.get_name() == "Windows":
		ready = await bridge.prepare_file_transcription()
	_dictation_starting = false
	if epoch != _dictation_epoch or _ptt_chat_id != _active_voice_chat_id():
		_refresh_buttons()
		return
	if not ready:
		_voice_notice("Не удалось запустить распознавание речи. Проверьте голосовой модуль.")
		_refresh_buttons()
		return
	_start_ptt()

func _start_ptt() -> void:
	var voice := _voice()
	if voice == null: return
	if mic_player == null: _setup_microphone()
	if record_effect == null or mic_player == null:
		_voice_notice("Не удалось подготовить запись микрофона.")
		return
	if voice.has_method("stop"): voice.call("stop")
	record_effect.set_recording_active(true)
	mic_player.play()
	recording = true
	_voice_notice("Идёт запись. Нажмите ещё раз для распознавания.")
	_refresh_buttons()
	var epoch := _dictation_epoch
	await get_tree().create_timer(120.0).timeout
	if recording and epoch == _dictation_epoch:
		await _stop_ptt()

func _cancel_dictation() -> void:
	_dictation_epoch += 1
	_ptt_chat_id = ""
	if recording:
		if record_effect != null: record_effect.set_recording_active(false)
		if mic_player != null: mic_player.stop()
		recording = false
	# A pending HTTP/native STT can still finish; do not admit a second
	# recording until it returns, and discard that old result.
	_voice_notice("Диктовка отменена.")
	_dictation_test_only = false
	_refresh_buttons()

func _stop_ptt() -> void:
	if not recording: return
	var voice := _voice()
	record_effect.set_recording_active(false)
	mic_player.stop()
	recording = false
	var epoch := _dictation_epoch
	var capture_chat := _ptt_chat_id
	var rec := record_effect.get_recording()
	if rec == null or rec.data.is_empty():
		_voice_notice("Запись не получена.")
		_refresh_buttons()
		return
	if voice == null:
		_voice_notice("Голосовой модуль недоступен.")
		_refresh_buttons()
		return
	var folder := ProjectSettings.globalize_path("user://voice_input")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		_voice_notice("Не удалось подготовить временную запись.")
		_refresh_buttons()
		return
	var stem := folder.path_join(Crypto.new().generate_random_bytes(16).hex_encode())
	var path := stem + ".wav"
	if FileAccess.file_exists(path) or rec.save_to_wav(stem) != OK:
		_voice_notice("Не удалось сохранить временную запись.")
		_refresh_buttons()
		return
	var bridge = voice.get("bridge")
	if bridge == null or not bridge.has_method("transcribe_file"):
		DirAccess.remove_absolute(path)
		_voice_notice("Распознавание речи недоступно.")
		_refresh_buttons()
		return
	_dictation_transcribing = true
	_voice_notice("Распознаю запись…")
	_refresh_buttons()
	var result = await bridge.call("transcribe_file", path)
	# Only our nonce file, never a user's source attachment.
	DirAccess.remove_absolute(path)
	_dictation_transcribing = false
	_finish_dictation_result(epoch, capture_chat, result)
	_refresh_buttons()

func _finish_dictation_result(epoch: int, capture_chat: String, result: Variant) -> void:
	if epoch != _dictation_epoch or capture_chat != _active_voice_chat_id():
		return
	if result is Dictionary and result.get("ok", false):
		if _dictation_test_only:
			_voice_notice("Микрофон и распознавание проверены." if not str(result.get("text", "")).strip_edges().is_empty() else "Речь не распознана. Микрофон не подтверждён.")
			_dictation_test_only = false
		else:
			_insert_dictation(str(result.get("text", "")))
	else:
		_voice_notice(str(result.get("error", "Не удалось распознать запись.")) if result is Dictionary else "Не удалось распознать запись.")

func _insert_dictation(text: String) -> void:
	var clean := text.strip_edges()
	var main := get_parent()
	if clean.is_empty():
		_voice_notice("Речь не распознана.")
		return
	var entry := main.find_child("MessageInput", true, false) as TextEdit if main != null else null
	if entry == null or not entry.editable or bool(main.get("request_busy")) or bool(main.get("file_processing_busy")):
		_voice_notice("Диктовка не вставлена: поле сейчас недоступно.")
		return
	# Preserve current draft and attachments; never submit.
	var prefix := "" if entry.text.is_empty() else " "
	var last_line := entry.get_line_count() - 1
	entry.deselect()
	entry.set_caret_line(last_line)
	entry.set_caret_column(entry.get_line(last_line).length())
	entry.insert_text_at_caret(prefix + clean)
	entry.grab_focus()
	_voice_notice("Текст вставлен. Проверьте его перед отправкой.")

func _submit_transcript(_text: String, _explicit_ptt := false) -> void:
	# Sidecar transcripts are accepted only in the explicit live-session
	# subclass. Dictation comes from the unique recording result above.
	return

func _active_voice_chat_id() -> String:
	var main := get_parent()
	var store := main.get("chats") as ChatStore if main != null else null
	return store.active_chat_id if store != null else ""

func _voice_playback_active() -> bool:
	var voice := _voice() as AuroraVoiceManager
	return voice != null and voice.speech_queue != null and voice.speech_queue.is_speaking()

func _on_backend_status(ready: bool, _info: Dictionary) -> void:
	if not ready and is_dictation_busy():
		_cancel_dictation()
	if status_label != null and not is_dictation_busy():
		status_label.text = "" if ready else "Голос ожидает запуска"
	_refresh_buttons()

func _refresh_buttons() -> void:
	if mic_button == null: return
	var voice := _voice()
	mic_button.disabled = voice == null or OS.get_name() not in ["Windows", "Android"]
	mic_button.tooltip_text = "Завершить запись" if recording else ("Отменить диктовку" if _dictation_starting or _dictation_transcribing else "Начать диктовку")
	mic_button.accessibility_name = mic_button.tooltip_text
	_apply_button(mic_button, is_dictation_busy())
