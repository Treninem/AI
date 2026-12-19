extends SceneTree

const POPUP_THEME: Theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
const BG := Color("#191321")

func _init() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok

func _recent_menu(main: Control, chat_id: String) -> MenuButton:
	for node in main.find_children("ChatRowMenu", "MenuButton", true, false):
		if not node.get_parent().is_queued_for_deletion() and str(node.get_parent().get_meta(&"chat_id", "")) == chat_id:
			return node as MenuButton
	return null

func _check_menu(menu: MenuButton) -> bool:
	if not _require(menu != null, "Recent chat menu missing"):
		return false
	var popup := menu.get_popup()
	var panel := popup.get_theme_stylebox(&"panel") as StyleBoxFlat
	return _require(popup.theme == POPUP_THEME and panel != null and panel.bg_color.is_equal_approx(BG)
		and popup.item_count == 4 and popup.get_item_id(0) == 1 and popup.get_item_text(0) == "Переименовать"
		and popup.get_item_id(1) == 3 and popup.is_item_separator(2) and popup.get_item_id(3) == 2,
		"Recent chat menu palette or real action IDs changed")

func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", true)
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280, 820)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await process_frame
	var chats := main.get("chats") as ChatStore
	var chat_id := chats.create_chat("Вечерний разговор")
	chats.add_message("user", "Привет!")
	chats.add_message("assistant", "Привет, чем могу помочь?")
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	await process_frame
	await process_frame
	if not _check_menu(_recent_menu(main, chat_id)):
		return
	main.call("_refresh_chat_list")
	await process_frame
	await process_frame
	var menu := _recent_menu(main, chat_id)
	if not _check_menu(menu):
		return
	var plus := main.find_child("ComposerMore", true, false) as MenuButton
	var attach := main.find_child("AttachButton", true, false) as Button
	var field := main.find_child("TrenvoqComposerField", true, false) as PanelContainer
	if not _require(plus != null and attach != null and not attach.visible and field != null
		and absf(plus.get_global_rect().position.x - field.get_global_rect().position.x - 4.0) <= 1.0
		and plus.get_theme_stylebox(&"hover") is StyleBoxEmpty, "Composer must keep a single frameless plus at the left edge"):
		return
	var plus_popup := plus.get_popup()
	if not _require(plus_popup.theme == POPUP_THEME and plus_popup.item_count == 2
		and plus_popup.get_item_text(0) == "Прикрепить файл"
		and plus_popup.get_item_icon(0).resource_path.ends_with("/icon_attachment.svg")
		and plus_popup.get_item_id(0) == 1 and plus_popup.get_item_id(1) == 3, "Composer popup does not reuse the theme or correct actions"):
		return
	plus.show_popup()
	await process_frame
	await process_frame
	if not _require(plus_popup.visible and plus_popup.position.y + plus_popup.size.y <= roundi(plus.get_global_rect().position.y) - 4,
		"Composer menu does not fit above +"):
		return
	plus_popup.hide()
	await process_frame
	var output := OS.get_environment("TRENVOQ_MENU_SCREENSHOT_DIR")
	if not output.is_empty():
		if not _require(DisplayServer.get_name() != "headless", "Screenshot requires a rendered window"):
			return
		if not await _capture_popup(menu, output.path_join("TRENVOQ-recent-chat-menu.png")):
			return
		if not await _capture_popup(plus, output.path_join("TRENVOQ-attachment-menu.png")):
			return
	if not await _check_footer(main, output):
		return
	var picker := main.get("file_dialog") as FileDialog
	picker.use_native_dialog = false # No files or real profile accessed by this fixture.
	plus_popup.id_pressed.emit(1)
	await process_frame
	if not _require(picker.visible, "Attachment menu did not open the real picker"):
		return
	picker.hide()
	plus_popup.id_pressed.emit(3)
	await process_frame
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var tools := settings.popup.find_child("SettingsPage_tools", true, false) as Control
	if not _require(settings.popup.visible and tools != null and tools.is_visible_in_tree(), "Tools menu did not open the real Tools settings page"):
		return
	print("TRENVOQ_DESKTOP_SOFT_MENUS_OK original_actions=true recreated_theme=true file_picker=true tools=true screens=%s" % (not output.is_empty()))
	quit(0)

func _capture_popup(button: MenuButton, output: String) -> bool:
	button.show_popup()
	await process_frame
	await process_frame
	await create_timer(0.2).timeout
	await RenderingServer.frame_post_draw
	if not _require(button.get_popup().visible, "Popup did not open: " + output.get_file()):
		return false
	var image := root.get_texture().get_image()
	if not _require(image != null and not image.is_empty() and image.get_width() >= 900, "Actual app frame missing"):
		return false
	# Refuse to save a frame if the themed panel is absent, e.g.
	# when the popup was detached and not captured by the main viewport.
	var samples := 0
	for y in range(0, image.get_height(), 5):
		for x in range(0, image.get_width(), 5):
			var sampled := image.get_pixel(x, y)
			if Vector3(sampled.r - BG.r, sampled.g - BG.g, sampled.b - BG.b).length() < 0.014:
				samples += 1
	var ok := _require(samples >= 40 and image.save_png(output) == OK, "Themed popup pixels were not captured")
	button.get_popup().hide()
	await process_frame
	return ok


func _check_footer(main: Control, output: String) -> bool:
	var updater := root.get_node("AuroraUpdate")
	var account := main.find_child("DesktopAccountButton", true, false) as Button
	var opener := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	var gear := main.find_child("SettingsButton", true, false) as Button
	var update := main.find_child("DesktopSidebarUpdateButton", true, false) as Button
	if not _require(account != null and opener != null and gear != null and not gear.visible
		and update != null and not update.visible, "Footer must have one account control and hide updates without an offer"):
		return false
	account.pressed.emit()
	await process_frame
	await process_frame
	var shell := account.get_parent().get_parent() as Control
	var popup := opener.get_popup()
	var account_rect := shell.get_global_rect()
	if not _require(popup.visible and popup.position.y + popup.size.y <= roundi(account_rect.position.y)
		and popup.get_item_text(popup.get_item_index(2)) == "Настройки"
		and popup.get_item_icon(popup.get_item_index(2)) != null, "Account menu failed to open above the footer or has no Settings icon"):
		return false
	popup.hide()
	popup.id_pressed.emit(2)
	await process_frame
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	if not _require(settings.popup.visible, "Account menu did not open real Settings"):
		return false
	settings.popup.hide()
	await process_frame
	if not output.is_empty() and not await _capture_popup(opener, output.path_join("TRENVOQ-account-menu.png")):
		return false
	# Synthetic UI offer only; do not make a network request or install anything.
	updater.call("_set_selected_update", {"version": "90.0.0", "selected_asset": {"sha256": "a".repeat(64)}})
	await process_frame
	await process_frame
	var update_rect := update.get_global_rect()
	if not _require(update.visible and update_rect.get_center().x > account_rect.end.x
		and absf(update_rect.get_center().y - account_rect.get_center().y) <= 2.0
		and account_rect.is_equal_approx(shell.get_global_rect()), "Eligible update not aligned to the right of an unchanged account row"):
		return false
	if not output.is_empty():
		await RenderingServer.frame_post_draw
		if not _require(root.get_texture().get_image().save_png(output.path_join("TRENVOQ-update-button.png")) == OK, "Could not capture visible update button"):
			return false
	updater.call("_set_selected_update", {})
	return _require(not update.visible, "Update indicator remained after removing the offer")
