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
var _live_chat_id := ""

func toggle_live_voice() -> void:
	if _live_voice:
		stop_live_voice()
		return
	var main := get_parent()
	var voice := _voice()
	var entry := main.find_child("MessageInput", true, false) as TextEdit
	var files: Array = main.get("pending_attachments")
	if entry == null or not entry.text.is_empty() or not files.is_empty() or recording \
		or bool(main.get("request_busy")) or bool(main.get("file_processing_busy")):
		return
	if voice == null or not bool(voice.get("backend_is_ready")):
		main.call("_set_status", "Голосовой чат недоступен: локальный голосовой модуль не подключён.", false, true)
		return
	if not bool(_voice_settings().get("enabled", true)) or not bool(_voice_settings().get("auto_speak", true)):
		main.call("_set_status", "Для голосового чата включи голосовой модуль и озвучку в настройках.", false, true)
		return
	var store := main.get("chats") as ChatStore
	_live_chat_id = store.active_chat_id
	_live_voice = true
	explicit_listen_until_ms = 0
	voice.call("start_listening")
	_update_live_voice_button()
	main.call("_set_status", "Голосовой чат включён. Нажми волну ещё раз, чтобы закончить.", true)


func is_live_voice_active() -> bool:
	return _live_voice


func stop_live_voice_on_chat_change(active_chat_id: String) -> void:
	if _explicit_listen_chat_id != active_chat_id:
		explicit_listen_until_ms = 0
		_explicit_listen_chat_id = ""
	if _live_voice and active_chat_id != _live_chat_id:
		stop_live_voice()


func stop_live_voice() -> void:
	if not _live_voice:
		return
	_live_voice = false
	_live_chat_id = ""
	explicit_listen_until_ms = 0
	var voice := _voice()
	if voice != null:
		voice.call("stop_listening")
		voice.call("stop")
	_update_live_voice_button()
	var main := get_parent()
	if main != null:
		main.call("_set_status", "Голосовой чат завершён.")


func _update_live_voice_button() -> void:
	var main := get_parent()
	var button := main.find_child("DesktopLiveVoiceButton", true, false) as Button if main != null else null
	if button == null:
		return
	button.tooltip_text = "Завершить голосовой чат" if _live_voice else "Начать голосовой чат"
	button.accessibility_name = button.tooltip_text
	button.modulate = Color("#c483ff") if _live_voice else Color.WHITE


func _bind_voice_runtime() -> void:
	super._bind_voice_runtime()
	var voice := _voice()
	if voice != null and voice.has_signal("settings_changed"):
		voice.connect("settings_changed", func(_settings): stop_live_voice())


func _on_backend_status(ready: bool, info: Dictionary) -> void:
	if not ready:
		stop_live_voice()
	super._on_backend_status(ready, info)


func _mic_pressed() -> void:
	stop_live_voice()
	super._mic_pressed()


func _submit_transcript(text: String, explicit_ptt := false) -> void:
	if not _live_voice:
		super._submit_transcript(text, explicit_ptt)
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
	main.call("_submit_current", text, "voice_live")


func _exit_tree() -> void:
	if _live_voice:
		var voice := _voice() if is_inside_tree() else null
		if voice != null:
			voice.call("stop_listening")
