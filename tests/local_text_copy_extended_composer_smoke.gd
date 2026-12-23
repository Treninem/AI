extends SceneTree
# Disposable profile; actual main composer, exact pinned engine for safe negatives.
func _initialize() -> void:
	call_deferred("_run")
func _check(condition: bool, label: String) -> bool:
	if not condition:
		printerr("LOCAL_TEXT_COPY_EXTENDED_COMPOSER_FAIL ",label)
		quit(1)
	return condition
func _run() -> void:
	var updater := root.get_node_or_null("AuroraUpdate") as AuroraUpdateManager
	if updater != null:
		updater.set_auto_check(false); updater.set_auto_download(false); updater.set_auto_apply(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene=main
	for i in range(4): await process_frame
	var chats := main.get("chats") as ChatStore
	var editor := main.get("input") as TextEdit
	var ai := main.get("ai") as AIClient
	var agent := main.get("agent") as AgentCore
	var registry := main.get("tools") as ToolRegistry
	if not _check(chats!=null and editor!=null and ai!=null and agent!=null and registry!=null,"missing composer"):return
	registry.tools.clear()
	agent.enable_planning=false
	agent.enable_specialist_team=false
	agent.enable_self_check=false
	agent.enable_skill_learning=false
	agent.enable_dream_cycle=false
	if OwnerResourcePolicy.save({"chat_max_tokens":128})!=OK:quit(1);return
	var runtime := ai.core_runtime.desktop_runtime
	var cases := [
		["P1","Дословно воспроизведи фразу «Проверка-827», не меняй буквы.","Проверка-827","local_text_copy"],
		["P2","Точно повтори текст «Озеро 102», ничего не исправляй.","Озеро 102","local_text_copy"],
		["P3","Ровно выведи строку «МЕТКА-33», не корректируйте ошибки.","МЕТКА-33","local_text_copy"],
		["P4","Без изменений повторите следующую фразу «  Знак  051  ». Без исправлений.","  Знак  051  ","local_text_copy"],
		["P5","Символ в символ скопируй сообщение «a_09 = 3» и не редактируй текст.","a_09 = 3","local_text_copy"],
		["P6","Буквально ответь «Ошибка модели: контроль», не исправляй.","Ошибка модели: контроль","local_text_copy"],
		["P7","Повтори точно «Юг-84», ничего больше.","Юг-84","local_text_copy"],
		["P8","Дословно повтори: Тест-035","Тест-035","local_text_copy"],
		["P9","Повтори ровно строку:  ТЕКСТ 088  "," ТЕКСТ 088  ","local_text_copy"],
		["P10","Repeat verbatim: sample_075","sample_075","local_text_copy"],
		["P11","Точно повтори: Синий мост 008","Синий мост 008","local_text_copy"],
		["P12","  Дословно повтори: ё Ё 01  ","ё Ё 01  ","local_text_copy"],
		["P13","Повтори дословно «🚀 ё Е Ё é!»","🚀 ё Е Ё é!","local_text_copy"],
		["C1","Вычисли 17+29","46","local_numeric_calculator"],
		["N1","Дословно повтори «синий», затем объясни.","","model"],
		["N2","Точно повтори: слово потом переведи","","model"],
		["N3","Повтори: проверка","","model"],
		["N4","Точно повтори «слово», не объясняй.","","model"],
		["N5","Точно повтори «А» и «Б»","","model"]
	]
	var saved := {}
	for row in cases:
		var chat := chats.create_chat()
		main.call("_render_active_chat")
		editor.text=row[1]
		var start := Time.get_ticks_msec()
		main.call_deferred("_submit_current")
		var limit := 2000 if row[3]!="model" else 35000
		while Time.get_ticks_msec()-start<limit and chats.get_chat(chat).get("messages",[]).size()<2:
			await process_frame
		var msgs: Array=chats.get_chat(chat).get("messages",[])
		if not _check(msgs.size()==2,"reply missing "+str(row[0])):return
		var msg: Dictionary=msgs[-1]
		var meta: Dictionary=msg.get("metadata",{})
		if not _check(msgs[0].content==row[1],"user text changed "+str(row[0])):return
		var origin := str(meta.get("response_origin",""))
		var elapsed := Time.get_ticks_msec()-start
		if row[3]!="model":
			if not _check(msg.content.to_utf8_buffer()==str(row[2]).to_utf8_buffer() and origin==row[3] and meta.get("runtime","")==row[3] and meta.get("active_model","x")=="" and not meta.get("core_failed",true) and runtime.server_pid==0,"wrong literal/origin or model boot "+JSON.stringify(msg)):return
			for i in range(2):await process_frame
			var disclosure := main.find_child("MessageOrigin",true,false) as Label
			if not _check(disclosure!=null and disclosure.is_visible_in_tree() and disclosure.text.contains("модель не использовалась"),"model origin label missing"):return
			saved[chat]=row[2]
		else:
			if not _check(origin=="aurorafox_core" and not meta.get("core_failed",true) and runtime.server_pid>0 and str(meta.get("active_model","")).ends_with(".gguf"),"negative did not retain actual model path "+JSON.stringify(msg)):return
		print("LOCAL_TEXT_COPY_EXTENDED_CASE ",JSON.stringify({"id":row[0],"query":row[1],"answer":msg.content,"elapsed_ms":elapsed,"origin":origin,"runtime":meta.get("runtime",""),"active_model":meta.get("active_model",""),"engine_pid":runtime.server_pid}))
		for i in range(2):await process_frame
	chats.save_all()
	var persisted=JSON.parse_string(FileAccess.get_file_as_string(ChatStore.SAVE_PATH))
	if not _check(persisted is Dictionary and persisted.has("chats"),"chat persistence unavailable"):return
	var count := 0
	for chat in persisted.chats:
		if saved.has(chat.id):
			if not _check(chat.messages[-1].content.to_utf8_buffer()==str(saved[chat.id]).to_utf8_buffer(),"persisted literal changed"):return
			count+=1
	if not _check(count==saved.size(),"missing persisted rows"):return
	print("LOCAL_TEXT_COPY_EXTENDED_COMPOSER PASS cases=",cases.size()," persisted=",count)
	main.queue_free()
	await process_frame
	quit(0)
