extends SceneTree

func _initialize() -> void:
	_run.call_deferred()

func _stop(message: String) -> void:
	push_error(message)
	quit(1)

func _run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1100, 680)
	root.position = Vector2i.ZERO
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await create_timer(0.7).timeout
	var chat := main.get("chats") as ChatStore
	var chat_id := chat.create_chat("Проверка настроек")
	chat.add_message("user", "Проверка открытия настроек")
	main.call("_render_active_chat")
	var input := main.get("input") as TextEdit
	input.text = "Черновик остаётся на месте"
	await create_timer(1.6).timeout
	var account := main.find_child("DesktopAccountButton", true, false) as Button
	var menu := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	if account == null or menu == null:
		_stop("Missing production account controls")
		return
	account.pressed.emit()
	await create_timer(0.75).timeout
	var account_popup := menu.get_popup()
	if not account_popup.visible or account_popup.get_item_index(2) < 0:
		_stop("Account menu did not show Settings")
		return
	account_popup.hide()
	account_popup.id_pressed.emit(2)
	await process_frame
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var popup := settings.popup
	if not popup.visible or popup.force_native or Rect2i(popup.position, popup.size) != Rect2i(root.get_visible_rect()):
		print("SETTINGS_MOTION_GEOMETRY ", popup.visible, " ", popup.force_native, " ", Rect2i(popup.position, popup.size), " / ", root.get_visible_rect())
		_stop("Settings did not immediately occupy the same app window")
		return
	await create_timer(2.0).timeout
	var back := popup.find_child("SettingsDoneButton", true, false) as Button
	if back == null or not back.is_visible_in_tree():
		_stop("Back control is missing")
		return
	back.pressed.emit()
	await process_frame
	if popup.visible or chat.active_chat_id != chat_id or input.text != "Черновик остаётся на месте":
		_stop("Return did not preserve the chat and draft")
		return
	await create_timer(2.0).timeout
	print("TRENVOQ_SETTINGS_MOTION_PASS")
	quit(0)
