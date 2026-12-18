extends SceneTree

class ChatSink extends Node:
	var messages: Array[String] = []
	func submit_voice_text(value: String) -> void:
		messages.append(value)

class ConsentFixture extends "res://scripts/voice_overlay.gd":
	var speaking := false
	var mode := "continuous"
	var active := "chat-a"
	func _voice_settings() -> Dictionary:
		return {"enabled": true, "mic_mode": mode}
	func _active_voice_chat_id() -> String:
		return active
	func _voice_playback_active() -> bool:
		return speaking
	func authorize_one() -> void:
		_explicit_listen_chat_id = active
		explicit_listen_until_ms = Time.get_ticks_msec() + 30000

func _initialize() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
	return ok

func _run() -> void:
	var sink := ChatSink.new()
	root.add_child(sink)
	var overlay := ConsentFixture.new()
	sink.add_child(overlay)
	overlay._submit_transcript("unprompted background speech")
	var ok := _require(sink.messages.is_empty(), "background transcript reached chat")
	overlay.authorize_one()
	overlay.speaking = true
	overlay._submit_transcript("synthetic playback")
	overlay.speaking = false
	ok = _require(sink.messages.is_empty(), "playback transcript reached chat") and ok
	overlay._submit_transcript("explicit request")
	overlay._submit_transcript("second background segment")
	ok = _require(sink.messages == ["explicit request"], "explicit request must be single-use") and ok
	overlay.authorize_one()
	overlay.active = "chat-b"
	overlay._submit_transcript("transcript for old conversation")
	overlay.mode = "off"
	overlay._submit_transcript("disabled microphone", true)
	ok = _require(sink.messages == ["explicit request"], "old-chat or off microphone transcript reached chat") and ok
	overlay.mode = "push_to_talk"
	overlay._submit_transcript("push to talk", true)
	ok = _require(sink.messages == ["explicit request", "push to talk"], "push-to-talk request was lost") and ok
	sink.queue_free()
	await process_frame

	var main = load("res://main.tscn").instantiate()
	root.get_node("AuroraVoice").settings["auto_speak"] = false
	root.add_child(main)
	await create_timer(0.35).timeout
	main.chats.create_chat()
	main.input.text = "текущий черновик"
	main.request_busy = true
	main.submit_voice_text("устаревшая расшифровка")
	main.request_busy = false
	await process_frame
	ok = _require(main.input.text == "текущий черновик" and main.chats.get_active_chat().get("messages").is_empty(), "Busy transcript was replayed or replaced draft") and ok
	main.submit_voice_text("посторонний голос")
	ok = _require(main.input.text == "текущий черновик" and main.chats.get_active_chat().get("messages").is_empty(), "Existing draft was overwritten") and ok
	main.input.clear()
	main.submit_voice_text("Привет")
	await process_frame
	var messages: Array = main.chats.get_active_chat().get("messages")
	ok = _require(messages.size() == 2 and messages[0].get("metadata", {}).get("input_origin") == "voice_mic", "Genuine voice request lost source metadata") and ok
	main.queue_free()
	await process_frame
	if ok:
		print("VOICE_OVERLAY_CONSENT_PASS off=true playback=true stale_chat=true preserve_draft=true no_replay=true provenance=true")
	quit(0 if ok else 1)
