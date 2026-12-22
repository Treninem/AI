extends SceneTree
const Layout=preload("res://scripts/trenvoq_desktop_layout.gd")
var failed := false
func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _initialize()->void: _run.call_deferred()
func _frames(n: int=8)->void:
	for i in range(n): await process_frame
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
	var store=main.chats
	var first:String=store.active_chat_id
	store.add_message("user","Ёж и яблоко")
	var second:String=store.create_chat("Папка отдельно")
	store.add_message("user","Другая информация")
	store.set_chat_folder(second,"Инструменты")
	store.add_message("assistant","Новый ответ в первоначальном чате",[],{},first)
	main.call("_refresh_chat_list")
	await _frames()
	check(store.chats[0].id==first,"New activity did not reorder history")
	check(store.search("Инструменты").size()==1 and store.search("Инструменты")[0].id==second,"Folder not searchable")
	check(store.search("еж").size()==1 and store.search("еж")[0].id==first,"Russian е/ё inconsistent in history search")
	# Collapse a folder that is listed before the unfiled visible chat.
	var heading:=main.find_child("ChatFolderHeading",true,false) as Button
	heading.pressed.emit()
	await _frames()
	root.size=Vector2i(560,460)
	root.content_scale_size=root.size
	main.call("_on_viewport_resized")
	await _frames()
	var sidebar:=main.find_child("Sidebar",true,false) as Control
	if sidebar.visible: Layout.toggle_sidebar(main,sidebar)
	var rail:=main.find_child("SidebarIconHistory",true,false) as Button
	rail.pressed.emit()
	await _frames()
	var focus:=root.gui_get_focus_owner()
	check(focus!=null and focus.name=="ChatSelectButton" and sidebar.visible,"History focus did not reach visible conversation")
	if not failed: print("TRENVOQ_ELEVENTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
