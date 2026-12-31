extends SceneTree
var checks := 0
var failures := 0
var actions := 0
var canceled := 0

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1103,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("files")
	await process_frame
	var content := settings.popup.find_child("SettingsContent", true, false) as Control
	var action := func(): actions += 1
	var cancel := func(): canceled += 1
	var page := settings.page_stack.current_tab
	var prior_dialogs := settings.popup.find_children("*", "ConfirmationDialog", true, false)
	settings._confirm_action("Проверка", "Явное подтверждение", action, cancel)
	await process_frame
	var host := settings.popup.find_child("SettingsInlineConfirmation", true, false) as Control
	var yes := host.find_child("SettingsConfirmationAccept", true, false) as Button
	var no := host.find_child("SettingsConfirmationCancel", true, false) as Button
	check(host.is_visible_in_tree() and not content.is_visible_in_tree(), "Inline confirmation must replace settings body")
	check(settings.popup.find_children("*", "ConfirmationDialog", true, false) == prior_dialogs and prior_dialogs.all(func(dialog): return not dialog.visible), "No extra confirmation window")
	check(actions == 0 and canceled == 0, "Opening is inert")
	check(no.has_focus(), "Default focus is safe cancel")
	no.pressed.emit()
	yes.pressed.emit()
	check(actions == 0 and canceled == 1 and content.visible, "Cancel rejects stale signal")
	check(settings.page_stack.current_tab == page, "Preserve page")
	settings._confirm_action("Second", "Explicit", action, cancel)
	yes = settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	yes.pressed.emit()
	yes.pressed.emit()
	check(actions == 1 and canceled == 1 and content.visible, "Accept only once")
	settings._confirm_action("Third", "Explicit", action, cancel)
	yes = settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	settings._close_settings()
	yes.pressed.emit()
	check(settings.popup.visible and actions == 1 and canceled == 2, "Back cancels, remains in settings")
	settings._confirm_action("Fourth", "Explicit", action, cancel)
	yes = settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	settings.popup.hide()
	yes.pressed.emit()
	check(actions == 1 and canceled == 3 and content.visible, "Hide invalidates")
	settings.show_settings("files")
	await process_frame
	settings._confirm_action("Fifth", "Explicit", action, cancel)
	yes = settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	settings._select_page("general")
	yes.pressed.emit()
	check(actions == 1 and canceled == 4 and content.is_visible_in_tree(), "Navigation invalidates")
	settings._confirm_action("Sixth", "Explicit", action, cancel)
	yes = settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	settings._confirm_action("Seventh", "Explicit", action, cancel)
	yes.pressed.emit()
	check(actions == 1 and canceled == 5, "Replacement invalidates old ticket")
	yes = settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	yes.pressed.emit()
	check(actions == 2 and canceled == 5 and content.visible, "Replacement only current action")
	settings._close_settings()
	check(not settings.popup.visible, "Ordinary back closes")
	settings._confirm_action("Hidden", "Explicit", action, cancel)
	check(actions == 2 and canceled == 6 and not is_instance_valid(settings._confirmation_host), "Hidden settings cannot admit confirmation")
	print("INLINE_SETTINGS_CONFIRMATION %d/%d" % [checks-failures,checks])
	quit(0 if failures == 0 else 1)
