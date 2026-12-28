extends SceneTree

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	for i in range(8):
		await process_frame
	var voice := root.get_node("AuroraVoice") as AuroraVoiceManager
	voice.settings["enabled"] = true
	voice.settings["auto_speak"] = false
	# Use the real queue; pause before submit to observe any enqueue without
	# risking synthesis or audio hardware on the regression's failing path.
	voice.speech_queue.pause()
	var initial_index := voice.speech_queue._next_id
	var input := main.get("input") as TextEdit
	input.text = "Привет"
	await main.call("_submit_current")
	var store := main.get("chats") as ChatStore
	var messages: Array = store.get_active_chat().get("messages", [])
	var answer_ok: bool = messages.size() == 2 and messages[-1].get("role") == "assistant" and str(messages[-1].get("content", "")) == "Привет, чем могу помочь?"
	var quiet: bool = voice.speech_queue._next_id == initial_index and voice.speech_queue.items.is_empty() and not voice.bridge._sidecar_requested
	if not answer_ok or not quiet:
		push_error("Typed reply did not stay text-only: answer=%s voice_enqueued=%s sidecar_requested=%s" % [answer_ok, voice.speech_queue._next_id != initial_index, voice.bridge._sidecar_requested])
		quit(1)
		return
	print("TRENVOQ_TYPED_REPLY_SILENT_OK auto_off=true answer_stored=true tts_queued=false sidecar_requested=false")
	quit(0)
