extends SceneTree
class FaultStore extends ChatStore:
	var fail_next:=false
	var last_write_path:=""
	func _write_history_payload(path:String,payload:String)->Error:
		last_write_path=path
		if fail_next:
			var f:=FileAccess.open(path,FileAccess.WRITE)
			if f!=null:
				f.store_string(payload.left(12));f.close()
			fail_next=false
			return ERR_CANT_CREATE
		return super._write_history_payload(path,payload)
var n:=0
var failed:=0
func _initialize()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	n+=1
	if not ok:failed+=1
	print(("PASS " if ok else "FAIL ")+label)
func readback()->ChatStore:
	var s:=ChatStore.new();s.load_all();return s
func run()->void:
	if FileAccess.file_exists(ChatStore.SAVE_PATH): quit(90);return
	var s:=FaultStore.new();root.add_child(s)
	await process_frame
	var last:=s.active_chat_id
	s.add_message("user","Сохраняем до подтверждения",[],{},last)
	s.save_all()
	var digest:=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	check(s.call("delete_chat","unknown")==false and FileAccess.get_sha256(ChatStore.SAVE_PATH)==digest,"unknown ID not committed")
	s.fail_next=true
	check(s.call("delete_chat",last)==false,"failed last-chat deletion returns failure")
	check(s.active_chat_id==last and s.chats.size()==1 and s.get_chat(last).get("messages",[]).size()==1,"last chat survives failed staging")
	check(FileAccess.get_sha256(ChatStore.SAVE_PATH)==digest,"primary unchanged by partial staged write")
	check(s.last_write_path.contains(".delete-") and not FileAccess.file_exists(s.last_write_path) and not FileAccess.file_exists(ChatStore.SAVE_PATH+".tmp"),"failed deletion staging cannot become ordinary recovery")
	var r:=readback();check(r.active_chat_id==last and r.get_chat(last).get("messages",[]).size()==1,"fresh read retains last chat");r.free()
	# Restore for further baseline cases without pretending failed case succeeded.
	if s.get_chat(last).is_empty():
		last=s.create_chat("Синтетический")
		s.add_message("user","Сохраняем до подтверждения",[],{},last);s.save_all()
	var next_result=s.call("delete_chat",last)
	check(next_result==true and s.chats.size()==1 and s.active_chat_id!=last and s.get_chat(last).is_empty(),"explicit successful last delete creates one replacement")
	r=readback();check(r.active_chat_id==s.active_chat_id and r.chats.size()==1 and r.get_chat(last).is_empty(),"replacement committed on fresh read");r.free()
	var keep:=s.active_chat_id
	var remove:=s.create_chat("Другая запись")
	s.add_message("user","Удаляемая запись",[],{},remove)
	s.save_all()
	s.active_chat_id=keep
	s.add_message("user","Не потерять незаписанное",[],{},keep)
	s.fail_next=true
	check(s.call("delete_chat",remove)==false and not s.get_chat(remove).is_empty(),"pending-write failure blocks deletion")
	check(s.get_chat(keep).get("messages",[]).size()==1 and s.active_chat_id==keep,"pending unrelated message retained in memory")
	if s.get_chat(remove).is_empty():
		remove=s.create_chat("Восстановленный тест");s.active_chat_id=keep
		s.add_message("user","Восстановлено для теста",[],{},remove)
	s.save_all()
	check(s.call("delete_chat",remove)==true and s.active_chat_id==keep and s.get_chat(keep).get("messages",[]).size()==1,"retry removes only selected record")
	r=readback();check(r.get_chat(remove).is_empty() and r.get_chat(keep).get("messages",[]).size()==1,"retry persisted unaffected message");r.free()
	s.queue_free();await process_frame
	print("CHAT_DELETE_HOLDOUT %d/%d"%[n-failed,n]);quit(0 if failed==0 else 1)
