extends SceneTree
class NoModelAgent extends AgentCore:
	var calls:=0
	func run_task_scoped(_task:String,_context:Array,_guard:Callable,_stop:Callable, _ordinary_chat := false)->String:
		calls+=1
		return "Фиктивный результат"
class LateFileFailure extends AttachmentManager:
	func analyze(path:String,_question:="",_visual:=true)->Dictionary:
		await get_tree().process_frame
		return {"ok":false,"path":path,"error":"Файл исчез после начала локального чтения"}
var failed:=false
func check(ok:bool,label:String)->void:
	if not ok:
		failed=true
		push_error(label)
func _initialize()->void:_run.call_deferred()
func _frames(n:int=8)->void:
	for i in range(n):await process_frame
func _select(main:Node,id:String)->void:
	for node in main.chat_list.find_children("ChatSelectButton","Button",true,false):
		if not node.get_parent().is_queued_for_deletion() and node.get_parent().get_meta(&"chat_id","")==id:
			node.pressed.emit()
			return
func _cards(main:Node)->Array:
	var labels: Array=[]
	for row in main.message_list.get_children():
		if not row.is_queued_for_deletion() and row.get_node_or_null("MessageCard")!=null:
			labels.append(row.find_child("MessageContent",true,false).text)
	return labels
func _run()->void:
	if FileAccess.file_exists("user://aurorafox_chats.json"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main=load("res://main.tscn").instantiate()
	var old=main.agent
	var agent:=NoModelAgent.new()
	main.agent=agent
	old.free()
	old=main.attachments
	main.attachments=LateFileFailure.new()
	old.free()
	root.add_child(main)
	await _frames()
	var store=main.chats
	var aid:String=store.active_chat_id
	for i in range(100):
		store.add_message("user","A-%03d"%i)
	var bid:String=store.create_chat("B")
	for i in range(100):
		store.add_message("user","B-%03d"%i)
	var cid:String=store.create_chat("C")
	store.add_message("user","C ONLY")
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	await _frames()
	_select(main,aid)
	await _frames(3)
	_select(main,bid)
	await _frames(2)
	_select(main,cid)
	await _frames(12)
	check(_cards(main)==["C ONLY"] and store.active_chat_id==cid,"Interrupted history backfill leaked old messages")
	_select(main,aid)
	var frames:=0
	while _cards(main).size()<100 and frames<180:
		await process_frame
		frames+=1
	await _frames()
	check(_cards(main).size()==100 and _cards(main).front()=="A-000" and _cards(main).back()=="A-099" and _cards(main).all(func(x):return x.begins_with("A-")),"History after repeated switches lost, duplicated or mixed cards")
	main.call("_new_chat")
	main.find_child("WelcomeChatButton",true,false).pressed.emit()
	var path:=ProjectSettings.globalize_path("user://late-failure-fixture.txt")
	var f:=FileAccess.open(path,FileAccess.WRITE)
	f.store_string("НЕ ПЕРЕДАВАТЬ ЭТОТ ТЕКСТ ПРИ СБОЕ")
	f.close()
	await main.call("_ingest_files",PackedStringArray([path]))
	main.input.text="Прочитай файл"
	await main.call("_submit_current")
	await _frames()
	var rows:Array=store.get_active_chat().messages
	check(agent.calls==0 and rows.size()==2 and rows[0].attachments[0].excerpt.is_empty() and rows[1].metadata.response_origin=="attachment_error" and not main.request_busy,"Late file failure forwarded stale content or left busy state")
	if not failed:print("TRENVOQ_RESILIENCE_REGRESSION_OK")
	quit(1 if failed else 0)
