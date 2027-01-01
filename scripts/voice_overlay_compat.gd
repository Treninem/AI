extends "res://scripts/voice_overlay.gd"

func _build_overlay() -> void:
	super._build_overlay()
	var main := get_parent()
	if main == null or not main.has_method("_uses_violet_desktop") or not bool(main.call("_uses_violet_desktop")):
		return
	if status_label != null and mic_button != null and status_label.get_parent() == mic_button.get_parent():
		# Status is supplementary: it must not push the microphone away from Send/Voice.
		status_label.get_parent().move_child(status_label, mic_button.get_index())

func _apply_button(button: Button, accent: bool) -> void:
	var main := get_parent()
	if main != null and main.has_method("_uses_violet_desktop") and bool(main.call("_uses_violet_desktop")):
		preload("res://scripts/trenvoq_desktop_layout.gd").apply_frameless_icon(
			button, preload("res://assets/ui/trenvoq_kit/icon_microphone.svg"), Vector2(37, 30), accent)
		return
	var border := Color(0.30, 0.34, 0.46, 0.6)
	if accent:
		border = Color(0.27, 0.83, 1.0, 0.68)
	button.add_theme_stylebox_override("normal", _style(Color(0.055, 0.066, 0.10, 0.96), border))
	button.add_theme_stylebox_override("hover", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.38, 0.83, 1.0, 0.78)))
	button.add_theme_stylebox_override("pressed", _style(Color(0.14, 0.11, 0.22, 1.0), Color(0.66, 0.54, 1.0, 0.85)))
	button.add_theme_stylebox_override("focus", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.66, 0.54, 1.0, 0.85)))
	button.add_theme_color_override("font_color", Color("eef5ff"))
	button.expand_icon = false
	button.clip_text = true

# Opt-in desktop session: reuses the established local STT/TTS path. It never
# enables always-on microphone settings or queues speech into another chat.
var _live_voice := false
var _live_ready := false
var _live_stop_pending := false
var _live_stop_retry := false
var _live_epoch := 0
var _live_idle_deadline := 0
var _live_chat_id := ""

func is_voice_session_busy_for_setup() -> bool:
	return is_dictation_busy() or _live_voice or _live_stop_pending or _live_stop_retry

func toggle_live_voice() -> void:
	if _live_stop_pending:
		return
	if _live_stop_retry:
		await _confirm_live_stop()
		return
	if _live_voice:
		await stop_live_voice()
		return
	var main := get_parent()
	var voice := _voice()
	var entry := main.find_child("MessageInput", true, false) as TextEdit
	var files: Array = main.get("pending_attachments")
	var store_probe := main.get("chats") as ChatStore
	if store_probe != null and main.has_method("_inline_work_selected") and bool(main.call("_inline_work_selected", store_probe.get_active_chat())):
		_voice_notice("Голосовой чат доступен в обычном чате.")
		return
	if entry == null or not entry.text.is_empty() or not files.is_empty() or is_dictation_busy() or bool(main.get("request_busy")) or bool(main.get("file_processing_busy")):
		_voice_notice("Завершите текущее действие перед голосовым чатом.")
		return
	if voice == null:
		_voice_notice("Голосовой модуль недоступен.")
		return
	_live_epoch += 1
	var epoch := _live_epoch
	var store := main.get("chats") as ChatStore
	_live_chat_id = store.active_chat_id
	_live_voice = true
	_live_ready = false
	_update_live_voice_button()
	_voice_notice("Запускаю голосовой чат…")
	var ok = await voice.call("start_listening")
	if epoch != _live_epoch or not _live_voice:
		return
	if ok != true:
		_live_voice = false
		_live_chat_id = ""
		var bridge := voice.get("bridge") as AuroraVoiceBridge
		_live_stop_retry = bridge != null and bridge.capture_stop_needs_confirmation()
		_update_live_voice_button()
		if _live_stop_retry:
			_voice_notice("Не удалось начать голосовой чат. Остановку микрофона ещё не удалось подтвердить. Повторите остановку.")
		else:
			_voice_notice("Не удалось начать голосовой чат. Проверьте голосовой модуль и микрофон.")
		return
	_live_ready = true
	_voice_notice("Голосовой чат включён. Нажмите ещё раз, чтобы закончить.")
	# Explicit idle and absolute ceilings. Thinking/playback is not user
	# silence, but neither can leave an unbounded active microphone.
	_live_idle_deadline = Time.get_ticks_msec() + 60000
	var absolute_deadline := Time.get_ticks_msec() + 600000
	while epoch == _live_epoch and _live_voice:
		await get_tree().create_timer(1.0).timeout
		if epoch != _live_epoch or not _live_voice: return
		var now := Time.get_ticks_msec()
		if bool(main.get("request_busy")) or _voice_playback_active():
			_live_idle_deadline = now + 60000
		if now >= absolute_deadline or now >= _live_idle_deadline:
			await stop_live_voice()
			return


func live_response_token() -> String:
	if not _live_voice or not _live_ready or _live_chat_id.is_empty(): return ""
	return str(get_instance_id()) + ":" + str(_live_epoch) + ":" + _live_chat_id

func matches_live_response(token: String, chat_id: String) -> bool:
	return not token.is_empty() and _live_chat_id == chat_id and live_response_token() == token


func is_live_voice_active() -> bool:
	return _live_voice


func desktop_live_stop_state() -> String:
	if _live_stop_pending: return "pending"
	if _live_stop_retry: return "retry"
	if _live_voice: return "active"
	return ""


func stop_live_voice_on_chat_change(active_chat_id: String) -> void:
	if _ptt_chat_id != active_chat_id and is_dictation_busy():
		_cancel_dictation()
	if _live_voice and active_chat_id != _live_chat_id:
		stop_live_voice()


func stop_live_voice() -> bool:
	if not _live_voice: return true
	_live_epoch += 1
	_live_voice = false
	_live_ready = false
	_live_chat_id = ""
	return await _confirm_live_stop()


func _confirm_live_stop() -> bool:
	if _live_stop_pending:
		return false
	_live_stop_pending = true
	_update_live_voice_button()
	_voice_notice("Останавливаю микрофон…")
	var voice := _voice()
	var stopped := false
	if voice != null:
		voice.call("stop")
		stopped = await voice.call("stop_listening")
	_live_stop_pending = false
	_live_stop_retry = not stopped
	_update_live_voice_button()
	_voice_notice("Голосовой чат завершён." if stopped else "Остановку микрофона ещё не удалось подтвердить. Повторите остановку.")
	return stopped


func _update_live_voice_button() -> void:
	var main := get_parent()
	var button := main.find_child("DesktopLiveVoiceButton", true, false) as Button if main != null else null
	if button == null:
		return
	button.disabled = _live_stop_pending
	if _live_stop_pending:
		button.tooltip_text = "Останавливаю микрофон…"
	elif _live_stop_retry:
		button.tooltip_text = "Повторить остановку микрофона"
	else:
		button.tooltip_text = "Завершить голосовой чат" if _live_voice else "Начать голосовой чат"
	button.accessibility_name = button.tooltip_text
	button.modulate = Color("#c483ff") if _live_voice or _live_stop_retry else Color.WHITE
	# Update the owning desktop action immediately after every acknowledged
	# capture transition, without changing the existing capture protocol.
	if main.has_signal(&"composer_request_state"):
		main.emit_signal(&"composer_request_state")


func _bind_voice_runtime() -> void:
	super._bind_voice_runtime()
	var voice := _voice()
	if voice != null and voice.has_signal("settings_changed"):
		voice.connect("settings_changed", func(_settings): stop_live_voice())
	if voice != null and voice.has_signal("capture_error"):
		voice.connect("capture_error", func(_message): stop_live_voice())


func _on_backend_status(ready: bool, info: Dictionary) -> void:
	if not ready:
		stop_live_voice()
	super._on_backend_status(ready, info)


func _mic_pressed() -> void:
	if _live_stop_pending or _live_stop_retry:
		_voice_notice("Сначала подтвердите остановку голосового чата.")
		return
	if _live_voice and not await stop_live_voice():
		return
	await super._mic_pressed()


func _submit_transcript(text: String, explicit_ptt := false) -> void:
	if not _live_voice or not _live_ready:
		return
	var main := get_parent()
	var store := main.get("chats") as ChatStore
	if store.active_chat_id != _live_chat_id:
		stop_live_voice()
		return
	if text.strip_edges().is_empty() or _voice_playback_active() or bool(main.get("request_busy")) or bool(main.get("file_processing_busy")):
		return
	var entry := main.find_child("MessageInput", true, false) as TextEdit
	var files: Array = main.get("pending_attachments")
	if entry == null or not entry.text.is_empty() or not files.is_empty():
		stop_live_voice()
		return
	_live_idle_deadline = Time.get_ticks_msec() + 60000
	main.call("_submit_current", text, "voice_live")


func _exit_tree() -> void:
	if is_dictation_busy(): _cancel_dictation()
	if _live_voice:
		var voice := _voice() if is_inside_tree() else null
		if voice != null:
			voice.call("stop_listening")
