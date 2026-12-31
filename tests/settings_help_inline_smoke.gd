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

func open_menu(main: Control, label: String) -> bool:
	var button := main.find_child("DesktopHelpMenu",true,false) as MenuButton
	if button == null: return false
	var menu := button.get_popup()
	for i in range(menu.item_count):
		if menu.get_item_text(i)==label:
			menu.id_pressed.emit(menu.get_item_id(i))
			return true
	return false

func no_new_windows(before: Array) -> bool:
	for window in root.find_children("*","Window",true,false):
		if not before.has(window):
			print("NEW_WINDOW ",window.get_path()," visible=",window.visible," class=",window.get_class())
			if window.visible or str(window.get_path()) != "/root/Main/ComputerAgentPopup": return false
	return true

func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var requested := Vector2i(1050,620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	if OS.get_environment("TQ_NARROW") == "2": requested = Vector2i(560,460)
	root.size=requested
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var done := settings.popup.find_child("SettingsDoneButton",true,false) as Button
	var windows := root.find_children("*","Window",true,false)
	var native_windows := DisplayServer.get_window_list()
	native_windows.sort()
	var draft := main.get("input") as TextEdit
	draft.text="Неотправленный тестовый черновик"
	var chat_id: String = main.chats.active_chat_id
	check(open_menu(main,"Сочетания клавиш"),"Actual menu item shortcuts")
	await settle()
	settings.popup.size=requested
	await settle()
	var scroll := settings.popup.find_child("ShortcutHelpScroll",true,false) as ScrollContainer
	var label := settings.popup.find_child("ShortcutHelpText",true,false) as Label
	check(settings.popup.size==requested,"Exact settings viewport")
	check(settings.popup.visible and not settings._settings_content.visible and scroll != null and scroll.get_window()==settings.popup,"Shortcut page in same settings window")
	check(no_new_windows(windows),"No new child window")
	var current_native := DisplayServer.get_window_list()
	current_native.sort()
	check(current_native==native_windows,"No native window added")
	if scroll == null or label == null:
		quit(92)
		return
	check(label.text.contains("Ctrl+N") and label.text.contains("Ctrl+/") and label.text.contains("Shift+Enter"),"Original help content")
	check(label.size.x <= scroll.size.x+1 and (label.size.y <= scroll.size.y+1 or scroll.get_v_scroll_bar().visible),"Readable wrapping or scrolling")
	check(scroll.get_v_scroll_bar().get_theme_stylebox("grabber") is StyleBoxFlat,"Explicit themed scrollbar")
	check(done.has_focus() and done.text=="← Вернуться в приложение" and done.get_global_rect().end.x <= settings.popup.size.x,"Single back focused and labeled")
	done.pressed.emit()
	check(not settings.popup.visible and settings._inline_surface_host==null and settings._settings_content.visible,"Direct back to app")
	check(main.chats.active_chat_id==chat_id and draft.text=="Неотправленный тестовый черновик","Chat and unsent draft unchanged")
	await settle()
	check(open_menu(main,"О программе"),"Actual menu item about")
	await settle()
	var about := settings.popup.find_child("AboutHelpText",true,false) as Label
	check(about!=null and about.get_window()==settings.popup and about.text.contains("TRENVOQ AI") and about.text.contains(str(ProjectSettings.get_setting("application/config/version"))),"About brand and canonical version")
	check(no_new_windows(windows),"About creates no child window")
	var escape := InputEventKey.new()
	escape.keycode=KEY_ESCAPE
	escape.pressed=true
	settings.popup.window_input.emit(escape)
	check(not settings.popup.visible and settings._inline_surface_host==null,"Escape direct back")
	await settle()
	settings.show_settings("voice")
	await settle()
	var tab := settings.page_stack.current_tab
	check(open_menu(main,"О программе"),"Menu from settings")
	await settle()
	check(settings.popup.visible and done.text=="← Назад к настройкам" and settings.page_stack.current_tab==tab,"Preserves selected group")
	check(open_menu(main,"Сочетания клавиш"),"Switch help page")
	await settle()
	check(settings.popup.find_child("AboutHelpText",true,false)==null and settings.popup.find_child("ShortcutHelpText",true,false)!=null,"Only one live help page")
	done.pressed.emit()
	check(settings.popup.visible and settings.page_stack.current_tab==tab and settings._settings_content.visible,"One back to previous group")
	done.pressed.emit()
	check(not settings.popup.visible,"Ordinary settings exit")
	await settle()
	open_menu(main,"О программе")
	await settle()
	open_menu(main,"Сочетания клавиш")
	await settle()
	check(done.text=="← Вернуться в приложение" and settings._help_return_to_app,"Direct origin preserved through switch")
	settings.popup.hide()
	check(settings._inline_surface_host==null and not settings._help_return_to_app and settings._settings_content.visible,"Hide clears help state")
	await settle()
	settings.show_settings("general")
	await settle()
	check(settings.popup.visible and settings._settings_content.visible and settings._inline_surface_host==null and done.text=="← Вернуться в приложение","Ordinary settings reachable after help")
	settings.popup.hide()
	print("HELP_INLINE_RESULT ",checks-failures,"/",checks)
	quit(1 if failures else 0)
