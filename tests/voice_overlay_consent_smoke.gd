extends SceneTree

class ChatSink extends Node:
	var messages: Array[String] = []
	func submit_voice_text(value: String) -> void:
		messages.append(value)

func _initialize() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok: push_error(message)
	return ok

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var sink := ChatSink.new()
	root.add_child(sink)
	var overlay := preload("res://scripts/voice_overlay.gd").new()
	sink.add_child(overlay)
	# Legacy unscoped sidecar transcripts are no longer an authorization.
	for pair in [["unprompted background speech",false],["synthetic playback",false],["old conversation",false],["legacy push to talk",true]]:
		overlay._submit_transcript(pair[0],pair[1])
	var ok := _require(sink.messages.is_empty(), "Unscoped background/old microphone transcript reached chat")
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
	ok = _require(main.input.text == "текущий черновик" and main.chats.get_active_chat().get("messages").is_empty(), "Busy transcript changed draft or was replayed") and ok
	main.submit_voice_text("новая диктовка")
	ok = _require(main.input.text == "текущий черновик новая диктовка" and main.chats.get_active_chat().get("messages").is_empty(), "Authorized dictation should append without auto-send") and ok
	main.input.clear()
	main.submit_voice_text("Привет")
	await process_frame
	ok = _require(main.input.text == "Привет" and main.chats.get_active_chat().get("messages").is_empty(), "Dictation must be editable before send") and ok
	await main.call("_submit_current")
	var messages: Array = main.chats.get_active_chat().get("messages")
	ok = _require(messages.size() == 2 and messages[0].get("content") == "Привет" and messages[-1].get("role") == "assistant", "User-confirmed draft did not send normally") and ok
	main.queue_free()
	await process_frame
	if ok: print("VOICE_OVERLAY_CONSENT_PASS background=false busy=false draft_append=true no_auto_send=true explicit_send=true")
	quit(0 if ok else 1)
