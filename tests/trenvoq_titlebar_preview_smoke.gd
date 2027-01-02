extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

class InlineWorkFixture extends AuroraWorkManager:
	var received := ""
	func _infer_inline_text(_ai: AIClient, task: String) -> Dictionary:
		received = task
		await get_tree().process_frame
		return {"ok": true, "content": "Проверочный результат задачи."}

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	var original := main.get_node("WorkManager")
	main.remove_child(original)
	original.free()
	var stub := InlineWorkFixture.new()
	stub.name = "WorkManager"
	main.add_child(stub)
	root.add_child(main)
	await process_frame
	await process_frame
	var sidebar_surface := main.find_child("Sidebar", true, false) as ColorRect
	var sidebar_art := main.find_child("TrenvoqDesktopSidebar", true, false) as TextureRect
	var chat_wave := main.find_child("TrenvoqDesktopBackground", true, false) as TextureRect
	if not _check(sidebar_surface != null and sidebar_surface.color.a > 0.0
		and sidebar_art != null and sidebar_art.visible and chat_wave != null,
		"The default desktop must retain its separate sidebar art until preview is installed"):
		return
	if not _check(not root.borderless and Chrome.install(main), "Expected normal frame until preview is explicitly installed"):
		return
	await process_frame
	await process_frame
	var row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	var bar := main.find_child("TrenvoqTitleBar", true, false) as Control
	var group := row.get_node("PreviewCaptionControls") as HBoxContainer
	var status := row.get_node("MainStatus") as Label
	var side := main.find_child("TrenvoqSidebarLane", true, false) as Control
	if not _check((DisplayServer.get_name() == "headless" or root.borderless) and group.get_child_count() == 3 and row.get_node("DesktopSidebarToggle").get_index() == 0, "One title row must contain the brand and controls"):
		return
	for button: Button in group.get_children():
		if not _check(button.get_theme_constant(&"icon_max_width") == 19 and button.custom_minimum_size == Vector2(30, 30),
			"Caption glyphs should be smaller without reducing their click area"):
			return
	var caption_gap := bar.get_global_rect().end.x - group.get_global_rect().end.x
	if not _check(absf(caption_gap - 9.0) <= 1.0, "Caption group must keep a 9 px inset from the right edge"):
		return
	var zoom := group.get_node("PreviewCaptionZoom") as Button
	if not _check(group.get_child(0).icon == Chrome.MINIMIZE_ICON and group.get_child(2).icon == Chrome.CLOSE_ICON
		and zoom.icon == Chrome.MAXIMIZE_ICON and zoom.tooltip_text == "Развернуть",
		"Three caption targets must use the supplied normal-state icons"):
		return
	Chrome._sync_maximize_icon(zoom, true)
	if not _check(zoom.icon == Chrome.RESTORE_ICON and zoom.tooltip_text == "Восстановить размер окна"
		and group.get_child_count() == 3 and zoom.get_index() == 1, "Restore must replace the middle icon, not add a target"):
		return
	Chrome._sync_maximize_icon(zoom, false)
	var account_shell := main.find_child("TrenvoqSidebarAccount", true, false) as PanelContainer
	var account_button := main.find_child("DesktopAccountButton", true, false) as Button
	var account_arrow := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	if not _check(account_shell.get_theme_stylebox(&"panel") is StyleBoxEmpty
		and absf(account_arrow.position.x - account_button.get_rect().end.x) <= 2.0
		and account_arrow.icon.resource_path.ends_with("account-up.svg"),
		"Account must use the shared background and the nearby real upward menu button"):
		return
	for menu in ["DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		var node := row.get_node_or_null(menu) as MenuButton
		if not _check(node != null and node.get_theme_font("font").get_font_name().begins_with("Jura") and node.get_theme_font_size("font_size") == 13 and node.get_global_rect().position.y <= row.get_global_rect().position.y + 1.0, "Menu name/font/alignment missing " + menu):
			return
	if not _check(status.get_index() == group.get_index() - 2 and absf(status.get_global_rect().end.x - (main.get_viewport_rect().size.x - 163.0)) <= 3.0 and side.get_global_rect().position.y >= bar.get_global_rect().end.y and side.get_global_rect().position.y - bar.get_global_rect().end.y < 12.0, "Status or sidebar did not move into the expected layout"):
		return
	var chat_canvas := main.get_node("ChatCanvas") as ColorRect
	var wave_texture := chat_wave.texture
	var rail := side.get_node("TrenvoqSidebarIconRail") as PanelContainer
	var rail_frame := rail.get_theme_stylebox(&"panel") as StyleBoxFlat
	if not _check(not sidebar_art.visible and is_zero_approx(sidebar_surface.color.a)
		and chat_wave.visible and chat_wave.get_parent() == chat_canvas
		and chat_wave.get_global_rect() == main.get_global_rect()
		and rail_frame != null and not rail_frame.draw_center,
		"Preview panes must share the same fullscreen wave without an opaque sidebar/rail layer"):
		return
	var menu_center := (row.get_node("DesktopFileMenu") as Control).get_global_rect().get_center().y
	var logo := side.find_child("TrenvoqWordmark", true, false) as TextureRect
	var toggle := row.get_node("DesktopSidebarToggle") as Button
	if not _check(logo != null and logo.is_visible_in_tree() and absf(toggle.get_global_rect().get_center().y - menu_center) <= 1.0 and absf(status.get_global_rect().get_center().y - menu_center) <= 1.0 and absf(group.get_global_rect().get_center().y - menu_center) <= 1.0, "Sidebar brand and title controls must align"):
		return
	toggle.pressed.emit()
	await process_frame
	await process_frame
	if not _check(not logo.is_visible_in_tree() and toggle.is_visible_in_tree(), "Collapsed sidebar must hide its logo, not its toggle"):
		return
	toggle.pressed.emit()
	await process_frame
	await process_frame
	if not _check(logo.is_visible_in_tree(), "Reopening sidebar must restore its logo"):
		return
	var dir := OS.get_environment("TRENVOQ_TITLEBAR_CAPTURE_DIR")
	var chats := main.get("chats") as ChatStore
	var new_chat := main.find_child("NewChatButton", true, false) as Button
	var composer := main.find_child("ComposerMargin", true, false) as Control
	if not _check(chats != null and new_chat != null and composer != null,
		"Three-screen preview requires the live chat, New Chat action and existing composer"):
		return
	var initial_chat := chats.create_chat("Проверка интерфейса")
	chats.add_message("user", "Что изменилось в интерфейсе?")
	chats.add_message("assistant", "Верхняя строка стала компактнее, а фиолетовая волна теперь проходит через весь экран.")
	main.call("_render_active_chat")
	main.call("_refresh_chat_list")
	await process_frame
	await process_frame
	if not _check(composer.get_global_rect().get_center().y > main.size.y * 0.75,
		"Composer for an existing conversation must stay at the bottom"):
		return
	var field := main.find_child("TrenvoqComposerField", true, false) as PanelContainer
	var editor_field := main.get("input") as TextEdit
	var docked := field.get_global_rect()
	var microphone := main.find_child("VoiceMicButton", true, false) as Button
	var voice_button := main.find_child("ComposerActionButton", true, false) as Button
	var mic_gap := voice_button.get_global_rect().position.x - microphone.get_global_rect().end.x
	if not _check(docked.size.y <= 33.0 and editor_field.get_theme_font_size(&"font_size") == 13 and mic_gap >= 0.0 and mic_gap <= 2.0
		and voice_button.get_meta(&"composer_action_mode", "") == "voice" and main.find_children("ComposerActionButton", "Button", true, false).size() == 1,
		"One-line field must stay slim, with the microphone directly beside the shared Voice/Send slot"):
		return
	editor_field.text = "Строка один\nСтрока два\nСтрока три"
	editor_field.text_changed.emit()
	for i in range(4):
		await process_frame
	if not _check(docked.size.y <= 40 and field.size.y > docked.size.y
		and absf(field.get_global_rect().end.y - docked.end.y) <= 1.0,
		"Existing chat input must be slim and grow upward with a fixed bottom edge"):
		return
	editor_field.clear()
	editor_field.text_changed.emit()
	await process_frame
	await process_frame
	var rating := main.find_child("AssistantRatingMenu", true, false) as MenuButton
	var copy := main.find_child("AssistantCopyAnswer", true, false) as Button
	var speak := main.find_child("AssistantSpeakAnswer", true, false) as Button
	var old_good := main.find_child("FeedbackPositive", true, false) as Button
	var old_bad := main.find_child("FeedbackNegative", true, false) as Button
	if not _check(rating != null and copy != null and speak != null and not old_good.visible and not old_bad.visible
		and copy.get_global_rect().end.x < rating.get_global_rect().position.x + 0.1
		and rating.get_global_rect().end.x < speak.get_global_rect().position.x + 0.1
		and absf(rating.get_global_rect().get_center().x - copy.get_global_rect().get_center().x - 25.0) <= 1.0
		and rating.get_popup().item_count == 2 and rating.get_popup().get_item_text(0) == "Хороший ответ"
		and rating.get_popup().get_item_text(1) == "Плохой ответ",
		"Assistant must have one rating menu and separate copy/speech without overlap"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-единая-верхняя-строка.png")) == OK, "Could not capture preview"):
			return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		var account := main.find_child("DesktopAccountMenu", true, false) as MenuButton
		account.show_popup()
		await process_frame
		await RenderingServer.frame_post_draw
		if not _check(account.get_popup().visible and root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-меню-аккаунта.png")) == OK,
			"Could not capture the live Account menu"):
			return
		account.get_popup().hide()
		await process_frame
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		rating.show_popup()
		await process_frame
		await RenderingServer.frame_post_draw
		if not _check(rating.get_popup().visible and root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-меню-оценки-ответа.png")) == OK,
			"Could not capture the live rating menu"):
			return
		rating.get_popup().hide()
		await process_frame
	new_chat.pressed.emit()
	await process_frame
	await process_frame
	if not _check(chats.active_chat_id != initial_chat and composer.get_global_rect().get_center().y >= main.size.y * 0.44
		and composer.get_global_rect().get_center().y <= main.size.y * 0.57,
		"New Chat must center the same composer instead of leaving it at the bottom"):
		return
	var centered := field.get_global_rect()
	editor_field.text = "Строка один\nСтрока два\nСтрока три"
	editor_field.text_changed.emit()
	for i in range(6):
		await process_frame
	if not _check(centered.size.x <= 660 and centered.size.y <= 40 and field.size.y > centered.size.y
		and absf(field.get_global_rect().end.y - centered.end.y) <= 2.0,
		"New chat input must be narrower and grow upward without moving its bottom edge"):
		return
	editor_field.clear()
	editor_field.text_changed.emit()
	await process_frame
	await process_frame
	var mode := main.find_child("WelcomeWorkButton", true, false) as Button
	var capsule := main.find_child("WelcomeModeCapsule", true, false) as Control
	var prompt := main.find_child("WelcomePrompt", true, false) as Control
	var composer_panel := main.find_child("ComposerPanel", true, false) as PanelContainer
	var work := main.get_node_or_null("WorkOverlay") as AuroraWorkOverlay
	var draft := main.get("input") as TextEdit
	var empty_chat := chats.active_chat_id
	draft.text = "Черновик не отправляется"
	if not _check(mode != null and mode.is_visible_in_tree() and capsule != null and prompt != null
		and capsule.get_global_rect().end.y < main.size.y * 0.20
		and capsule.get_global_rect().end.y < prompt.get_global_rect().position.y
		and composer_panel.get_theme_stylebox(&"panel") is StyleBoxEmpty and work != null,
		"Work must be reachable directly above the new-chat composer"):
		return
	var chat_area := capsule.get_parent() as Control
	var open_center := chat_area.get_global_rect().get_center().x
	if not _check(absf(field.get_global_rect().get_center().x - open_center) <= 2.0
		and absf(capsule.get_global_rect().get_center().x - open_center) <= 2.0,
		"Expanded sidebar: welcome composer and mode capsule must share the chat-area center"):
		return
	toggle.pressed.emit()
	for frame in range(4):
		await process_frame
	var closed_center := chat_area.get_global_rect().get_center().x
	if not _check(closed_center < open_center - 20.0
		and absf(field.get_global_rect().get_center().x - closed_center) <= 2.0
		and absf(capsule.get_global_rect().get_center().x - closed_center) <= 2.0,
		"Collapsing the sidebar must recenter the capsule and composer in the wider chat area"):
		return
	toggle.pressed.emit()
	for frame in range(4):
		await process_frame
	if not _check(absf(field.get_global_rect().get_center().x - open_center) <= 2.0
		and absf(capsule.get_global_rect().get_center().x - open_center) <= 2.0,
		"Reopening the sidebar must restore the shared center"):
		return
	var chat_mode := main.find_child("WelcomeChatButton", true, false) as Button
	chat_mode.pressed.emit()
	await process_frame
	var chat_rect := chat_mode.get_global_rect()
	var work_rect := mode.get_global_rect()
	if not _check(chat_rect.position.y >= 32.0 and chat_rect.position.y <= (41.0 if DisplayServer.get_name() == "headless" else 36.0), "Empty mode capsule must hug the titlebar guide, actual %s" % chat_rect):
		return
	if not _check(chat_mode.icon.resource_path.ends_with("chat-on.png") and mode.icon.resource_path.ends_with("work-off.png")
		and chat_rect.size == work_rect.size and is_equal_approx(chat_rect.end.x, work_rect.position.x),
		"Two equal capsule halves must touch and Chat selection must only swap art"):
		return
	mode.pressed.emit()
	await process_frame
	if not _check(not work.popup.visible and chats.get_active_chat().get("messages", []).is_empty()
		and chats.active_chat_id == empty_chat and draft.text == "Черновик не отправляется",
		"Selecting Work must not open another window or submit a draft before Send"):
		return
	var folder_picker := main.find_child("WorkFolderPicker", true, false) as Button
	var plus := main.find_child("ComposerMore", true, false) as MenuButton
	if not _check(not folder_picker.is_visible_in_tree() and plus.get_popup().get_item_index(117) >= 0,
		"Folder choice must appear in Plus only while Work is selected"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		plus.show_popup()
		await process_frame
		await RenderingServer.frame_post_draw
		if not _check(plus.get_popup().visible and root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-меню-плюса.png")) == OK,
			"Could not capture the live Plus menu"):
			return
		plus.get_popup().hide()
		await process_frame
	var work_send := main.find_child("ComposerActionButton", true, false) as Button
	work_send.pressed.emit()
	await process_frame
	if not _check(draft.text == "Черновик не отправляется" and stub.received.is_empty(),
		"Missing Work folder must preserve the draft and not run"):
		return
	var folder := ProjectSettings.globalize_path("user://inline-capture-fixture/Aurorafox")
	DirAccess.make_dir_recursive_absolute(folder)
	main.call("_set_inline_work_folder", empty_chat, folder)
	if not _check(folder_picker.is_visible_in_tree() and folder_picker.text == folder.get_file(), "Chip must display the actual folder name"):
		return
	await process_frame
	await process_frame
	var folder_strip := main.find_child("WorkFolderChip", true, false) as PanelContainer
	var folder_field := main.find_child("TrenvoqComposerField", true, false) as Control
	var unlink_button := main.find_child("UnlinkFolder", true, false) as Button
	if not _check(folder_strip.get_global_rect().position.y >= folder_field.get_global_rect().end.y
		and folder_strip.get_global_rect().position.y - folder_field.get_global_rect().end.y <= 5.0
		and not folder_field.is_ancestor_of(folder_strip)
		and folder_strip.get_theme_stylebox(&"panel") is StyleBoxEmpty
		and unlink_button.icon != null and unlink_button.icon.resource_path.ends_with("icon_work_folder_bright.svg")
		and unlink_button.text.is_empty()
		and folder_picker.get_global_rect().position.x - unlink_button.get_global_rect().end.x <= 2.0
		and unlink_button.size.x >= 22.0 and unlink_button.size.y >= 24.0,
		"Selected folder must sit below the field in a transparent strip with a clear icon and usable nearby unlink"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		draft.clear()
		await process_frame
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-выбрана-папка.png")) == OK,
			"Could not capture selected folder chip"):
			return
		draft.text = "Черновик не отправляется"
	folder_picker.pressed.emit()
	if not _check(main.get("_inline_folder_dialog") is FileDialog, "Clicking the folder name must open the change-folder dialog"):
		return
	(main.get("_inline_folder_dialog") as FileDialog).hide()
	var unlink := main.find_child("UnlinkFolder", true, false) as Button
	unlink.mouse_entered.emit()
	if not _check(unlink.icon == null and unlink.text == "×", "Hover must replace the folder icon with the unlink cross in the same slot"):
		return
	unlink.pressed.emit()
	if not _check(not folder_picker.is_visible_in_tree() and DirAccess.dir_exists_absolute(folder) and draft.text == "Черновик не отправляется",
		"Unlink must preserve the folder on disk and the unsent draft"):
		return
	main.call("_set_inline_work_folder", empty_chat, folder)
	work_send.pressed.emit()
	await process_frame
	if not _check(draft.text == "Черновик не отправляется" and stub.received.is_empty(),
		"Master stop must preserve the Work draft and not run"):
		return
	main.get_node("AutonomySettings").set_master_enabled(true)
	draft.text = "Составь короткий план проверки интерфейса"
	draft.text_changed.emit()
	work_send.pressed.emit()
	for i in range(6):
		await process_frame
	var inline_rows: Array = chats.get_chat(empty_chat).get("messages", [])
	var task_projects := stub.store.all_projects()
	var stored: Array = task_projects[0].get("tasks", []) if not task_projects.is_empty() else []
	if not _check(not work.popup.visible and chats.active_chat_id == empty_chat and draft.text.is_empty()
		and stub.received == "Составь короткий план проверки интерфейса" and inline_rows.size() == 2
		and inline_rows[1].get("content", "").begins_with("Проверочный результат")
		and FileAccess.file_exists(str(inline_rows[1].get("metadata", {}).get("work_file", "")))
		and not stored.is_empty() and stored[0].get("status") == AuroraWorkStore.STATE_COMPLETED,
		"Actual Send in Work mode must save the task and write its result in the originating chat and selected folder"):
		return
	var mode_symbol := main.find_child("CurrentModeSymbol", true, false) as TextureRect
	var mode_capsule := main.find_child("WelcomeModeCapsule", true, false) as Control
	if not _check(mode_symbol.is_visible_in_tree() and mode_symbol.texture.resource_path.ends_with("work-mode-label.png")
		and not mode_capsule.is_visible_in_tree() and mode_symbol.accessibility_name == "Работа"
		and mode_symbol.get_global_rect().position.y >= status.get_global_rect().end.y
		and mode_symbol.get_global_rect().position.y <= 54.0,
		"Started Work dialogue must show its compact label and symbol rather than the selector"):
		return
	var rendered_result := false
	for label in main.find_children("MessageContent", "RichTextLabel", true, false):
		if not label.is_queued_for_deletion() and (label as RichTextLabel).text.contains("Проверочный результат задачи."):
			rendered_result = true
	if not _check(rendered_result, "Rendered Work result must replace the progress bubble, not just update stored history"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-результат-работы-в-чате.png")) == OK,
			"Could not capture Inline Work result"):
			return
	if not _check(main.call("_load_welcome_work_mode") and chat_mode.icon.resource_path.ends_with("chat-off.png")
		and mode.icon.resource_path.ends_with("work-on.png"), "Work state must persist after returning to the draft"):
		return
	new_chat.pressed.emit()
	await process_frame
	await process_frame
	if not _check(chats.active_chat_id != empty_chat and not work.popup.visible
		and chat_mode.get_global_rect() == chat_rect and mode.get_global_rect() == work_rect
		and mode.icon.resource_path.ends_with("work-on.png"),
		"New Chat must retain the remembered Work selection without auto-opening it or changing geometry"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-новый-чат-выбрана-работа.png")) == OK,
			"Could not capture Work selection"):
			return
	chat_mode.pressed.emit()
	new_chat.pressed.emit()
	await process_frame
	if not _check(not main.call("_load_welcome_work_mode") and chat_mode.icon.resource_path.ends_with("chat-on.png")
		and mode.icon.resource_path.ends_with("work-off.png") and not folder_picker.is_visible_in_tree() and plus.get_popup().get_item_index(117) < 0, "Chat selection must be remembered and hide folder selection"):
		return
	draft.clear()
	draft.text_changed.emit()
	await process_frame
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-новый-чат-поле-по-центру.png")) == OK,
			"Could not capture new empty chat"):
			return
	var file_button := row.get_node("DesktopFileMenu") as MenuButton
	var edit_button := row.get_node("DesktopEditMenu") as MenuButton
	var edit_x := edit_button.position.x
	file_button.mouse_entered.emit()
	await process_frame
	await process_frame
	if not _check(file_button.get_theme_font("font").resource_path.ends_with("Jura-700.ttf")
		and is_equal_approx(edit_button.position.x, edit_x), "Hover font did not switch or shifted the next menu"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-верхняя-строка-наведение.png")) == OK, "Could not capture preview hover"):
			return
	file_button.mouse_exited.emit()
	if not _check(file_button.get_theme_font("font").resource_path.ends_with("Jura-500.ttf"), "Menu did not restore its idle font"):
		return
	var settings := main.get_node_or_null("SettingsOverlay") as AuroraSettingsOverlay
	var menu_x := file_button.get_global_rect().position.x
	settings.show_settings("general")
	await process_frame
	await process_frame
	var back := settings.popup.find_child("SettingsDoneButton", true, false) as Button
	var backdrop := settings.popup.find_child("SettingsWindowBackground", true, false) as Panel
	var surface := backdrop.get_theme_stylebox("panel") as StyleBoxFlat
	var fade := bar.find_child("PreviewSettingsHeaderFade", true, false) as TextureRect
	var ramp := fade.texture as GradientTexture2D
	if not _check(fade.visible and fade.get_parent().show_behind_parent and is_equal_approx(fade.size.x, root.get_visible_rect().size.x)
		and is_equal_approx(fade.size.y, bar.size.y) and ramp.gradient.sample(0.0).a == 0.0
		and ramp.gradient.sample(1.0) == surface.bg_color,
		"Settings fade must join the exact solid page fill across the whole title row"):
		return
	var navigation := settings.popup.find_child("SettingsNavigationPanel", true, false) as Control
	if not _check(settings.popup.visible and settings.popup.position.y == ceili(bar.get_global_rect().end.y)
		and settings.popup.size.y + settings.popup.position.y == roundi(root.get_visible_rect().end.y)
		and back != null and back.is_visible_in_tree() and back.get_global_rect().position.y < 16.0
		and file_button.get_global_rect().position.x < menu_x and navigation.get_theme_stylebox("panel") is StyleBoxEmpty
		and row.is_visible_in_tree() and surface.border_width_left == 1 and surface.border_width_right == 1 and surface.border_width_bottom == 1 and surface.border_width_top == 0,
		"Settings should keep its outer frame without a horizontal seam or internal navigation frame"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-настройки-под-меню.png")) == OK, "Could not capture preview Settings"):
			return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		var search := settings.popup.find_child("SettingsSearch", true, false) as LineEdit
		if not _check(search != null, "Settings Search missing"):
			return
		search.text = "ollama"
		search.text_changed.emit(search.text)
		await process_frame
		await process_frame
		var results := settings.popup.find_child("SettingsSearchResults", true, false) as Control
		await RenderingServer.frame_post_draw
		if not _check(results != null and results.is_visible_in_tree() and root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-поиск-в-настройках.png")) == OK,
			"Could not capture settings search results"):
			return
		search.clear()
		search.text_changed.emit("")
	back.pressed.emit()
	await process_frame
	await process_frame
	if not _check(not settings.popup.visible and not fade.visible and is_equal_approx(file_button.get_global_rect().position.x, menu_x), "Menu did not return to its chat position"):
		return
	var editor := main.get("input") as TextEdit
	var send := main.find_child("ComposerActionButton", true, false) as Button
	if not _check(editor != null and send != null, "The centered composer must use the live editor and send action"):
		return
	editor.text = "привет"
	editor.text_changed.emit()
	await process_frame
	if not _check(composer.get_global_rect().get_center().y < main.size.y * 0.57 and editor.text == "привет",
		"Typing a draft must leave the field in the centered welcome state"):
		return
	send.pressed.emit()
	var sent_rows: Array = []
	for attempt in range(24):
		await process_frame
		sent_rows = chats.get_active_chat().get("messages", [])
		if sent_rows.size() >= 2:
			break
	await process_frame
	if not _check(sent_rows.size() >= 2 and sent_rows[0].get("content", "") == "привет"
		and main.get("input") == editor and composer.get_global_rect().get_center().y > main.size.y * 0.75,
		"Sending through the live editor must preserve the editor and move it down once the conversation starts"):
		return
	var chat_scroll := main.find_child("MessageScroll", true, false) as ScrollContainer
	if not _check(mode_symbol.is_visible_in_tree() and mode_symbol.texture.resource_path.ends_with("chat-mode-label.png")
		and mode_symbol.accessibility_name == "Чат" and not chat_scroll.is_ancestor_of(mode_symbol)
		and not mode_capsule.is_visible_in_tree(),
		"Ordinary dialogue must show the owner's intact Chat graphic outside the scrolling message area"):
		return
	root.size = Vector2i(890, 560)
	await process_frame
	await process_frame
	if not _check(chat_wave.texture == wave_texture and chat_wave.get_global_rect() == main.get_global_rect()
		and not sidebar_art.visible and is_zero_approx(sidebar_surface.color.a),
		"Resize and sidebar toggles must not restore a separate wave segment"):
		return
	root.size = Vector2i(1050, 620)
	await process_frame
	await process_frame
	print("TRENVOQ_SINGLE_TITLEBAR_PREVIEW_PASS")
	quit(0)
