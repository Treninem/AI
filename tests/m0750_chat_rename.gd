extends SceneTree

var n := 0
var failed := 0
func check(ok: bool, label: String) -> void:
	n += 1
	if not ok: failed += 1
	print(("PASS " if ok else "FAIL ") + label)

func _initialize() -> void: run.call_deferred()

func frames(count := 5) -> void:
	for i in count: await process_frame

func stored_title(store: ChatStore, id: String) -> String:
	var p = JSON.parse_string(FileAccess.get_file_as_string(ChatStore.SAVE_PATH))
	if p is Dictionary:
		for c in p.get("chats", []):
			if c.get("id") == id: return str(c.get("title", ""))
	return ""

func run() -> void:
	if FileAccess.file_exists(ChatStore.SAVE_PATH): quit(90); return
	root.get_node("AuroraUpdate").set_auto_check(false)
	var m := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(m)
	await frames(12)
	var s: ChatStore = m.get("chats")
	var id := s.create_chat("Исходный")
	s.add_message("user", "Сообщение", [], {}, id)
	m.call("_render_active_chat")
	var field: TextEdit = m.get("input")
	field.text = "Черновик"
	await frames()
	var title: Label = m.get("active_title")
	await m.call("_open_rename_chat", id, "Исходный")
	(_edit(m)).text = "  Новое имя  "
	_save(m)
	await frames()
	check(s.get_chat(id).title == "Новое имя" and stored_title(s,id)=="Новое имя" and title.text=="Новое имя", "ordinary rename persisted and rendered")
	check(field.text=="Черновик" and s.get_chat(id).messages.size()==1,"draft and message preserved")
	var unchanged:=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	await m.call("_open_rename_chat", id, "Новое имя")
	_save(m)
	check(FileAccess.get_sha256(ChatStore.SAVE_PATH)==unchanged,"unchanged title no rewrite")
	await m.call("_open_rename_chat", id, "Новое имя")
	(_edit(m)).text="Отмена"
	var old_save := m.get("_chat_edit_panel").find_child("ChatEditSave",true,false) as Button
	_cancel(m)
	check(str(m.get("rename_target_id")).is_empty(),"cancel retires target")
	old_save.pressed.emit()
	check(s.get_chat(id).title=="Новое имя", "late confirmation after cancel ignored")
	# Re-establish known state for independent later scenarios even on baseline.
	s.rename_chat(id,"Новое имя"); m.call("_render_active_chat")
	await m.call("_open_rename_chat", id, "Новое имя")
	(_edit(m)).text="   "
	_save(m)
	check(str(m.get("rename_target_id")).is_empty() and s.get_chat(id).title=="Новое имя","empty confirmation retires target")
	await m.call("_open_rename_chat", id, "Новое имя")
	(_edit(m)).text="Поздний ответ"
	m.set("request_busy",true)
	_save(m)
	check(s.get_chat(id).title=="Новое имя" and str(m.get("rename_target_id")).is_empty(),"in-flight request prevents stale confirmation")
	m.set("request_busy",false)
	s.rename_chat(id,"Новое имя"); m.call("_render_active_chat")
	await m.call("_open_rename_chat", id, "Новое имя")
	(_edit(m)).text="Поздний файл"
	m.set("file_processing_busy",true)
	_save(m)
	check(s.get_chat(id).title=="Новое имя", "file processing prevents stale confirmation")
	m.set("file_processing_busy",false)
	s.rename_chat(id,"Новое имя"); m.call("_render_active_chat")
	var old_limit := OwnerResourcePolicy.value("chat_title_chars")
	OwnerResourcePolicy._cached.chat_title_chars=100
	await m.call("_open_rename_chat", id, "Новое имя")
	(_edit(m)).text="Длинное название"
	OwnerResourcePolicy._cached.chat_title_chars=7
	_save(m)
	check(s.get_chat(id).title=="Длинное" and title.text=="Длинное" and stored_title(s,id)=="Длинное","live title uses persisted normalization")
	OwnerResourcePolicy._cached.chat_title_chars=old_limit
	s.rename_chat(id,"До сбоя"); m.call("_render_active_chat")
	await frames()
	var f:=FileAccess.open(ChatStore.SAVE_PATH,FileAccess.READ_WRITE)
	f.seek_end(); f.store_string("\n "); f.flush(); f.close()
	var changed:=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	await m.call("_open_rename_chat", id, "До сбоя")
	(_edit(m)).text="Не записано"
	_save(m)
	check(s.get_chat(id).title=="До сбоя" and title.text=="До сбоя","write conflict cannot paint uncommitted title")
	check(stored_title(s,id)=="До сбоя" and FileAccess.get_sha256(ChatStore.SAVE_PATH)==changed,"external primary revision untouched")
	check(not s.storage_error.is_empty() and field.text=="Черновик", "write error visible, draft preserved")
	m.queue_free(); await frames()
	print("CHAT_RENAME %d/%d" % [n-failed,n])
	quit(0 if failed==0 else 1)

func _edit(m: Node) -> LineEdit:
	return m.get("_chat_edit_panel").find_child("RenameChatInput",true,false) as LineEdit

func _save(m: Node) -> void:
	m.get("_chat_edit_panel").find_child("ChatEditSave",true,false).pressed.emit()

func _cancel(m: Node) -> void:
	m.get("_chat_edit_panel").find_child("ChatEditCancel",true,false).pressed.emit()
