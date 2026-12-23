extends SceneTree

var submit_count := 0
var last_submitted := ""
var seen_visible_text := false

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

func _persisted(chat_id: String, prompt_id: String, response_id: String, prompt: String, answer: String) -> bool:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://aurorafox_chats.json"))
	if not raw is Dictionary: return false
	for chat: Dictionary in raw.get("chats", []):
		if str(chat.get("id","")) != chat_id: continue
		var msgs: Array = chat.get("messages", [])
		if msgs.size() < 2: return false
		var user_msg: Dictionary = msgs[-2]
		var assistant_msg: Dictionary = msgs[-1]
		return (str(user_msg.get("id","")) == prompt_id and str(user_msg.get("role","")) == "user"
			and str(user_msg.get("content","")) == prompt and str(assistant_msg.get("id","")) == response_id
			and str(assistant_msg.get("role","")) == "assistant" and str(assistant_msg.get("content","")) == answer)
	return false

func _persisted_user(chat_id: String, prompt_id: String, prompt: String) -> bool:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://aurorafox_chats.json"))
	if not raw is Dictionary: return false
	for chat: Dictionary in raw.get("chats", []):
		if str(chat.get("id",""))!=chat_id: continue
		for msg: Dictionary in chat.get("messages",[]):
			if str(msg.get("id",""))==prompt_id and str(msg.get("role",""))=="user" and str(msg.get("content",""))==prompt: return true
	return false

func _final_text_in_view(main: Node, answer: String) -> bool:
	if answer.strip_edges().is_empty(): return false
	var list := main.get("message_list") as Control
	var scroll := main.get("message_scroll") as Control
	if list == null or scroll == null: return false
	for index in range(list.get_child_count()-1, -1, -1):
		var row := list.get_child(index)
		var card := row.get_node_or_null("MessageCard") as Control
		if card == null or card.is_queued_for_deletion() or bool(card.get_meta(&"author_is_user",false)): continue
		var label := card.find_child("MessageContent",true,false) as RichTextLabel
		if label == null or not label.is_visible_in_tree() or label.text != answer: return false
		return label.get_global_rect().intersects(scroll.get_global_rect()) and label.get_global_rect().intersects(Rect2(Vector2.ZERO,root.get_visible_rect().size))
	return false

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		_fail("Real rendered GUI required");return
	var prompts := OS.get_environment("TRENVOQ_GUI_PROMPTS")
	var plan_path := OS.get_environment("TRENVOQ_GUI_SESSIONS")
	var output := OS.get_environment("TRENVOQ_GUI_OUTPUT")
	var evidence := OS.get_environment("TRENVOQ_GUI_EVIDENCE")
	if prompts.is_empty() or plan_path.is_empty() or output.is_empty() or evidence.is_empty() or FileAccess.file_exists(output):
		_fail("Invalid output or previous run exists");return
	var rows: Variant = JSON.parse_string(FileAccess.get_file_as_string(prompts))
	var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(plan_path))
	if not rows is Array or rows.size()!=10 or not plan is Dictionary or not plan.get("session_plan",[]) is Array:
		_fail("Expected frozen ten questions and their session plan");return
	var by_id: Dictionary = {}
	var ids: Array[String] = []
	for row: Dictionary in rows:
		if row.size()!=2 or not row.has("id") or not row.has("prompt") or by_id.has(str(row.id)):
			_fail("Only unique id+prompt input rows allowed");return
		by_id[str(row.id)] = row
		ids.append(str(row.id))
	var plan_ids: Array[String] = []
	for session: Dictionary in plan["session_plan"]:
		if not bool(session.get("fresh_chat",false)):
			_fail("Every session must start in a fresh chat");return
		for id: Variant in session.get("ordered_case_ids",[]): plan_ids.append(str(id))
	if plan_ids!=ids or (str(plan.get("mode",""))=="linked" and plan.session_plan.size()!=1) or (str(plan.get("mode",""))=="independent" and plan.session_plan.size()!=10):
		_fail("Session plan mismatches frozen rows");return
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
	for i in range(8): await process_frame
	var input := main.get("input") as TextEdit
	var chats := main.get("chats") as ChatStore
	var send := main.find_child("SendButton", true, false) as Button
	if input == null or chats == null or send == null:
		_fail("Ordinary GUI composer unavailable");return
	var stop_batch := false
	for session: Dictionary in plan["session_plan"]:
		var chat_id := chats.create_chat()
		main.call("_render_active_chat")
		await process_frame
		if not chats.get_chat(chat_id).get("messages",[]).is_empty():
			_fail("Fresh chat not empty");return
		for case_id: Variant in session["ordered_case_ids"]:
			var row: Dictionary = by_id[str(case_id)]
			var earlier: Array = chats.get_chat(chat_id).get("messages",[])
			var message_count := earlier.size()
			if chats.active_chat_id!=chat_id or bool(main.get("request_busy")) or not input.text.is_empty():
				_fail("Previous request still busy or unexpected chat/input");return
			input.grab_focus()
			input.insert_text_at_caret(str(row.prompt))
			await process_frame
			await RenderingServer.frame_post_draw
			if not send.is_visible_in_tree() or send.disabled or input.text!=str(row.prompt):
				_fail("Visible SendButton/input did not match");return
			var before := submit_count
			var start := Time.get_ticks_msec()
			var wall_start := Time.get_unix_time_from_system()
			await _click(send)
			await process_frame
			if submit_count!=before+1 or last_submitted!=str(row.prompt):
				_fail("Actual pointer click did not submit exact prompt");return
			var response: Dictionary = {}
			var user_id := ""
			var outcome := "timeout"
			var failure_detail := ""
			while Time.get_ticks_msec()-start < 180000:
				var messages: Array = chats.get_chat(chat_id).get("messages",[])
				if messages.size()>message_count+2:
					_fail("Duplicate or unexpected messages after submit");return
				if messages.size()>=message_count+1:
					var newest_user: Dictionary = messages[message_count]
					if str(newest_user.get("role",""))!="user" or str(newest_user.get("content",""))!=str(row.prompt):
						_fail("Persisted chat user turn differs from pointer payload");return
					user_id=str(newest_user.get("id",""))
				if messages.size()==message_count+2 and str(messages[-1].get("role",""))=="assistant":
					response=messages[-1].duplicate(true)
					var meta: Dictionary=response.get("metadata",{})
					outcome="technical_error" if bool(meta.get("core_failed",false)) else ("empty" if str(response.get("content","")).strip_edges().is_empty() else "answer")
					break
				await process_frame
			var committed_ms: Variant=null if outcome=="timeout" else Time.get_ticks_msec()-start
			var paint_ms: Variant=null
			var visible_ms: Variant=null
			var persistence_ms: Variant=null
			var persist_ok := false
			var screenshot_ok := false
			var timeout_cancel_attempted := false
			var timeout_recovered := false
			var timeout_user_readback_ok := false
			var timeout_stop_screenshot_ok := false
			var late_or_cancel_marker := ""
			var answer := str(response.get("content",""))
			var response_id := str(response.get("id",""))
			if outcome!="timeout":
				# Observe final frame first: disk read-back is a separate, later metric.
				await RenderingServer.frame_post_draw
				paint_ms=Time.get_ticks_msec()-start
				if _final_text_in_view(main,answer):
					visible_ms=paint_ms
				var img := root.get_texture().get_image()
				screenshot_ok=img!=null and not img.is_empty() and img.save_png(evidence.path_join(str(row.id)+".png"))==OK
				var persist_deadline := Time.get_ticks_msec()+10000
				while Time.get_ticks_msec()<persist_deadline:
					if _persisted(chat_id,user_id,response_id,str(row.prompt),answer):
						persist_ok=true
						persistence_ms=Time.get_ticks_msec()-start
						break
					await process_frame
				if not persist_ok or not screenshot_ok:
					failure_detail="disk_readback_failed" if not persist_ok else "screenshot_failed"
					outcome="technical_error"
					stop_batch=true
				# No unseen streaming first token is claimed. Final verified text
				# frame is an upper bound on first visible content.
			else:
				failure_detail="gui_commit_deadline"
				# A hard GUI timeout is not a new successful answer. Attempt the
				# same visible Stop action the owner uses; no model replay.
				var stop := main.find_child("DesktopComposerStop",true,false) as Button
				if bool(main.get("request_busy")) and stop!=null and stop.is_visible_in_tree() and not stop.disabled and bool(main.call("can_cancel_composer_request")):
					await _click(stop)
					timeout_cancel_attempted=true
				var cancel_deadline := Time.get_ticks_msec()+15000
				while Time.get_ticks_msec()<cancel_deadline and (bool(main.get("request_busy")) or bool(main.get("core_recovery_busy"))):
					await process_frame
				var actual: Array = chats.get_chat(chat_id).get("messages",[])
				if actual.size()==message_count+2 and str(actual[-1].get("role",""))=="assistant":
					late_or_cancel_marker=str(actual[-1].get("content",""))
				# Cancellation may leave only the original user message or a
				# normal cancellation marker. Preserve both honestly in linked history.
				if actual.size()>=message_count+1 and actual.size()<=message_count+2 and str(actual[message_count].get("role",""))=="user" and str(actual[message_count].get("content",""))==str(row.prompt):
					user_id=str(actual[message_count].get("id",""))
					await process_frame
					timeout_user_readback_ok=_persisted_user(chat_id,user_id,str(row.prompt))
				timeout_recovered=not bool(main.get("request_busy")) and not bool(main.get("core_recovery_busy")) and timeout_user_readback_ok and submit_count==before+1 and chats.active_chat_id==chat_id and input.text.is_empty()
				await RenderingServer.frame_post_draw
				var stop_img := root.get_texture().get_image()
				timeout_stop_screenshot_ok=stop_img!=null and not stop_img.is_empty() and stop_img.save_png(evidence.path_join(str(row.id)+"-timeout.png"))==OK
				if not timeout_recovered:
					failure_detail="gui_commit_deadline; safe_recovery_not_confirmed"
					stop_batch=true
			var message_count_after: int=chats.get_chat(chat_id).get("messages",[]).size()
			var wall_end := Time.get_unix_time_from_system()
			var rec := {"id":row.id,"prompt":row.prompt,"prompt_sha256":str(row.prompt).sha256_text(),"session_id":session.session_id,"chat_id":chat_id,"message_count_before":message_count,"message_count_after":message_count_after,"timeout_cancel_attempted":timeout_cancel_attempted,"timeout_recovered":timeout_recovered,"timeout_user_readback_ok":timeout_user_readback_ok,"timeout_stop_screenshot_ok":timeout_stop_screenshot_ok,"late_or_cancel_marker":late_or_cancel_marker,"user_message_id":user_id,"assistant_message_id":response_id,"outcome":outcome,"failure_detail":failure_detail,"answer":answer,"metadata":response.get("metadata",{}),"display":DisplayServer.get_name(),"elapsed_chat_commit_ms":committed_ms,"final_paint_ms":paint_ms,"first_visible_final_text_upper_bound_ms":visible_ms,"first_visible_ms":null,"first_visible_measurement":"not instrumented; final verified text frame is a separate upper bound","persisted_readback_ms":persistence_ms,"persisted_readback_ok":persist_ok,"screenshot_ok":screenshot_ok,"wall_start_unix_s":wall_start,"wall_end_unix_s":wall_end,"total_elapsed_ms":Time.get_ticks_msec()-start,"actual_pointer_input":true,"cold_warm":"first_request" if submit_count==1 else "subsequent_request","count_toward_final_10000":false}
			writer.store_line(JSON.stringify(rec))
			writer.flush()
			print("GUI_PILOT80_ROW ", row.id, " ", outcome, " ", rec.total_elapsed_ms)
			# Product may briefly perform recovery after a technical result.
			# Wait boundedly for normal entry point readiness, never replay a row.
			if not stop_batch:
				var ready_deadline := Time.get_ticks_msec()+10000
				while Time.get_ticks_msec()<ready_deadline and bool(main.get("request_busy")):
					await process_frame
				if bool(main.get("request_busy")): stop_batch=true
			if stop_batch: break
		if stop_batch: break
	writer.close()
	main.queue_free()
	await process_frame
	print("TRENVOQ_GUI_PILOT80_END submit_count=",submit_count," unrun=",rows.size()-submit_count)
	quit(0)
