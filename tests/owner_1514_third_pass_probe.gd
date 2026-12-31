extends SceneTree

var failed := false

func check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)

func _initialize() -> void:
	_run.call_deferred()

func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame

func _row(main: Node,id: String) -> Node:
	for n in main.chat_list.find_children("*","HBoxContainer",true,false):
		if not n.is_queued_for_deletion() and n.get_meta(&"chat_id","")==id:
			return n
	return null

func _visible_rows(main: Node) -> int:
	var total := 0
	for n in main.chat_list.find_children("*","HBoxContainer",true,false):
		if not n.is_queued_for_deletion() and n.has_meta(&"chat_id"):
			total+=1
	return total

func _open_menu(main: Node,menu_name: String,text: String) -> PopupMenu:
	var mb := main.find_child(menu_name,true,false) as MenuButton
	if mb == null: return null
	var menu := mb.get_popup()
	for i in range(menu.item_count):
		if menu.get_item_text(i)==text:
			menu.id_pressed.emit(menu.get_item_id(i))
			return menu
	return null

func _run() -> void:
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1100,680)
	root.content_scale_size=root.size
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Use a fresh isolated profile")
		quit(2)
		return
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	var store = main.chats
	var first: String=store.active_chat_id
	store.add_message("user","target one")
	for i in range(30):
		store.add_message("assistant","Длинный ответ номер %d. "%i + "Проверка прокрутки. ".repeat(22))
	var second: String=store.create_chat("unrelated")
	store.add_message("user","unrelated")
	store.active_chat_id=first
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	await _frames(20)
	var search := main.find_child("ChatSearch",true,false) as LineEdit
	search.text="target"
	search.text_changed.emit(search.text)
	await _frames()
	check(_visible_rows(main)==1,"Search fixture did not narrow correctly")
	_row(main,first).get_node("ChatRowMenu").get_popup().id_pressed.emit(1)
	await _frames()
	main.get("_chat_edit_panel").find_child("RenameChatInput",true,false).text="target renamed"
	main.get("_chat_edit_panel").find_child("ChatEditSave",true,false).pressed.emit()
	await _frames()
	check(_visible_rows(main)==1 and search.text=="target","Rename lost active history filter")
	search.text=""
	search.text_changed.emit("")
	await _frames()
	main.message_scroll.scroll_vertical=250
	await _frames()
	var before: int=main.message_scroll.scroll_vertical
	_row(main,second).get_node("ChatRowMenu").get_popup().id_pressed.emit(1)
	await _frames()
	main.get("_chat_edit_panel").find_child("RenameChatInput",true,false).text="another"
	main.get("_chat_edit_panel").find_child("ChatEditSave",true,false).pressed.emit()
	await _frames()
	check(before==250 and main.message_scroll.scroll_vertical==before,"Renaming another chat moved current scroll")
	root.size=Vector2i(560,460)
	root.content_scale_size=root.size
	main.call("_on_viewport_resized")
	await _frames()
	if _open_menu(main,"DesktopHelpMenu","Сочетания клавиш")==null:
		check(false,"Shortcut menu unavailable")
	else:
		await _frames()
		var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
		var dlg := settings.popup
		check(dlg.visible and dlg.size.x<=root.size.x and dlg.size.y<=root.size.y,"Shortcut help exceeds narrow window: %s" % dlg.size)
		var area := dlg.find_child("ShortcutHelpScroll",true,false) as ScrollContainer
		var label := dlg.find_child("ShortcutHelpText",true,false) as Label
		check(area!=null and label!=null and area.get_window()==dlg and area.size.x>=300 and label.size.x<=area.size.x+1 and (label.size.y<=area.size.y+1 or area.get_v_scroll_bar().visible),"Shortcut text inaccessible in compact pane")
		var capture := OS.get_environment("TRENVOQ_1514_THIRD_PASS_CAPTURE")
		if not capture.is_empty() and DisplayServer.get_name() != "headless":
			await create_timer(0.20).timeout
			await RenderingServer.frame_post_draw
			check(root.get_texture().get_image().save_png(capture)==OK,"Unable to capture narrow shortcuts")
		settings._close_settings()
	if not failed: print("TRENVOQ_THIRD_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
