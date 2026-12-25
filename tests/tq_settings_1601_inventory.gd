extends SceneTree

var output: FileAccess
var errors: Array[String] = []
var counts := {}

func _initialize() -> void:
	_run.call_deferred()

func _write(row: Dictionary) -> void:
	output.store_line(JSON.stringify(row))

func _expect(ok: bool, message: String) -> void:
	if not ok:
		errors.append(message)
		_write({"kind": "failure", "message": message})

func _settle(frames := 5) -> void:
	for _i in range(frames):
		await process_frame

func _record_node(node: Node, context: Dictionary) -> void:
	if node is Control:
		var c := node as Control
		var row := context.duplicate()
		row["kind"] = "control"
		row["path"] = str(c.get_path())
		row["node_name"] = str(c.name)
		row["class"] = c.get_class()
		row["visible"] = c.visible
		row["visible_tree"] = c.is_visible_in_tree()
		row["rect"] = [c.get_global_rect().position.x,c.get_global_rect().position.y,c.get_global_rect().size.x,c.get_global_rect().size.y]
		row["min"] = [c.get_combined_minimum_size().x,c.get_combined_minimum_size().y]
		row["tooltip"] = c.tooltip_text
		row["mouse_filter"] = c.mouse_filter
		row["focus_mode"] = c.focus_mode
		if c is Label or c is RichTextLabel or c is Button:
			row["text"] = str(c.get("text"))
		if c is BaseButton:
			row["disabled"] = c.disabled
			row["pressed"] = c.button_pressed
		if c is Button:
			row["icon"] = c.icon.resource_path if c.icon != null else ""
			row["icon_size"] = str(c.icon.get_size()) if c.icon != null else ""
		if c is TextureRect:
			row["texture"] = c.texture.resource_path if c.texture != null else ""
		if c is LineEdit or c is TextEdit:
			row["placeholder"] = c.placeholder_text
			row["editable"] = c.editable
		if c is Range:
			row["range"] = [c.min_value,c.max_value,c.step,c.value]
		if c is OptionButton:
			var items := []
			for i in range(c.item_count):
				items.append({"text":c.get_item_text(i),"disabled":c.is_item_disabled(i)})
			row["items"] = items
			row["selected"] = c.selected
		if c is ScrollContainer:
			row["scroll"] = [c.scroll_horizontal,c.scroll_vertical]
			row["h_scroll_max"] = c.get_h_scroll_bar().max_value
			row["h_scroll_page"] = c.get_h_scroll_bar().page
			row["v_scroll_max"] = c.get_v_scroll_bar().max_value
			row["v_scroll_page"] = c.get_v_scroll_bar().page
		if c.has_meta(&"owner_resource_key"):
			row["resource_key"] = str(c.get_meta(&"owner_resource_key"))
		_write(row)
		counts["control_rows"] = int(counts.get("control_rows",0))+1
	if node is Window:
		var w := node as Window
		var row := context.duplicate()
		row.merge({"kind":"window","path":str(w.get_path()),"class":w.get_class(),"title":w.title,"visible":w.visible,"position":str(w.position),"size":str(w.size),"force_native":w.force_native,"borderless":w.borderless})
		if w is FileDialog:
			row["native_dialog"] = w.use_native_dialog
			row["file_mode"] = w.file_mode
			row["filters"] = Array(w.filters)
		_write(row)
	for child in node.get_children():
		_record_node(child,context)

func _snapshot(settings: AuroraSettingsOverlay, width: Vector2i, label: String, subtree: Node) -> void:
	var p := settings.popup
	var context := {"request":str(width),"root_size":str(root.size),"root_visible":str(root.get_visible_rect()),"popup_size":str(p.size),"popup_pos":str(p.position),"selected_tab":settings.page_stack.current_tab,"stage":label}
	_write({"kind":"snapshot","context":context})
	_record_node(subtree,context)

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	output = FileAccess.open(OS.get_environment("TQ_SETTINGS_INVENTORY_OUT"),FileAccess.WRITE)
	if output == null:
		quit(91)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1440,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await create_timer(1.0).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var account := main.find_child("DesktopAccountButton",true,false) as Button
	var menu := main.find_child("DesktopAccountMenu",true,false) as MenuButton
	_expect(account != null and menu != null,"production account menu absent")
	if account == null or menu == null:
		quit(92)
		return
	var chat := main.get("chats") as ChatStore
	var chat_id := chat.create_chat("Синтетический аудит настроек")
	var draft := main.get("input") as TextEdit
	draft.text = "Синтетический черновик"
	for width in [Vector2i(560,460),Vector2i(960,620),Vector2i(1440,900)]:
		root.size = width
		if OS.get_environment("TQ_FORCE_LOGICAL_NATIVE_EXTENT") == "1":
			root.content_scale_size = Vector2i.ZERO
		await _settle()
		# Native desktop layout zeroes content_scale_size but headless does not. Record both; no visual claim.
		_write({"kind":"width_before","request":str(width),"size":str(root.size),"visible":str(root.get_visible_rect()),"scale_size":str(root.content_scale_size)})
		account.pressed.emit()
		await _settle()
		var pm := menu.get_popup()
		var idx := pm.get_item_index(2)
		_expect(idx>=0 and pm.get_item_text(idx).contains("Настройки"),"settings menu item 2 incorrect")
		if idx < 0: break
		pm.hide()
		pm.id_pressed.emit(2)
		await _settle(8)
		_expect(settings.popup.visible,"production account entry failed "+str(width))
		_snapshot(settings,width,"root",settings.popup)
		var keys := settings.nav_keys.duplicate()
		for key in keys:
			var button := settings.popup.find_child("SettingsNav_"+str(key),true,false) as Button
			if button == null:
				_expect(false,"missing nav "+str(key));continue
			button.pressed.emit()
			await _settle()
			var page := settings.page_stack.get_current_tab_control()
			_expect(page.name == "SettingsPage_"+str(key),"wrong selected page "+str(key))
			_snapshot(settings,width,"page_"+str(key),page)
			if str(key)=="autonomy":
				var fold := page.find_child("SettingsManualImprovementToggle",true,false) as Button
				var host := page.find_child("SettingsManualImprovementDetails",true,false) as VBoxContainer
				_expect(fold != null and host != null,"inline improvement missing")
				if fold != null and host != null:
					fold.button_pressed = true
					await _settle()
					_expect(host.visible and settings.popup.visible and not main.get_node("SelfImprovementCenter").popup.visible,"manual improvement opened another window")
					_snapshot(settings,width,"autonomy_manual_open",page)
					fold.button_pressed = false
					await _settle()
			if str(key)=="developer":
				var resource := page.find_child("SettingsOwnerResourceToggle",true,false) as Button
				_expect(resource != null,"developer root toggle absent")
				if resource != null:
					resource.button_pressed = true
					await _settle()
					_snapshot(settings,width,"developer_resource_open",page)
					for group in ["chat","knowledge","voice","work","computer","projects","research","evolution","other"]:
						var g := page.find_child("SettingsOwnerGroup_"+group,true,false) as Button
						if g == null:continue
						g.button_pressed = true
						await _settle()
						_snapshot(settings,width,"developer_group_"+group,page.find_child("SettingsOwnerGroupDetails_"+group,true,false))
						g.button_pressed = false
					resource.button_pressed = false
				for fold in ["SettingsWebLimitsToggle","SettingsCoreWaitToggle","SettingsFileLimitsToggle"]:
					var b := page.find_child(fold,true,false) as Button
					if b != null:
						b.button_pressed = true
						await _settle()
						_snapshot(settings,width,"developer_fold_"+fold,page.find_child(fold+"Details",true,false))
						b.button_pressed = false
		var search := settings.popup.find_child("SettingsSearch",true,false) as LineEdit
		var results := settings.popup.find_child("SettingsSearchResults",true,false) as VBoxContainer
		if search != null and results != null:
			search.text = "Помощник Ollama"
			search.text_changed.emit(search.text)
			await _settle()
			_snapshot(settings,width,"search_ollama",results)
			if results.get_child_count() == 1 and results.get_child(0) is Button:
				(results.get_child(0) as Button).pressed.emit()
				await _settle(8)
				_snapshot(settings,width,"search_selected",settings.page_stack.get_current_tab_control())
			search.text = "несуществующий запрос 777"
			search.text_changed.emit(search.text)
			await _settle()
			_snapshot(settings,width,"search_empty",results)
			search.text=""
			search.text_changed.emit("")
		var back := settings.popup.find_child("SettingsDoneButton",true,false) as Button
		_expect(back != null,"back absent")
		if back != null:back.pressed.emit()
		await _settle()
		_expect(not settings.popup.visible and chat.active_chat_id == chat_id and draft.text == "Синтетический черновик","return/draft not preserved "+str(width))
		_write({"kind":"width_result","request":str(width),"returned":not settings.popup.visible,"draft_preserved":draft.text=="Синтетический черновик"})
	_write({"kind":"final","errors":errors,"counts":counts,"mode":"HEADLESS_LOGICAL_ONLY","user_data":OS.get_user_data_dir()})
	output.close()
	main.queue_free()
	await process_frame
	quit(1 if not errors.is_empty() else 0)
