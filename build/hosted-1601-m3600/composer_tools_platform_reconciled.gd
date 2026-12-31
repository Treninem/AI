extends SceneTree

var checks := 0
var executed := 0

func _initialize() -> void:
	_run.call_deferred()

func _require(value: bool, message: String) -> bool:
	checks += 1
	if not value:
		push_error(message)
		quit(1)
	return value

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", true)
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280, 820)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Синтетический чат")
	main.call("_render_active_chat")
	main.call("_set_empty_chat_mode", false)
	main.call("_sync_inline_folder_button")
	await process_frame
	var registry := main.get("tools") as ToolRegistry
	registry.tool_called.connect(func(_name, _args): executed += 1)
	var before := registry.describe_tools()
	var platform := OS.get_name()
	if not _require(platform in ["Windows","Linux"], "Expected real desktop platform"): return
	# A fresh isolated profile must not have computer-control permission.
	if not _require(not ComputerClient.computer_control_enabled(), "Unexpected enabled computer control in fresh fixture"): return
	var expected_computer_status := "Управление компьютером выключено" if platform == "Windows" else "Недоступно на этой платформе"
	var input := main.find_child("MessageInput", true, false) as TextEdit
	input.text = "Черновик без изменений"
	var active := chats.active_chat_id
	var menu := (main.find_child("ComposerMore", true, false) as MenuButton).get_popup()
	var row := main.find_child("InputRow", true, false)
	var host := row.get_parent()
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	menu.id_pressed.emit(3)
	await process_frame
	await process_frame
	var panel := host.get_node_or_null("ComposerToolsCatalog") as Control
	if not _require(panel != null and panel.is_visible_in_tree() and panel.get_index() < row.get_index() and not settings.popup.visible, "Tools must remain inline above input"): return
	var rows := panel.find_child("ComposerToolsRows", true, false)
	if not _require(rows != null and rows.get_child_count() == before.size(), "Registered tool count differs"): return
	var names: Array = []
	for child in rows.get_children():
		names.append(str(child.get_meta(&"registered_tool", "")))
		if str(child.get_meta(&"registered_tool")).begins_with("computer_") or str(child.get_meta(&"registered_tool")) == "screen_snapshot":
			if not _require(child.text.ends_with(expected_computer_status), "Wrong real-platform computer status: " + platform): return
	for item in before:
		if not _require(names.has(item.name), "Registered tool absent: " + item.name): return
	if not _require(input.text == "Черновик без изменений" and chats.active_chat_id == active and executed == 0 and registry.describe_tools() == before, "Opening tools changed context, authority or draft"): return
	var close := panel.find_child("CloseComposerTools", true, false) as Button
	close.pressed.emit()
	if not _require(not panel.visible, "Close did not hide catalogue"): return
	menu.id_pressed.emit(3)
	await process_frame
	panel = host.get_node_or_null("ComposerToolsCatalog") as Control
	if not _require(panel.visible, "Catalogue cannot reopen"): return
	menu.id_pressed.emit(3)
	await process_frame
	if not _require(host.get_node_or_null("ComposerToolsCatalog") == null, "Menu toggle failed"): return
	menu.id_pressed.emit(3)
	await process_frame
	panel = host.get_node("ComposerToolsCatalog")
	main.call("_set_empty_chat_mode", true)
	main.call("_sync_inline_folder_button")
	if not _require(not panel.visible and menu.get_item_index(117) >= 0, "Work switch did not close stale Chat catalogue or retain folder action"): return
	menu.id_pressed.emit(3)
	await process_frame
	panel = host.get_node("ComposerToolsCatalog")
	var notice := panel.find_child("ToolScopeNotice", true, false) as Label
	if not _require(panel.visible and panel.find_child("ComposerToolsRows", true, false) == null and notice.text.contains("Внешние инструменты не подключены"), "Inline Work falsely advertises unavailable tools"): return
	if not _require(menu.get_item_index(1) >= 0 and menu.get_item_index(3) >= 0 and input.text == "Черновик без изменений", "Work menu lost actions or draft"): return
	main.call("_set_empty_chat_mode", false)
	main.call("_sync_inline_folder_button")
	if not _require(not panel.visible and menu.get_item_index(117) == -1, "Chat switch left stale Work panel or folder"): return
	var saved := registry.tools.duplicate()
	registry.tools.clear()
	menu.id_pressed.emit(3)
	await process_frame
	panel = host.get_node("ComposerToolsCatalog")
	notice = panel.find_child("ToolScopeNotice", true, false) as Label
	if not _require(notice.text.contains("Инструменты не подключены") and panel.find_child("ComposerToolsRows", true, false) == null, "Empty registry falsely advertises tools"): return
	registry.tools = saved
	if not _require(executed == 0 and registry.describe_tools() == before and not settings.popup.visible, "Catalogue altered tools or opened settings"): return
	if not _require(not ComputerClient.computer_control_enabled(), "Catalogue changed computer control permission"): return
	# A fresh chat invalidates an already open catalogue.
	chats.create_chat("Другой синтетический чат")
	main.call("_sync_inline_folder_button")
	if not _require(not panel.visible, "New chat left stale catalogue open"): return
	print("COMPOSER_TOOLS_SMOKE_OK checks=%d tool_calls=%d" % [checks, executed])
	quit(0)
