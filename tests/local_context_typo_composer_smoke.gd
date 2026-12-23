extends SceneTree
# Inert actual ordinary composer. Capture messages; never start an engine.
class CaptureAI extends AIClient:
	var seen: Array = []
	var calls := 0
	func chat_cancellable(messages: Array, _temperature: float, _check: Callable) -> Dictionary:
		seen = messages.duplicate(true);calls+=1
		return {"ok":true,"content":"Fixture reply"}
	func chat(messages: Array, _temperature: float = 0.2) -> Dictionary:
		seen = messages.duplicate(true);calls+=1
		return {"ok":true,"content":"Fixture reply"}
func _initialize() -> void: call_deferred("_run")
func _check(ok: bool,label: String) -> bool:
	if not ok:printerr("CONTEXT_TYPO_COMPOSER_FAIL ",label)
	return ok
func _system(probe: CaptureAI) -> String:
	for row in probe.seen:
		if row is Dictionary and row.get("role","")=="system":return str(row.content)
	return ""
func _seed(chats: ChatStore, history: Array) -> String:
	var id:=chats.create_chat("Synthetic")
	for row in history:chats.add_message(row[0],row[1])
	return id
func _run() -> void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST")!="1":
		quit(2);return
	var candidate:=OS.get_environment("CONTEXT_TYPO_CANDIDATE")=="1"
	var out:=FileAccess.open(OS.get_environment("CONTEXT_TYPO_COMPOSER_OUTPUT"),FileAccess.WRITE)
	if out==null:quit(2);return
	var updater:=root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false);updater.set_auto_download(false);updater.set_auto_apply(false)
	var main: Node=(load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	var probe:=CaptureAI.new()
	main.ai=probe
	root.add_child(main);current_scene=main
	for i in range(8):await process_frame
	var chats:=main.get("chats") as ChatStore
	var input:=main.get("input") as TextEdit
	var agent:=main.get("agent") as AgentCore
	var memory:=main.get("memory") as MemoryStore
	var inert:=ToolRegistry.new()
	agent.tools=inert
	var runtime:=probe.core_runtime.desktop_runtime
	var failures:=0
	var earlier:="Объект «Ралвент» имеет номер 245."
	var later:="Объект «Ралвент» теперь имеет номер 809."
	var decoy:="Персонаж «Лезарин» носит серый плащ."
	var q:="Скажи, какие сведения о «Рлавент» я сообщал ранее?"
	var clean:="Скажи, какие сведения о «Ралвент» я сообщал ранее?"
	var fixtures:=[
		["S1",[[ "user",earlier],["assistant","Понял."],["user",later],["assistant","Принято."],["user",decoy],["assistant","Понял."]],q,"candidate_add"],
		["S2",[["user",earlier],["assistant","Понял."],["user",later],["assistant","Принято."],["user",decoy]],clean,"unchanged"],
		["S3",[["user","Объект «Лаперон» имеет номер 14."],["user","Объект «Лпаерон» имеет номер 18."]],"Напомни сведения о «Лаперон» в этой беседе.","unchanged"],
		["S4",[["user","Объект «Пларенис» имеет номер 28."],["user","Объект «Парленис» имеет номер 30."]],"Напомни сведения о «Парленис» в этой беседе.","unchanged"],
		["S5",[["user",earlier]],"Напомни, что известно о «Ралвента» в этой беседе?","unchanged"],
		["S6",[["user",earlier]],"Повтори дословно «Рлавент».","literal_no_model"],
		["S7",[["user",earlier]],"Объясни код Python «Рлавент», который я писал.","unchanged"],
		["S8",[["assistant",earlier]],q,"unchanged"],
		["S9",[["user","Объект «Мраевин» имеет номер 28."],["user","Объект «Маервин» имеет номер 30."]],"Напомни, что известно о «Маревин» в этой беседе?","unchanged"]
	]
	var first_chat:=""
	var first_history_hash:=""
	for row in fixtures:
		var id:=_seed(chats,row[1])
		main.call("_set_empty_chat_mode",false);main.call("_render_active_chat")
		await process_frame
		var history: Array=chats.get_chat(id).get("messages",[])
		var prefix:=JSON.stringify(history)
		var count_before:=history.size()
		var knowledge_before:=JSON.stringify(memory.knowledge)
		var calls_before:=probe.calls
		probe.seen=[]
		input.text=row[2]
		await main.call("_submit_current")
		var after: Array=chats.get_chat(id).get("messages",[])
		var evidence:=_system(probe)
		var exact_prefix:=JSON.stringify(after.slice(0,count_before))==prefix
		var exact_user: bool = after.size()==count_before+2 and after[count_before].content==row[2]
		var exact_model_user: bool = probe.seen.size()>0 and probe.seen[-1].content==row[2]
		if not _check(exact_prefix and exact_user and runtime.server_pid==0 and JSON.stringify(memory.knowledge)==knowledge_before,"history/user/knowledge/runtime changed "+row[0]):failures+=1
		if row[3]=="candidate_add":
			if not _check(probe.calls==calls_before+1 and exact_model_user,"model stub path absent"):failures+=1
			if candidate:
				if not _check(evidence.contains(earlier) and evidence.contains(later) and evidence.find(earlier)<evidence.find(later),"exact chronological evidence missing"):failures+=1
			else:
				if not _check(not evidence.contains(earlier) and not evidence.contains(later),"baseline unexpectedly has typo evidence"):failures+=1
			first_chat=id;first_history_hash=JSON.stringify(after).sha256_text()
		elif row[3]=="literal_no_model":
			if not _check(probe.calls==calls_before and after[-1].content=="Рлавент","literal route altered"):failures+=1
		else:
			if not _check(probe.calls==calls_before+1 and exact_model_user,"noncandidate model path changed "+row[0]):failures+=1
		out.store_line(JSON.stringify({"id":row[0],"candidate":candidate,"system":evidence,"user_exact":exact_user,"model_user_exact":exact_model_user,"history_prefix_unchanged":exact_prefix,"model_calls_delta":probe.calls-calls_before,"response":after[-1].content if after.size()>count_before else ""}))
	# Separate active chat holds no declaration of the matching label. Seed
	# only transient global memory; neither ordinary retrieval nor alias may
	# use it. Earlier conversation remains byte-identical.
	memory.remember("task_plan","Объект «Ралвент» имеет номер 7771.","synthetic_previous_task",0.9,0.9)
	var b:=_seed(chats,[["user","Это другой чат, не содержащий сведения о прежнем объекте."]])
	main.call("_set_empty_chat_mode",false);main.call("_render_active_chat")
	var k_before:=JSON.stringify(memory.knowledge)
	probe.seen=[];input.text=q;await main.call("_submit_current")
	var cross:=_system(probe)
	if not _check(not cross.contains(earlier) and not cross.contains(later) and not cross.contains("7771") and JSON.stringify(chats.get_chat(first_chat).get("messages",[])).sha256_text()==first_history_hash and JSON.stringify(memory.knowledge)==k_before,"cross-chat or persistent knowledge changed"):failures+=1
	out.store_line(JSON.stringify({"id":"CROSS","candidate":candidate,"system":cross,"same_source_history":JSON.stringify(chats.get_chat(first_chat).get("messages",[])).sha256_text()==first_history_hash,"model_calls":probe.calls}))
	# Activate another seeded current chat so every excluded boundary has
	# real matching prior declarations available; absence of evidence alone
	# cannot accidentally make the boundary tests pass.
	var boundary_chat:=_seed(chats,[["user",earlier],["assistant","Понял."],["user",later],["assistant","Принято."]])
	var boundary_history_hash:=JSON.stringify(chats.get_chat(boundary_chat).get("messages",[])).sha256_text()
	# Quote boundary: a supplied conversation_context must never invoke the
	# alias helper, even if it happens to contain explicit prior labels.
	var guard:=func(stage: String,_d: Dictionary)->Dictionary:
		return {"allowed":stage in ["before_task","before_direct_chat","after_direct_chat"],"reason":"fixture_no_actions"}
	var stop:=func()->bool:return false
	probe.seen=[]
	var quote_context:Array=[{"role":"user","content":earlier},{"role":"assistant","content":"Selected previous answer."}]
	await agent.run_task_scoped(q,quote_context,guard,stop,true)
	var quote_sys:=_system(probe)
	out.store_line(JSON.stringify({"id":"QUOTE","candidate":candidate,"system":quote_sys}))
	# Work/nonordinary and positive action paths retain original guard. Even
	# if some direct legacy path is chosen, there must be no new alias note.
	for boundary in ["WORK","ATTACHMENT","ACTION"]:
		probe.seen=[]
		var boundary_task:=q if boundary=="WORK" else (q+" [вложение: fixture]" if boundary=="ATTACHMENT" else "Открой файл и напомни о «Рлавент» в этой беседе.")
		var boundary_result:=await agent.run_task_scoped(boundary_task,[],guard,stop,boundary=="ACTION")
		out.store_line(JSON.stringify({"id":boundary,"candidate":candidate,"system":_system(probe),"result":boundary_result}))
	if not _check(runtime.server_pid==0 and JSON.stringify(chats.get_chat(boundary_chat).get("messages",[])).sha256_text()==boundary_history_hash and JSON.stringify(chats.get_chat(first_chat).get("messages",[])).sha256_text()==first_history_hash,"actual model started or boundary history mutated"):failures+=1
	out.close()
	print("CONTEXT_TYPO_COMPOSER ", "PASS" if failures==0 else "FAIL"," candidate=",candidate," failures=",failures," model_stub_only=true")
	main.queue_free();await process_frame;inert.free()
	quit(0 if failures==0 else 1)
