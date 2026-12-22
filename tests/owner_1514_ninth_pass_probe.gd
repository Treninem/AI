extends SceneTree
const STORE=preload("res://scripts/chat_store.gd")
var failed := false
func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _initialize()->void: _run.call_deferred()
func _write(path:String,content:String)->void:
	var f:=FileAccess.open(path,FileAccess.WRITE)
	f.store_string(content)
	f.close()

func _run()->void:
	if FileAccess.file_exists(STORE.SAVE_PATH) or FileAccess.file_exists(STORE.SAVE_PATH+".tmp"):
		push_error("Fresh disposable profile required")
		quit(2)
		return
	var store:=STORE.new()
	seed(159)
	var seen:Dictionary={}
	var duplicates:=0
	for i in range(300):
		var id:=store.create_chat("Тест %d"%i)
		if seen.has(id): duplicates+=1
		seen[id]=true
	check(duplicates==0 and seen.size()==300,"Generated duplicate chat IDs")
	var custom:=store.create_chat()
	store.rename_chat(custom,"Мой заголовок")
	store.add_message("user","Первый вопрос")
	check(store.get_chat(custom).title=="Мой заголовок","First message overwrote owner title")
	store.save_all()
	var old:=FileAccess.get_file_as_string(STORE.SAVE_PATH)
	store.free()
	# Syntactically valid JSON with wrong nested types.
	var malformed := JSON.stringify({"active_chat_id":"fixture","chats":[{"id":"fixture","title":"Повреждённый чат","messages":[{"id":"m","role":"user","content":"Текст","attachments":"invalid","metadata":"invalid","feedback":87}]}]})
	_write(STORE.SAVE_PATH,malformed)
	var damaged:=STORE.new()
	damaged.load_all()
	check(damaged.chats.is_empty() and not damaged.storage_error.is_empty(),"Malformed nested history was silently admitted")
	damaged.save_all()
	check(FileAccess.get_file_as_string(STORE.SAVE_PATH)==malformed,"Malformed original overwritten")
	damaged.free()
	_write(STORE.SAVE_PATH,"broken")
	var recovery:=STORE.new()
	recovery.load_all()
	_write(STORE.SAVE_PATH,old)
	recovery.load_all()
	recovery.create_chat("Добавлено после восстановления")
	recovery.save_all()
	check(recovery.storage_error.is_empty() and FileAccess.get_file_as_string(STORE.SAVE_PATH).contains("Добавлено после восстановления"),"Valid recovered history remained read-only")
	recovery.free()
	var duplicate_history:=JSON.stringify({"active_chat_id":"legacy","chats":[{"id":"legacy","title":"Первый","messages":[{"role":"user","content":"первый сохранён"}]},{"id":"legacy","title":"Второй","messages":[{"role":"user","content":"второй сохранён"}]}]})
	_write(STORE.SAVE_PATH,duplicate_history)
	var migrated:=STORE.new()
	migrated.load_all()
	check(migrated.chats.size()==2 and migrated.chats[0].id!=migrated.chats[1].id and migrated.chats[0].messages[0].content=="первый сохранён" and migrated.chats[1].messages[0].content=="второй сохранён" and migrated.active_chat_id=="legacy","Legacy colliding chat identity repair lost data")
	migrated.save_all()
	migrated.free()
	var committed := FileAccess.get_file_as_string(STORE.SAVE_PATH)
	_write(STORE.SAVE_PATH,"ПОВРЕЖДЁННЫЙ, НО ВОЗМОЖНО ВОССТАНАВЛИВАЕМЫЙ ТЕКСТ")
	_write(STORE.SAVE_PATH+".tmp",committed)
	var fallback:=STORE.new()
	fallback.load_all()
	var preserved:=false
	var folder:=ProjectSettings.globalize_path("user://")
	for filename in DirAccess.get_files_at(folder):
		if filename.begins_with("aurorafox_chats.json.corrupt-") and FileAccess.get_file_as_string(folder.path_join(filename)).begins_with("ПОВРЕЖДЁННЫЙ"):
			preserved=true
	check(preserved and fallback.chats.size()==2 and FileAccess.get_file_as_string(STORE.SAVE_PATH)==committed,"Temporary-file recovery did not preserve unreadable primary")
	fallback.free()
	if not failed: print("TRENVOQ_NINTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
