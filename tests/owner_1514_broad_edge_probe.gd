extends SceneTree
class CaptureAgent extends AgentCore:
	var tasks: Array[String]=[]
	var contexts: Array=[]
	func run_task(task: String, conversation_context: Array = [], _execution_guard: Callable = Callable()) -> String:
		tasks.append(task)
		contexts.append(conversation_context.duplicate(true))
		return "Синтетический ответ"
	func run_task_scoped(task: String, conversation_context: Array, _execution_guard: Callable, _stop_check: Callable, _ordinary_chat := false) -> String:
		tasks.append(task)
		contexts.append(conversation_context.duplicate(true))
		return "Синтетический ответ"
class OfflineWeb extends PublicWebManager:
	func process_user_message_tracked(_text:String,_on_destination:Callable)->Dictionary:
		return {"handled":false}
class CaptureWork extends AuroraWorkManager:
	var captured: Array[String]=[]
	var captured_quote: Array[String]=[]
	func _infer_inline_text(_ai: AIClient, prompt: String) -> Dictionary:
		captured.append(prompt)
		captured_quote.append(_inline_inference_quote)
		return {"ok": true, "content":"Тестовый результат"}
var failed := false
func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _initialize()->void: _run.call_deferred()
func _frames(n:int=10)->void:
	for i in range(n):await process_frame
func _write(path:String, text:String)->void:
	var f:=FileAccess.open(path,FileAccess.WRITE)
	f.store_string(text)
	f.close()
func _run()->void:
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main=load("res://main.tscn").instantiate()
	var old = main.agent
	var agent=CaptureAgent.new()
	main.agent=agent
	old.free()
	old=main.public_web
	main.public_web=OfflineWeb.new()
	old.free()
	old=main.get_node("WorkManager")
	main.remove_child(old)
	old.free()
	var work:=CaptureWork.new()
	work.name="WorkManager"
	main.add_child(work)
	root.add_child(main)
	await _frames()
	main.call("_set_desktop_reply","ЦИТАТА ДЛЯ ЧЕРНОВИКА")
	main.submit_voice_text("Синтетическая голосовая реплика")
	await _frames()
	check(agent.tasks.is_empty() and main._desktop_reply_quote=="ЦИТАТА ДЛЯ ЧЕРНОВИКА" and main.chats.get_active_chat().messages.is_empty(),"Voice dispatched unfinished quote")
	main.call("_clear_desktop_reply")
	main.call("_new_chat")
	main.find_child("WelcomeWorkButton",true,false).pressed.emit()
	var folder:=ProjectSettings.globalize_path("user://broad-work-fixture")
	DirAccess.make_dir_recursive_absolute(folder)
	main.call("_set_inline_work_folder",main.chats.active_chat_id,folder)
	main.get_node("AutonomySettings").set_master_enabled(true)
	main.input.text="Проанализируй цитату"
	main.call("_set_desktop_reply","ЦИТАТА ДЛЯ РАБОТЫ")
	await main.call("_submit_current")
	await _frames()
	check(work.captured.size()==1 and work.captured.back()=="Проанализируй цитату" and work.captured_quote.back()=="ЦИТАТА ДЛЯ РАБОТЫ" and main._desktop_reply_quote.is_empty() and main.chats.get_active_chat().messages[0].metadata.reply_quote=="ЦИТАТА ДЛЯ РАБОТЫ","Work lost or misrouted quote")
	main.call("_clear_desktop_reply")
	main.call("_new_chat")
	main.find_child("WelcomeChatButton",true,false).pressed.emit()
	var fixture:=ProjectSettings.globalize_path("user://stale.txt")
	_write(fixture,"СТАРЫЙ_ТЕКСТ_ДО_УДАЛЕНИЯ")
	await main.call("_ingest_files",PackedStringArray([fixture]))
	DirAccess.remove_absolute(fixture)
	main.input.text="Посмотри прикреплённый файл"
	await main.call("_submit_current")
	await _frames()
	check(agent.tasks.is_empty() and main.input.text=="Посмотри прикреплённый файл" and main.pending_attachments.size()==1 and main.status.tooltip_text.contains("Файл недоступен"),"Deleted attachment was submitted or draft lost")
	main.pending_attachments.clear()
	main.input.clear()
	main.call("_new_chat")
	main.find_child("WelcomeChatButton",true,false).pressed.emit()
	_write(fixture,"СТАРАЯ_ВЕРСИЯ")
	await main.call("_ingest_files",PackedStringArray([fixture]))
	_write(fixture,"НОВАЯ_ВЕРСИЯ")
	main.input.text="Посмотри прикреплённый файл"
	await main.call("_submit_current")
	await _frames()
	var user:Dictionary=main.chats.get_active_chat().messages[0]
	check(user.attachments[0].excerpt=="НОВАЯ_ВЕРСИЯ" and agent.tasks.back().contains("НОВАЯ_ВЕРСИЯ"),"History and analyzed attachment versions disagree")
	if not failed: print("TRENVOQ_BROAD_EDGE_REGRESSION_OK")
	quit(1 if failed else 0)
