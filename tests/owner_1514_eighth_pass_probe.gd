extends SceneTree
var failed := false
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func _initialize() -> void: _run.call_deferred()
func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame
func _row(main: Node,id: String) -> Node:
	for n in main.chat_list.find_children("*","HBoxContainer",true,false):
		if not n.is_queued_for_deletion() and n.get_meta(&"chat_id","")==id:return n
	return null
func _count_cards(main: Node) -> int:
	var count:=0
	for n in main.message_list.get_children():
		if not n.is_queued_for_deletion() and n.get_node_or_null("MessageCard")!=null: count+=1
	return count
func _run() -> void:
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
	var store=main.chats
	var long_id:String=store.active_chat_id
	for i in range(250):
		store.add_message("assistant" if i%2 else "user","История %d. "%i+"Проверка прокрутки и длинных переписок. ".repeat(12))
	var short_id:String=store.create_chat("Короткий")
	store.add_message("user","Короткий чат")
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	await _frames()
	var start:=Time.get_ticks_msec()
	_row(main,long_id).get_node("ChatSelectButton").pressed.emit()
	var elapsed:=Time.get_ticks_msec()-start
	print("EIGHTH_SWITCH synchronous_ms=",elapsed," rendered_immediately=",_count_cards(main))
	check(_count_cards(main)==8,"Chat switch eagerly rendered full transcript")
	var frames:=0
	while _count_cards(main)<250 and frames<240:
		await process_frame
		frames+=1
	await _frames(5)
	check(_count_cards(main)==250,"Lazy switch lost history cards")
	print("EIGHTH_SWITCH complete_frames=",frames)
	main.message_scroll.scroll_vertical=250
	await _frames()
	var before:int=main.message_scroll.scroll_vertical
	store.add_message("assistant","Новый ответ поступил во время чтения старых сообщений")
	main.call("_render_active_chat")
	await _frames()
	check(before==250 and abs(main.message_scroll.scroll_vertical-before)<=2,"New response yanked a scrolled reader to bottom")
	# Real registered title-menu zoom actions at minimum physical dimensions.
	_row(main,short_id).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	root.size=Vector2i(560,460)
	root.content_scale_size=Vector2i.ZERO
	main.call("_on_viewport_resized")
	await _frames()
	var menu := (main.find_child("DesktopViewMenu",true,false) as MenuButton).get_popup()
	for i in range(menu.item_count):
		if menu.get_item_text(i)=="Увеличить":
			for n in range(4): menu.id_pressed.emit(menu.get_item_id(i))
			break
	await _frames()
	var viewport: Rect2=main.get_viewport_rect()
	var send := main.find_child("ComposerActionButton",true,false) as Control
	check(viewport.encloses(main.input.get_global_rect()) and viewport.encloses(send.get_global_rect()),"Zoom hid composer or send")
	var capture := OS.get_environment("TRENVOQ_1514_EIGHTH_PASS_CAPTURE")
	if not capture.is_empty() and DisplayServer.get_name()!="headless":
		await create_timer(0.20).timeout
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(capture)==OK,"Zoom screenshot unavailable")
	# Registered keyboard action, no actual sending.
	var before_count:int=store.chats.size()
	var key:=InputEventKey.new()
	key.keycode=KEY_N
	key.ctrl_pressed=true
	key.pressed=true
	main.input.grab_focus()
	root.push_input(key)
	await _frames()
	check(store.chats.size()==before_count+1,"Ctrl+N no longer creates new chat")
	if not failed: print("TRENVOQ_EIGHTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
