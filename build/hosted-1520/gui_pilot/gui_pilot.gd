extends SceneTree

var submit_count := 0
var last_submitted := ""

func _initialize() -> void:
	call_deferred("_run")

func _fail(message: String) -> void:
	push_error(message)
	quit(1)

func _on_submitted(text: String) -> void:
	submit_count += 1
	last_submitted = text

func _click(control: Control) -> void:
	var position := control.get_global_rect().get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = position
	press.global_position = position
	Input.parse_input_event(press)
	await process_frame
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = position
	release.global_position = position
	Input.parse_input_event(release)

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("Real rendered GUI required");return
	var prompts := OS.get_environment("TRENVOQ_GUI_PROMPTS")
	var output := OS.get_environment("TRENVOQ_GUI_OUTPUT")
	var evidence := OS.get_environment("TRENVOQ_GUI_EVIDENCE")
	if prompts.is_empty() or output.is_empty() or evidence.is_empty() or FileAccess.file_exists(output):
		_fail("Invalid output or previous run exists");return
	var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(prompts))
	if not rows is Array or rows.size() != 10:
		_fail("Expected explicitly frozen ten questions");return
	var writer := FileAccess.open(output, FileAccess.WRITE)
	if writer == null:
		_fail("Cannot save results");return
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false)
	updater.set_auto_download(false)
	updater.set_auto_apply(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	main.user_message_submitted.connect(_on_submitted)
	for i in range(8):
		await process_frame
	var input := main.get("input") as TextEdit
	var chats := main.get("chats") as ChatStore
	var send := main.find_child("SendButton", true, false) as Button
	if input == null or chats == null or send == null:
		_fail("Ordinary GUI composer not available");return
	for row: Dictionary in rows:
		var chat_id := chats.create_chat()
		main.call("_render_active_chat")
		input.grab_focus()
		input.insert_text_at_caret(str(row.prompt))
		await process_frame
		await RenderingServer.frame_post_draw
		if not send.is_visible_in_tree() or send.disabled or input.text != str(row.prompt):
			_fail("Visible send button/input did not match");return
		var before := submit_count
		var start := Time.get_ticks_msec()
		await _click(send)
		await process_frame
		if submit_count != before + 1 or last_submitted != str(row.prompt):
			_fail("Actual pointer click did not submit exact prompt");return
		var response: Dictionary = {}
		var outcome := "timeout"
		while Time.get_ticks_msec() - start < 180000:
			var messages: Array = chats.get_chat(chat_id).get("messages", [])
			if messages.size() >= 2 and str(messages[-1].get("role", "")) == "assistant":
				response = messages[-1]
				var meta: Dictionary = response.get("metadata", {})
				outcome = "technical_error" if bool(meta.get("core_failed", false)) else ("empty" if str(response.get("content", "")).strip_edges().is_empty() else "answer")
				break
			await process_frame
		var committed_ms := Time.get_ticks_msec()-start
		var paint_ms: Variant = null
		if outcome != "timeout":
			await RenderingServer.frame_post_draw
			paint_ms = Time.get_ticks_msec()-start
			var image := root.get_texture().get_image()
			if image == null or image.is_empty() or image.save_png(evidence.path_join(str(row.id)+".png")) != OK:
				_fail("Rendered evidence unavailable");return
		var rec := {"id":row.id,"prompt":row.prompt,"outcome":outcome,"answer":response.get("content",""),"metadata":response.get("metadata",{}),"display":DisplayServer.get_name(),"elapsed_chat_commit_ms":committed_ms,"first_confirmed_render_ms":paint_ms,"actual_pointer_input":true,"cold_warm":"cold" if submit_count==1 else "warm","count_toward_final_10000":false}
		writer.store_line(JSON.stringify(rec))
		writer.flush()
		print("GUI_PILOT_CHAT_COMMIT ",row.id," ",outcome," ",committed_ms,"ms")
		if outcome == "timeout":
			break
	writer.close()
	main.queue_free()
	await process_frame
	print("TRENVOQ_GUI_PILOT_END submit_count=",submit_count)
	quit(0)
