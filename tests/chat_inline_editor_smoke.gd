extends SceneTree

var checks := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(12): await process_frame
func menu(main: Node, id: String, action: int) -> bool:
	for node in main.find_children("ChatRowMenu","MenuButton",true,false):
		if not node.is_queued_for_deletion() and node.is_visible_in_tree() and str(node.get_parent().get_meta("chat_id","")) == id:
			node.get_popup().id_pressed.emit(action)
			return true
	return false
func panel(main: Node) -> PanelContainer:
	return main.get("_chat_edit_panel") as PanelContainer
func field(main: Node, key := "RenameChatInput") -> LineEdit:
	return panel(main).find_child(key,true,false) as LineEdit
func button(main: Node, key := "ChatEditSave") -> Button:
	return panel(main).find_child(key,true,false) as Button
func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED" or FileAccess.file_exists(ChatStore.SAVE_PATH):
		quit(90)
		return
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var requested := Vector2i(1280,900)
	if OS.get_environment("TQ_NARROW") == "1": requested=Vector2i(1050,620)
	if OS.get_environment("TQ_NARROW") == "2": requested=Vector2i(560,460)
	root.size=requested
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	root.size=requested
	root.content_scale_size=requested
	main.call("_on_viewport_resized")
	await settle()
	var sidebar := main.find_child("Sidebar",true,false) as Control
	if not sidebar.visible:
		(main.find_child("DesktopSidebarToggle",true,false) as Button).pressed.emit()
		await settle()
	check(root.size==requested and sidebar.is_visible_in_tree(),"Exact measured viewport and open history")
	var store: ChatStore = main.chats
	for i in range(60): store.create_chat("Цель архив %02d"%i)
	var other := store.create_chat("Цель")
	store.add_message("user","Сохранённое сообщение",[],{},other)
	var chosen := store.create_chat("Активный")
	for i in range(16): store.add_message("assistant","Ответ %d "%i+"Длинный текст ".repeat(24),[],{},chosen)
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	main.input.text="Сохранить черновик"
	await settle()
	var search := main.find_child("ChatSearch",true,false) as LineEdit
	search.text="Цель"
	search.text_changed.emit(search.text)
	await settle()
	main.message_scroll.scroll_vertical=250
	await settle()
	var message_y: int=main.message_scroll.scroll_vertical
	var history:=main.find_child("ChatHistoryScroll",true,false) as ScrollContainer
	history.scroll_vertical=80
	await settle()
	var history_y:=history.scroll_vertical
	var windows := root.find_children("*","Window",true,false)
	var native := DisplayServer.get_window_list()
	check(menu(main,other,1) and panel(main)!=null,"Actual menu rename action")
	if panel(main)==null: quit(91);return
	await settle()
	var save:=button(main)
	var cancel:=button(main,"ChatEditCancel")
	var card:=panel(main)
	check(card.get_window()==root and card.is_visible_in_tree() and sidebar.is_ancestor_of(card),"Editor is inline in original sidebar")
	check(card.get_global_rect().encloses(save.get_global_rect()) and card.get_global_rect().encloses(cancel.get_global_rect()) and root.get_visible_rect().encloses(card.get_global_rect()),"Both actions visible and within screen")
	check(field(main).has_focus() and field(main).text=="Цель","Correct target and focused input")
	check(not main.can_auto_apply_update(),"Draft editor blocks automatic update")
	var current_native:=DisplayServer.get_window_list()
	check(current_native==native and root.find_children("*","Window",true,false).size()==windows.size(),"No new window")
	field(main).text="Цель переименована"
	save.pressed.emit()
	await settle()
	check(store.get_chat(other).title=="Цель переименована" and store.active_chat_id==chosen and main.active_title.text=="Активный","Rename exact inactive target")
	check(main.input.text=="Сохранить черновик" and main.message_scroll.scroll_vertical==message_y and search.text=="Цель","Message scroll, draft, filter preserved")
	check(history_y>0 and history.scroll_vertical==history_y,"History scroll preserved after refresh: %d → %d"%[history_y,history.scroll_vertical])
	check(panel(main)==null and store.get_chat(other).messages.size()==1,"Editor closed, message retained")
	check(menu(main,other,3) and panel(main)!=null,"Actual folder menu")
	if panel(main)==null: quit(92);return
	field(main,"ChatFolderName").text="Папка"
	button(main).pressed.emit()
	await settle()
	check(store.get_chat(other).folder=="Папка" and store.active_chat_id==chosen,"Folder persisted, target exact")
	check(menu(main,other,3),"Open existing folder")
	var stale:=button(main)
	field(main,"ChatFolderName").text="Старое действие"
	button(main,"ChatEditCancel").pressed.emit()
	check(menu(main,other,1),"Open a fresh distinct stage")
	field(main).text="Не сохранять"
	stale.pressed.emit()
	check(store.get_chat(other).folder=="Папка" and store.get_chat(other).title=="Цель переименована" and panel(main)!=null,"Old callbacks cannot commit new stage")
	button(main,"ChatEditCancel").pressed.emit()
	await settle()
	check(menu(main,other,3),"Folder reopens")
	store.set_chat_folder(other,"Изменено извне")
	field(main,"ChatFolderName").text="Перезаписать"
	button(main).pressed.emit()
	await settle()
	check(store.get_chat(other).folder=="Изменено извне","Stale snapshot rejected")
	main.call("_refresh_chat_list")
	await settle()
	check(menu(main,other,3),"Open updated folder")
	field(main,"ChatFolderName").text=""
	button(main).pressed.emit()
	await settle()
	check(not store.get_chat(other).has("folder") and store.get_chat(other).messages.size()==1,"Blank folder returns to recent, retains chat")
	check(menu(main,other,1),"Open editor for search cancellation")
	var late:=button(main)
	search.text="Активный"
	search.text_changed.emit(search.text)
	late.pressed.emit()
	await settle()
	check(panel(main)==null and store.get_chat(other).title=="Цель переименована","Search change cancels pending action")
	search.text="Цель"
	search.text_changed.emit(search.text)
	await settle()
	check(menu(main,other,1),"Open editor for sidebar collapse")
	var late2:=button(main)
	(main.find_child("DesktopSidebarToggle",true,false) as Button).pressed.emit()
	late2.pressed.emit()
	await settle()
	check(panel(main)==null and store.get_chat(other).title=="Цель переименована","Collapse retires pending action")
	# Reopen the sidebar, then verify Enter, Escape, settings navigation
	(main.find_child("DesktopSidebarToggle",true,false) as Button).pressed.emit()
	await settle()
	check(menu(main,other,1),"Open editor for keyboard cancellation")
	var esc:=InputEventKey.new()
	esc.keycode=KEY_ESCAPE
	esc.pressed=true
	field(main).gui_input.emit(esc)
	await settle()
	check(panel(main)==null and store.get_chat(other).title=="Цель переименована","Escape cancels")
	check(menu(main,other,3),"Open editor for Enter")
	field(main,"ChatFolderName").text="Папка"
	field(main,"ChatFolderName").text_submitted.emit("Папка")
	await settle()
	check(store.get_chat(other).folder=="Папка" and panel(main)==null,"Enter saves exactly once")
	check(menu(main,other,3),"Open editor for settings navigation")
	var late3:=button(main)
	main.call("_show_tools_info")
	late3.pressed.emit()
	await settle()
	check(panel(main)==null and store.get_chat(other).folder=="Папка","Settings navigation revokes stage")
	var readback:=ChatStore.new()
	readback.load_all()
	check(readback.get_chat(other).title=="Цель переименована" and readback.get_chat(other).folder=="Папка","Independent persisted readback")
	readback.free()
	check(main.input.text=="Сохранить черновик" and store.active_chat_id==chosen,"Draft and selection remain untouched")
	main.queue_free()
	await settle()
	print("CHAT_INLINE_EDITOR %d/%d"%[checks-failures,checks])
	quit(0 if failures==0 else 1)
