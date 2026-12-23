extends SceneTree

func _initialize() -> void: call_deferred("_run")
func _check(condition: bool,label:String) -> bool:
	if not condition: printerr("LOCAL_STATIC_PYTHON_COMPOSER_FAIL ",label);quit(1)
	return condition

func _run() -> void:
	var updater := root.get_node_or_null("AuroraUpdate") as AuroraUpdateManager
	if updater != null:
		updater.set_auto_check(false);updater.set_auto_download(false);updater.set_auto_apply(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main);current_scene=main
	for i in range(4): await process_frame
	var chats := main.get("chats") as ChatStore
	var editor := main.get("input") as TextEdit
	var ai := main.get("ai") as AIClient
	if not _check(chats!=null and editor!=null and ai!=null,"composer missing"):return
	var cases := [
		["Что выведет Python: print(5*9-1)?","44","local_static_python_result"],
		["Что выведит пайтон: print(13 % 4)?","1","local_static_python_result"],
		["Что выведет Python:\nfor j in range(6,10,2):\n    print(j)","6\n8","local_static_python_result"],
		["Вычисли 39+28","67","local_numeric_calculator"],
		["Дословно повтори: Fixture-946","Fixture-946","local_text_copy"]
	]
	for row in cases:
		var chat := chats.create_chat()
		main.call("_set_empty_chat_mode",false);main.call("_render_active_chat")
		editor.text=row[0];var start:=Time.get_ticks_msec()
		main.call_deferred("_submit_current")
		while Time.get_ticks_msec()-start < 2500 and chats.get_chat(chat).get("messages",[]).size()<2:
			await process_frame
		var msgs: Array=chats.get_chat(chat).get("messages",[])
		if not _check(msgs.size()==2,"reply missing"):return
		var m: Dictionary=msgs[-1];var meta: Dictionary=m.get("metadata",{})
		if not _check(m.content==row[1] and meta.get("response_origin","")==row[2] and meta.get("runtime","")==row[2] and meta.get("active_model","x")=="" and ai.core_runtime.desktop_runtime.server_pid==0,"value/origin/model boot "+JSON.stringify(m)):return
		for i in range(2): await process_frame
		var origin := main.find_child("MessageOrigin",true,false) as Label
		if not _check(origin!=null and origin.is_visible_in_tree() and origin.text.contains("модель не использовалась"),"visible origin label missing"):return
		if row[2]=="local_static_python_result":
			if not _check(origin.text.contains("Локальная проверка выражения/кода") and JSON.stringify(meta.get("composer_activity",[])).contains("Код не запускался"),"static proof disclosure missing"):return
		print("LOCAL_STATIC_PYTHON_COMPOSER_CASE ",JSON.stringify({"query":row[0],"answer":m.content,"origin":row[2],"elapsed_ms":Time.get_ticks_msec()-start,"engine_pid":ai.core_runtime.desktop_runtime.server_pid}))
	print("LOCAL_STATIC_PYTHON_COMPOSER PASS cases=",cases.size())
	main.queue_free();await process_frame;quit(0)
