extends SceneTree
var failed := false
func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _initialize()->void: _run.call_deferred()
func _frames(n: int=8)->void:
	for i in range(n): await process_frame
func _menu_index(popup:PopupMenu,title:String)->int:
	for i in range(popup.item_count):
		if popup.get_item_text(i)==title:return i
	return -1
func _run()->void:
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1000,650)
	root.content_scale_size=root.size
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main=load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	for i in range(40):
		main.chats.add_message("assistant","Ответ %d. "%i+"Длинный текст для прокрутки. ".repeat(15))
	main.call("_render_active_chat")
	await _frames()
	main.message_scroll.scroll_vertical=250
	await _frames()
	var before:int=main.message_scroll.scroll_vertical
	# Exercise the same redraw path used by feedback accept/cancel.
	main.call("_force_chat_rerender")
	await _frames()
	check(before==250 and abs(main.message_scroll.scroll_vertical-before)<=2,"Feedback redraw moved reading position")
	# Open and close an inert pending-review state; no reviewer or model invoked.
	main.pending_feedback_context={"message_id":"fixture"}
	main.pending_feedback_score=-1
	main.feedback_dialog.show()
	await _frames()
	main.feedback_dialog.close_requested.emit()
	await _frames()
	check(not main.feedback_dialog.visible and main.pending_feedback_context.is_empty() and main.can_auto_apply_update(),"Review close left hidden/pending blocked state")
	# In-progress request flags are synthetic; no request started or sent.
	main.request_busy=true
	var file := (main.find_child("DesktopFileMenu",true,false) as MenuButton).get_popup()
	file.about_to_popup.emit()
	var new_i:=_menu_index(file,"Новый чат")
	var attach_i:=_menu_index(file,"Прикрепить файлы…")
	var count:int=main.chats.chats.size()
	file.id_pressed.emit(file.get_item_id(new_i))
	await _frames()
	check(file.is_item_disabled(new_i) and file.is_item_disabled(attach_i) and main.chats.chats.size()==count,"Busy actions falsely appeared enabled")
	main.request_busy=false
	file.about_to_popup.emit()
	check(not file.is_item_disabled(new_i) and not file.is_item_disabled(attach_i),"Idle actions stayed disabled")
	if not failed: print("TRENVOQ_TENTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
