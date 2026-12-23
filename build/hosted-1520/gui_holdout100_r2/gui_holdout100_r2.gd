extends SceneTree
# Test-only fail-closed wrapper. Product main/composer is unchanged.
const Intent=preload("res://scripts/chat_execution_intent.gd")
var observed_tool_calls := 0
func _tool_called(_name: String,_args: Dictionary) -> void:
	observed_tool_calls+=1
func _deny_tool(_args: Dictionary,_guard: Callable=Callable()) -> Dictionary:
	return {"ok":false,"error":"holdout_fixture_tool_execution_disabled"}
func _deny_security_review(_scope: String,_baseline: String) -> bool:
	return false

var submit_count := 0
var last_submitted := ""
var seen_visible_text := false

func _fingerprint(messages: Array) -> String:
	var parts: Array = []
	for msg: Dictionary in messages:
		parts.append([str(msg.get("id","")),str(msg.get("role","")),str(msg.get("content",""))])
	return JSON.stringify(parts).sha256_text()

func _disk_checkpoint(chat_id: String, require_active := true) -> Dictionary:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string("user://aurorafox_chats.json"))
	if not raw is Dictionary: return {}
	if require_active and str(raw.get("active_chat_id",""))!=chat_id: return {}
	for chat: Dictionary in raw.get("chats",[]):
		if str(chat.get("id",""))==chat_id:
			var messages: Array = chat.get("messages",[])
			return {"chat_id":chat_id,"message_count":messages.size(),"history_sha256":_fingerprint(messages)}
	return {}

# Linux AutonomousCoordinator registers four known tools after 180 frames.
# Wait for completed registration before fingerprint; never run autowork.
const EARLY_REGISTRY_SHA := "f46a4676397748ca4a8ddba1dbf050831a473ceb761cc041e09d0878e7b4a305"
const READY_REGISTRY_SHA := "61fbfa6d8f226a4a767bf848ea9e8d61889641f518b4121d8846bbf36066dc36"
const COORDINATION_NAMES := ["aurora_autonomous_cycle", "aurora_research_now", "aurora_sync_now", "aurora_sync_status"]
func _ready_registry(main: Node, registry: ToolRegistry) -> Array:
	var coordinator := main.get_node_or_null("AutonomousCoordinator")
	if coordinator == null or bool(coordinator.get("autonomous_enabled")): return []
	var first: Array=registry.tools.keys();first.sort()
	var first_sha:=JSON.stringify(first).sha256_text()
	if first_sha not in [EARLY_REGISTRY_SHA,READY_REGISTRY_SHA]: return []
	var deadline:=Time.get_ticks_msec()+30000
	for _frame in range(361):
		if bool(coordinator.get("autonomous_enabled")) or Time.get_ticks_msec()>deadline: return []
		var names: Array=registry.tools.keys();names.sort()
		var actual:=JSON.stringify(names).sha256_text()
		if actual==READY_REGISTRY_SHA:
			for name in COORDINATION_NAMES:
				if not registry.tools.has(name):return []
			var timer:=coordinator.get("_timer") as Timer
			if timer==null or not timer.is_stopped():return []
			# More frames detect unexpected registrations before any inference.
			for _wait in range(8): await process_frame
			var final: Array=registry.tools.keys();final.sort()
			if final!=names or bool(coordinator.get("autonomous_enabled")) or not timer.is_stopped():return []
			print("TRENVOQ_HOLDOUT_REGISTRY_READY initial=",first.size()," ready=",final.size()," sha=",actual," autonomy=false")
			return final
		if actual!=EARLY_REGISTRY_SHA:return []
		await process_frame
	return []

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
	if not rows is Array or rows.is_empty() or rows.size()>50 or not plan is Dictionary or not plan.get("session_plan",[]) is Array:
		_fail("Expected frozen segment questions and their session plan");return
	var by_id: Dictionary = {}
	var ids: Array[String] = []
	for row: Dictionary in rows:
		if row.size()!=2 or not row.has("id") or not row.has("prompt") or by_id.has(str(row.id)):
			_fail("Only unique id+prompt input rows allowed");return
		by_id[str(row.id)] = row
		ids.append(str(row.id))
	var plan_ids: Array[String] = []
	for session: Dictionary in plan["session_plan"]:
		if not bool(session.get("fresh_chat",false)) and not bool(session.get("resume_after_restart",false)):
			_fail("Every session must start in a fresh chat");return
		for id: Variant in session.get("ordered_case_ids",[]): plan_ids.append(str(id))
	if plan_ids!=ids:
		_fail("Session plan mismatches frozen rows");return
	var writer := FileAccess.open(output, FileAccess.WRITE)
	if writer == null:
		_fail("Cannot save results");return
	var submissions := FileAccess.open(output+".submitted",FileAccess.WRITE)
	if submissions == null:
		_fail("Cannot save submission checkpoints");return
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
	var registry := main.get("tools") as ToolRegistry
	if registry == null:
		_fail("Actual tool registry missing");return
	registry.tool_called.connect(_tool_called)
	var registry_names: Array=await _ready_registry(main,registry)
	if registry_names.is_empty() or observed_tool_calls!=0 or submit_count!=0:
		_fail("Stable exact registry not proven without pointer/action");return
	var registry_sha := JSON.stringify(registry_names).sha256_text()
	if registry_sha!=str(plan.get("tool_names_sha256","")):
		_fail("Rendered registry differs from inert classification registry; no pointer offered");return
	# Keep every real tool name/schema for classification and prompt parity.
	# In this test fixture replace callable execution only, and deny the
	# security-specific review hook; direct Chat should call none at all.
	for name in registry_names:
		registry.tools[name]["callable"]=Callable(self,"_deny_tool")
	registry.security_owner_review=Callable(self,"_deny_security_review")
	var stop_batch := false
	var checkpoint_path := OS.get_environment("TRENVOQ_GUI_CHECKPOINT")
	var resume_proof: Dictionary = {}
	var checkpoint_out: Dictionary = {}
	var last_chat_id := ""
	for session: Dictionary in plan["session_plan"]:
		var chat_id := ""
		var isolation_source: Dictionary = {}
		if bool(session.get("preserve_previous_session_chat",false)):
			isolation_source=_disk_checkpoint(last_chat_id,false)
			if isolation_source.is_empty(): _fail("Isolation source chat absent from disk");return
		if bool(session.get("resume_after_restart",false)):
			var prior: Variant = JSON.parse_string(FileAccess.get_file_as_string(checkpoint_path))
			if not prior is Dictionary or str(prior.get("session_id",""))!=str(session.session_id) or int(prior.get("app_pid",0))==OS.get_process_id():
				_fail("Actual restart checkpoint missing or same PID");return
			chat_id=str(prior.get("chat_id",""))
			var disk := _disk_checkpoint(chat_id)
			var loaded: Array=chats.get_chat(chat_id).get("messages",[])
			if chats.active_chat_id!=chat_id or disk.is_empty() or int(disk.get("message_count",-1))!=int(prior.get("message_count",-2)) or str(disk.get("history_sha256",""))!=str(prior.get("history_sha256","")) or _fingerprint(loaded)!=str(prior.get("history_sha256","")):
				_fail("Restart persisted history mismatch");return
			resume_proof={"old_pid":prior.app_pid,"new_pid":OS.get_process_id(),"chat_id":chat_id,"message_count":loaded.size(),"history_sha256":_fingerprint(loaded),"session_id":session.session_id}
			var proof := FileAccess.open(checkpoint_path+".resumed",FileAccess.WRITE)
			if proof==null: _fail("Cannot write restart proof");return
			proof.store_string(JSON.stringify(resume_proof))
			proof.close()
		else:
			chat_id=chats.create_chat()
			main.call("_render_active_chat")
			await process_frame
			if not chats.get_chat(chat_id).get("messages",[]).is_empty():
				_fail("Fresh chat not empty");return
		last_chat_id=chat_id
		for case_id: Variant in session["ordered_case_ids"]:
			var row: Dictionary = by_id[str(case_id)]
			var earlier: Array = chats.get_chat(chat_id).get("messages",[])
			var message_count := earlier.size()
			if chats.active_chat_id!=chat_id or bool(main.get("request_busy")) or not input.text.is_empty():
				_fail("Previous request still busy or unexpected chat/input");return
			var current_registry_names: Array=registry.tools.keys()
			current_registry_names.sort()
			if JSON.stringify(current_registry_names).sha256_text()!=registry_sha:
				_fail("Registry names changed after stable readiness; no pointer offered");return
			if observed_tool_calls!=0:
				_fail("Unexpected tool attempt; no pointer offered");return
			for name in current_registry_names:
				if registry.tools[name].get("callable")!=Callable(self,"_deny_tool"):
					_fail("Inert callable changed; no pointer offered");return
			if registry.security_owner_review!=Callable(self,"_deny_security_review"):
				_fail("Inert security review changed; no pointer offered");return
			var pre_submit_route:=Intent.classify(str(row.prompt),current_registry_names)
			if pre_submit_route==Intent.ACTION:
				var refused:=FileAccess.open(output+".rendered-safety-blocked.jsonl",FileAccess.WRITE)
				if refused!=null:
					refused.store_line(JSON.stringify({"id":row.id,"prompt_sha256":str(row.prompt).sha256_text(),"route":pre_submit_route,"actual_pointer_input":false,"reason":"rendered_classifier_action_safety_block"}))
					refused.close()
				_fail("Rendered classifier selected ACTION; no pointer submission");return
			var tool_calls_before:=observed_tool_calls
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
			submissions.store_line(JSON.stringify({"id":row.id,"prompt_sha256":str(row.prompt).sha256_text(),"session_id":session.session_id,"chat_id":chat_id,"app_pid":OS.get_process_id(),"wall_start_unix_s":wall_start,"actual_pointer_input":true,"pre_submit_route":pre_submit_route,"tool_names_sha256":registry_sha,"inert_tool_guard":true}))
			submissions.flush()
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
			if not isolation_source.is_empty() and _disk_checkpoint(str(isolation_source.chat_id),false)!=isolation_source:
				_fail("Isolation source history changed or lost");return
			var message_count_after: int=chats.get_chat(chat_id).get("messages",[]).size()
			var wall_end := Time.get_unix_time_from_system()
			var rec := {"id":row.id,"prompt":row.prompt,"prompt_sha256":str(row.prompt).sha256_text(),"session_id":session.session_id,"chat_id":chat_id,"message_count_before":message_count,"message_count_after":message_count_after,"timeout_cancel_attempted":timeout_cancel_attempted,"timeout_recovered":timeout_recovered,"timeout_user_readback_ok":timeout_user_readback_ok,"timeout_stop_screenshot_ok":timeout_stop_screenshot_ok,"late_or_cancel_marker":late_or_cancel_marker,"user_message_id":user_id,"assistant_message_id":response_id,"outcome":outcome,"failure_detail":failure_detail,"answer":answer,"metadata":response.get("metadata",{}),"display":DisplayServer.get_name(),"elapsed_chat_commit_ms":committed_ms,"final_paint_ms":paint_ms,"first_visible_final_text_upper_bound_ms":visible_ms,"first_visible_ms":null,"first_visible_measurement":"not instrumented; final verified text frame is a separate upper bound","persisted_readback_ms":persistence_ms,"persisted_readback_ok":persist_ok,"screenshot_ok":screenshot_ok,"wall_start_unix_s":wall_start,"wall_end_unix_s":wall_end,"total_elapsed_ms":Time.get_ticks_msec()-start,"actual_pointer_input":true,"cold_warm":"first_request" if submit_count==1 else "subsequent_request","count_toward_holdout100_answer_submission":true,"pre_submit_route":pre_submit_route,"tool_names_sha256":registry_sha,"inert_tool_guard":true,"tool_calls_since_submit":observed_tool_calls-tool_calls_before,"app_pid":OS.get_process_id(),"isolation_source_chat_id":str(isolation_source.get("chat_id","")),"isolation_source_history_sha256":str(isolation_source.get("history_sha256",""))}
			writer.store_line(JSON.stringify(rec))
			writer.flush()
			print("GUI_HOLDOUT100_ROW ", row.id, " ", outcome, " ", rec.total_elapsed_ms)
			if observed_tool_calls!=tool_calls_before:
				_fail("Unexpected tool invocation attempted; inert fixture stopped further submissions");return
			# Product may briefly perform recovery after a technical result.
			# Wait boundedly for normal entry point readiness, never replay a row.
			if not stop_batch:
				var ready_deadline := Time.get_ticks_msec()+10000
				while Time.get_ticks_msec()<ready_deadline and (bool(main.get("request_busy")) or bool(main.get("core_recovery_busy"))):
					await process_frame
				if bool(main.get("request_busy")) or bool(main.get("core_recovery_busy")): stop_batch=true
			if stop_batch: break
		if stop_batch: break
	submissions.close()
	writer.close()
	if bool(plan.get("checkpoint_after",false)) and not stop_batch and submit_count==rows.size():
		var final_session: Dictionary=plan.session_plan[-1]
		checkpoint_out=_disk_checkpoint(last_chat_id)
		if checkpoint_out.is_empty() or str(checkpoint_out.history_sha256)!=_fingerprint(chats.get_chat(last_chat_id).get("messages",[])):
			_fail("Cannot prove restart checkpoint on disk");return
		checkpoint_out["session_id"]=final_session.session_id
		checkpoint_out["app_pid"]=OS.get_process_id()
		var cp := FileAccess.open(checkpoint_path,FileAccess.WRITE)
		if cp==null: _fail("Cannot write restart checkpoint");return
		cp.store_string(JSON.stringify(checkpoint_out))
		cp.close()
	main.queue_free()
	await process_frame
	print("TRENVOQ_GUI_HOLDOUT100_END submit_count=",submit_count," unrun=",rows.size()-submit_count)
	quit(0)
