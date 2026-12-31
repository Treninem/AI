extends SceneTree
var n:=0
var failed:=0
func _initialize()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	n+=1
	if not ok: failed+=1
	print(("PASS " if ok else "FAIL ")+label)
func frames(count:=6)->void:
	for i in count:await process_frame
func run()->void:
	if FileAccess.file_exists(ChatStore.SAVE_PATH): quit(90);return
	root.get_node("AuroraUpdate").set_auto_check(false)
	var m: Node=(load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(m);await frames(12)
	var s:ChatStore=m.get("chats")
	var other:=s.create_chat("Первый")
	s.add_message("user","Сохранённое сообщение",[],{},other)
	var active:=s.create_chat("Второй")
	m.call("_render_active_chat")
	m.get("input").text="Другой черновик"
	await frames()
	var title:Label=m.get("active_title")
	await m.call("_open_rename_chat",other,"Первый")
	(_edit(m)).text="Уточнённый"
	_save(m)
	check(s.get_chat(other).title=="Уточнённый" and s.active_chat_id==active and title.text=="Второй","inactive rename preserves selected chat")
	check(m.get("input").text=="Другой черновик" and s.get_chat(other).messages.size()==1,"inactive rename preserves both contents")
	var before:=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	check(s.rename_chat("missing","Нет")==false and s.rename_chat(other," \t ")==false and FileAccess.get_sha256(ChatStore.SAVE_PATH)==before,"invalid direct calls are no-op")
	m.set("file_processing_busy",true)
	await m.call("_open_rename_chat",other,"Уточнённый")
	check(m.get("_chat_edit_panel") == null and str(m.get("rename_target_id")).is_empty(),"cannot open during file processing")
	m.set("file_processing_busy",false)
	var tmp:=ProjectSettings.globalize_path(ChatStore.SAVE_PATH+".tmp")
	check(DirAccess.make_dir_absolute(tmp)==OK,"temporary write failure injected")
	await m.call("_open_rename_chat",active,"Второй")
	(_edit(m)).text="Сбой записи"
	_save(m)
	check(s.get_chat(active).title=="Второй" and title.text=="Второй" and not s.storage_error.is_empty(),"failed write restores title and reports error")
	check(FileAccess.get_sha256(ChatStore.SAVE_PATH)==before and m.get("input").text=="Другой черновик","primary and draft unchanged after failed write")
	check(DirAccess.remove_absolute(tmp)==OK,"injected obstruction removed")
	await m.call("_open_rename_chat",active,"Второй")
	(_edit(m)).text="Повтор успешно"
	_save(m)
	check(s.get_chat(active).title=="Повтор успешно" and title.text=="Повтор успешно" and s.storage_error.is_empty(),"explicit retry succeeds")
	var readback:=ChatStore.new();readback.load_all()
	check(readback.get_chat(active).title=="Повтор успешно" and readback.get_chat(other).title=="Уточнённый" and readback.get_chat(other).messages.size()==1,"fresh store confirms both chats")
	readback.free()
	m.queue_free();await frames()
	print("CHAT_RENAME_HOLDOUT %d/%d"%[n-failed,n]);quit(0 if failed==0 else 1)

func _edit(m: Node) -> LineEdit:
	return m.get("_chat_edit_panel").find_child("RenameChatInput",true,false) as LineEdit

func _save(m: Node) -> void:
	m.get("_chat_edit_panel").find_child("ChatEditSave",true,false).pressed.emit()

func _cancel(m: Node) -> void:
	m.get("_chat_edit_panel").find_child("ChatEditCancel",true,false).pressed.emit()
