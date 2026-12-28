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
func open_delete(m:Node,id:String,title:String)->ConfirmationDialog:
	m.call("_confirm_delete_chat",id,"",title)
	return m.find_child("ChatDeleteConfirmation",false,false) as ConfirmationDialog
func run()->void:
	if FileAccess.file_exists(ChatStore.SAVE_PATH): quit(90);return
	root.get_node("AuroraUpdate").set_auto_check(false)
	var m:Node=(load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(m);await frames(12)
	var s:ChatStore=m.get("chats")
	var first:=s.create_chat("Первый")
	s.add_message("user","Первое сообщение",[],{},first)
	var active:=s.create_chat("Второй")
	s.add_message("user","Второе сообщение",[],{},active)
	m.call("_render_active_chat")
	m.get("input").text="Черновик второго"
	var drafts:Dictionary=m.get("_chat_drafts")
	drafts[first]={"text":"Черновик первого","attachments":[]}
	await frames()
	var before:=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	var d:=open_delete(m,first,"Первый")
	check(d!=null and d.dialog_text.contains("Первый"),"confirmation names intended chat")
	d.canceled.emit()
	d.confirmed.emit()
	check(not s.get_chat(first).is_empty() and drafts.has(first),"cancel fences same-frame late confirmation")
	await frames()
	# Restore a new synthetic target if old code lost the canceled chat.
	if s.get_chat(first).is_empty():
		first=s.create_chat("Первый")
		s.add_message("user","Первое сообщение",[],{},first)
		s.active_chat_id=active;s.queue_save()
		drafts[first]={"text":"Черновик первого","attachments":[]}
	await frames()
	d=open_delete(m,first,"Первый");m.set("request_busy",true)
	d.confirmed.emit()
	check(not s.get_chat(first).is_empty() and drafts.has(first),"request busy blocks confirmed delete")
	m.set("request_busy",false);await frames()
	d=open_delete(m,first,"Первый");m.set("file_processing_busy",true)
	d.confirmed.emit()
	check(not s.get_chat(first).is_empty() and drafts.has(first),"file busy blocks confirmed delete")
	m.set("file_processing_busy",false);await frames()
	d=open_delete(m,first,"Первый")
	s.rename_chat(first,"Переименованный")
	d.confirmed.emit()
	check(not s.get_chat(first).is_empty() and drafts.has(first),"changed title invalidates stale confirmation")
	await frames()
	if s.get_chat(first).is_empty():
		first=s.create_chat("Переименованный")
		s.add_message("user","Первое сообщение",[],{},first)
		s.active_chat_id=active;s.queue_save()
		drafts[first]={"text":"Черновик первого","attachments":[]}
	await frames()
	before=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	d=open_delete(m,first,"Переименованный")
	d.confirmed.emit();await frames()
	check(s.get_chat(first).is_empty() and not drafts.has(first),"explicit inactive delete succeeds")
	check(s.active_chat_id==active and m.get("input").text=="Черновик второго","inactive delete preserves active draft")
	var persisted:=ChatStore.new();persisted.load_all()
	check(persisted.get_chat(first).is_empty() and persisted.get_chat(active).messages.size()==1,"fresh primary only removed intended chat")
	persisted.free()
	# Inject a real conflicting primary revision, then try active deletion.
	var source:=FileAccess.open(ChatStore.SAVE_PATH,FileAccess.READ_WRITE)
	source.seek_end();source.store_string("\n ");source.flush();source.close()
	before=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	d=open_delete(m,active,"Второй");d.confirmed.emit();await frames()
	check(s.active_chat_id==active and not s.get_chat(active).is_empty(),"failed commit retains active chat")
	check(m.get("input").text=="Черновик второго","failed commit preserves visible draft")
	check(before==FileAccess.get_sha256(ChatStore.SAVE_PATH),"conflicting primary untouched")
	check(not s.storage_error.is_empty(),"failure is reported")
	persisted=ChatStore.new();persisted.load_all()
	check(persisted.get_chat(active).messages.size()==1,"fresh primary retains original message")
	persisted.free();m.queue_free();await frames()
	print("CHAT_DELETE %d/%d"%[n-failed,n]);quit(0 if failed==0 else 1)
