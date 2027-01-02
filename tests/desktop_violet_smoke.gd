extends SceneTree

class FakeVoice extends Node:
	signal start_ack(ok: bool)
	signal stop_ack(ok: bool)
	var settings := {}
	var bridge = null
	var starts := 0
	var stops := 0
	var playback_stops := 0
	func start_listening() -> bool:
		starts += 1
		return await start_ack
	func stop_listening() -> bool:
		stops += 1
		return await stop_ack
	func stop() -> void:
		playback_stops += 1
class FixtureOverlay extends "res://scripts/voice_overlay_compat.gd":
	var fake := FakeVoice.new()
	func _voice() -> Node:
		return fake
	func _ready() -> void:
		add_child(fake)
		await super._ready()


const THEME: Theme = preload("res://ui/themes/TrenvoqDesktop.tres")
const SURFACE := &"ChatSurface"

func _init() -> void:
	call_deferred("_run")

func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
	return condition

func _contrast(light: Color, dark: Color) -> float:
	return (light.srgb_to_linear().get_luminance() + 0.05) / (dark.srgb_to_linear().get_luminance() + 0.05)


func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.size = Vector2i(1280, 800)
	root.content_scale_size = root.size
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var old_overlay := main.get_node("VoiceOverlay")
	main.remove_child(old_overlay)
	old_overlay.free()
	var overlay := FixtureOverlay.new()
	overlay.name = "VoiceOverlay"
	main.add_child(overlay)
	root.add_child(main)
	for _frame in range(10):
		await process_frame
	overlay.set_process(false)
	if OS.get_name() != "Windows" and OS.get_environment("TRENVOQ_VIOLET_CAPTION_PREVIEW") == "1":
		if not preload("res://scripts/trenvoq_window_chrome_preview.gd").install(main):
			push_error("Could not install Windows caption preview")
			quit(1)
			return
		for i in range(8):
			await process_frame
	var title_row_initial := main.find_child("TrenvoqTitleRow", true, false) as Control
	var custom_caption := title_row_initial != null and title_row_initial.has_meta(&"trenvoq_chrome_installed")
	var canvas := main.find_child("ChatCanvas", true, false) as ColorRect
	var backdrop := main.find_child("TrenvoqDesktopBackground", true, false) as TextureRect
	var background := main.find_child("OwnerBackground", true, false) as TextureRect
	var composer := main.find_child("ComposerPanel", true, false) as PanelContainer
	var field := main.find_child("MessageInput", true, false) as TextEdit
	var send := main.find_child("ComposerActionButton", true, false) as Button
	var gear := main.find_child("SettingsButton", true, false) as Button
	var passed := _require(canvas != null and canvas.color.is_equal_approx(THEME.get_color(&"canvas", SURFACE)),
		"Desktop canvas must use the editable near-black palette")
	passed = _require(backdrop != null and backdrop.is_visible_in_tree() and backdrop.texture != null
		and backdrop.texture.resource_path == "res://assets/ui/trenvoq_desktop_background.png"
		and backdrop.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"Desktop must render the owner's original backdrop without intercepting interaction") and passed
	var sidebar_art := main.find_child("TrenvoqDesktopSidebar", true, false) as TextureRect
	passed = _require(sidebar_art != null and sidebar_art.texture != null and sidebar_art.get_index() == 0
		and sidebar_art.texture.resource_path == "res://assets/ui/trenvoq_desktop_sidebar.png"
		and sidebar_art.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"Sidebar art must stay behind interactive chat controls") and passed
	passed = _require(background != null and not background.visible and background.texture is AtlasTexture,
		"Desktop must hide, not remove, the original illustrated background") and passed
	var composer_style := composer.get_theme_stylebox(&"panel") if composer != null else null
	var transparent_composer := composer_style is StyleBoxEmpty or (composer_style is StyleBoxFlat and not (composer_style as StyleBoxFlat).draw_center)
	passed = _require(composer != null and transparent_composer
		and field != null and field.get_theme_stylebox(&"focus") is StyleBoxEmpty,
		"Approved welcome composer must remain transparent and preserve focus styling") and passed
	passed = _require(send != null and main.find_children("ComposerActionButton", "Button", true, false).size() == 1
		and not send.pressed.get_connections().is_empty(), "A single actual composer action must remain connected") and passed
	passed = _require(gear != null and gear.text.is_empty() and gear.icon != null
		and gear.accessibility_name == "Настройки" and not gear.pressed.get_connections().is_empty(),
		"Icon-only Settings must retain accessibility and the real handler") and passed
	var launcher := main.find_child("EvolutionLauncher", true, false) as Button
	passed = _require(launcher != null and gear != null and (main.find_child("SidebarContent", true, false) as Control).is_ancestor_of(gear)
		and (main.find_child("SidebarContent", true, false) as Control).is_ancestor_of(launcher)
		and not launcher.pressed.get_connections().is_empty(),
		"Evolution launcher must remain accessible without overlaying the composer") and passed
	var attach := main.find_child("AttachButton", true, false) as Button
	var mic := main.find_child("VoiceMicButton", true, false) as Button
	var field_frame := main.find_child("TrenvoqComposerField", true, false) as Control
	passed = _require(composer != null and transparent_composer
		and field_frame is PanelContainer and field != null and field_frame.is_ancestor_of(field)
		and (field_frame as PanelContainer).get_theme_stylebox(&"panel") is StyleBoxFlat
		and attach != null and field_frame.is_ancestor_of(attach) and not attach.visible
		and mic != null and field_frame.is_ancestor_of(mic)
		and send != null and field_frame.is_ancestor_of(send)
		and send.get_theme_stylebox(&"focus") is StyleBoxEmpty
		and attach.get_theme_stylebox(&"normal") is StyleBoxEmpty
		and attach.icon.resource_path.ends_with("icon_attachment.svg")
		and mic.icon.resource_path.ends_with("trenvoq_kit/icon_microphone.svg")
		and mic.get_theme_stylebox(&"focus") is StyleBoxEmpty and not field.placeholder_text.is_empty(),
		"Composer must use the transparent background and independent owner icons") and passed
	var wave := send
	var idle_action_rect := wave.get_global_rect()
	var idle_mic_rect := mic.get_global_rect()
	passed = _require(wave != null and wave.is_visible_in_tree() and wave.get_meta(&"composer_action_mode", "") == "voice"
		and wave.icon.resource_path.ends_with("/voice_assistant.png")
		and field_frame.get_global_rect().grow(1).encloses(wave.get_global_rect())
		and not wave.get_global_rect().intersects(mic.get_global_rect()),
		"Empty composer must expose separate live voice and dictation controls") and passed
	if wave != null:
		field.insert_text_at_caret("А")
		await process_frame
		await process_frame
		passed = _require(send.is_visible_in_tree() and send.get_meta(&"composer_action_mode", "") == "send"
			and field_frame.get_global_rect().grow(1).encloses(send.get_global_rect())
			and send.get_global_rect()==idle_action_rect and mic.get_global_rect()==idle_mic_rect
			and not mic.get_global_rect().intersects(send.get_global_rect()),
			"Text draft must show only Send beside the independent microphone") and passed
		passed = _require(send != null and send.icon is AtlasTexture
			and (send.icon as AtlasTexture).atlas.resource_path.ends_with("trenvoq_kit/icon_send.svg")
			and not send.pressed.get_connections().is_empty(),
			"Send action must be branded and remain connected") and passed
		overlay.toggle_live_voice()
		passed = _require(overlay.fake.starts == 0 and not overlay.is_live_voice_active(),
			"Text draft must not authorize capture") and passed
		field.clear()
		await process_frame
		passed = _require(wave.is_visible_in_tree() and wave.get_meta(&"composer_action_mode", "") == "voice",
			"Clearing the draft must restore the idle composer") and passed
		var draft_file := {"name": "Проверка.txt", "path": "", "kind": "text"}
		main.get("pending_attachments").append(draft_file)
		main.call("_refresh_attachment_bar")
		await process_frame
		await process_frame
		passed = _require(send.is_visible_in_tree() and send.get_meta(&"composer_action_mode", "") == "send"
			and not mic.get_global_rect().intersects(send.get_global_rect()) and absf(send.get_global_rect().position.x - mic.get_global_rect().end.x) <= 2.0,
			"File-only drafts must remain sendable in the shared action slot") and passed
		overlay.toggle_live_voice()
		passed = _require(overlay.fake.starts == 0 and overlay.live_response_token().is_empty(),
			"File-only draft must not authorize capture") and passed
		main.get("pending_attachments").clear()
		main.call("_refresh_attachment_bar")
		await process_frame
		var status := main.find_child("MainStatus", true, false) as Label
		wave.pressed.emit()
		passed = _require(overlay.fake.starts == 1 and overlay.live_response_token().is_empty()
			and status.text.contains("Запускаю"),
			"Pending backend acknowledgement is not microphone readiness") and passed
		overlay.fake.start_ack.emit(false)
		await process_frame
		passed = _require(status.text.contains("Не удалось") and not overlay.is_live_voice_active()
			and overlay.live_response_token().is_empty(),
			"Negative backend acknowledgement must not pretend to begin a session") and passed
		wave.pressed.emit()
		passed = _require(overlay.fake.starts == 2 and overlay.live_response_token().is_empty(),
			"Explicit new click must await the new acknowledgement") and passed
		overlay.fake.start_ack.emit(true)
		await process_frame
		passed = _require(overlay.is_live_voice_active() and not overlay.live_response_token().is_empty()
			and status.text.contains("включён"),
			"Only explicit positive acknowledgement makes the authorized session ready") and passed
		field.insert_text_at_caret("А")
		await process_frame
		await process_frame
		passed = _require(not overlay.is_live_voice_active() and overlay.live_response_token().is_empty()
			and send.is_visible_in_tree() and send.get_meta(&"composer_action_mode", "") == "stop" and send.disabled and overlay.fake.stops == 1,
			"Typing must revoke readiness and keep the shared Stop visible pending backend confirmation") and passed
		overlay.fake.stop_ack.emit(true)
		await process_frame
		passed = _require(send.is_visible_in_tree() and send.get_meta(&"composer_action_mode", "") == "send" and not wave.disabled
			and send.get_global_rect()==idle_action_rect and mic.get_global_rect()==idle_mic_rect,
			"Confirmed stop must restore only Send in the shared action slot") and passed
		field.clear()
		await process_frame
	if field != null:
		var plus_action := main.find_child("ComposerMore", true, false) as Button
		var hint_timer := field.get_node_or_null("TrenvoqComposerHintTimer") as Timer
		var initial_hint := field.placeholder_text
		passed = _require(plus_action != null and hint_timer != null and not hint_timer.is_stopped()
			and field.get_theme_color(&"font_placeholder_color").a < 0.7
			and absf(plus_action.get_global_rect().position.x - field_frame.get_global_rect().position.x - 4.0) <= 1.0
			and not attach.is_visible_in_tree() and plus_action.get_theme_stylebox(&"hover") is StyleBoxEmpty
			and plus_action.get_global_rect().end.x <= field.get_global_rect().position.x,
			"Compose actions must be compact and the idle hint translucent") and passed
		if hint_timer != null:
			hint_timer.timeout.emit()
			passed = _require(field.placeholder_text != initial_hint and field.text.is_empty(),
				"The next hint must not become message text") and passed
		var original_height := field.custom_minimum_size.y
		var field_height := field_frame.get_global_rect().size.y
		passed = _require(original_height <= 34.0 and field_height <= 46.0,
			"One-line field should be compact at rest") and passed
		var bottom := field_frame.get_global_rect().end.y
		var last_height := field_height
		for lines in range(2, 8):
			field.insert_text_at_caret(("Первая строка" if lines == 2 else "") + "\nСтрока %d" % lines)
			await process_frame
			await process_frame
			var rect := field_frame.get_global_rect()
			passed = _require(field.placeholder_text.is_empty() and hint_timer.is_stopped(),
				"Hints must stop while a draft is present") and passed
			passed = _require(absf(rect.end.y - bottom) <= 1.0
				and (rect.size.y > last_height if lines <= 6 else is_equal_approx(rect.size.y, last_height)),
				"Composer must grow upwards up to six visible lines, then scroll") and passed
			last_height = rect.size.y
		field.clear()
		await process_frame
		await process_frame
		passed = _require(is_equal_approx(field.custom_minimum_size.y, original_height)
			and not field.placeholder_text.is_empty() and not hint_timer.is_stopped(),
			"Composer must shrink after clearing the draft") and passed
	var today := Time.get_date_string_from_system()
	var yesterday := Time.get_date_string_from_unix_time(Time.get_unix_time_from_datetime_string(today + "T00:00:00") - 86400)
	var prior_date_count := main.find_children("TrenvoqDayLabel", "Label", true, false).size()
	for stamp in ["2026-11-12", yesterday, today, today]:
		main.call("_add_message_card", {"role": "user", "content": "Проверка дат", "time": stamp + "T12:00:00"})
	var date_names: Array[String] = []
	for date_label in main.find_children("TrenvoqDayLabel", "Label", true, false).slice(prior_date_count):
		date_names.append((date_label as Label).text)
	passed = _require(date_names == ["12.11.26", "Вчера", "Сегодня"],
		"Chat groups must use real dates and not repeat the same day") and passed
	main.call("_add_message_card", {"role": "user", "content": "Да"})
	main.call("_add_message_card", {"role": "user", "content": "Проверка длинного сообщения. ".repeat(24)})
	main.call("_add_message_card", {"role": "assistant", "content": "Да"})
	main.call("_add_message_card", {"role": "assistant", "content": "Проверка многострочного ответа. ".repeat(24)})
	await process_frame
	await process_frame
	var sizing := main.find_children("MessageCard", "PanelContainer", true, false)
	if sizing.size() >= 4:
		var short_user := sizing[-4] as Control
		var long_user := sizing[-3] as Control
		var short_ai := sizing[-2] as Control
		var long_ai := sizing[-1] as Control
		passed = _require(short_user.size.x < long_user.size.x and short_user.size.y < long_user.size.y
			and short_ai.size.x < long_ai.size.x and short_ai.size.y < long_ai.size.y,
			"Both user and assistant cards must change width and height with text") and passed
	else:
		passed = _require(false, "Missing adaptive cards") and passed
	var actions := main.find_child("ComposerMore", true, false) as MenuButton
	var account_menu := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	passed = _require(actions != null and field_frame.is_ancestor_of(actions) and actions.get_popup().get_item_index(3) >= 0 and actions.get_popup().item_count == 2 and actions.get_popup().get_item_index(2) == -1
		and account_menu != null and account_menu.get_popup().item_count == 3
		and account_menu.get_popup().is_item_separator(0) and account_menu.get_popup().get_item_index(1) >= 0 and account_menu.get_popup().get_item_index(2) >= 0,
		"Composer and profile actions must open real option lists") and passed
	var sidebar_search := main.find_child("TrenvoqSidebarSearch", true, false) as Control
	var sidebar_account := main.find_child("TrenvoqSidebarAccount", true, false) as Control
	var sidebar_new := main.find_child("NewChatButton", true, false) as Control
	var account_label := main.find_child("DesktopAccountButton", true, false) as Button
	var account_text_width := account_label.get_theme_font(&"font").get_string_size(account_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, account_label.get_theme_font_size(&"font_size")).x if account_label != null else 0.0
	var footer := main.find_child("TrenvoqSidebarFooter", true, false) as Control
	var sidebar_bounds := (main.find_child("Sidebar", true, false) as Control).get_global_rect()

	passed = _require(sidebar_search != null and sidebar_account != null and sidebar_new != null and footer != null
		and root.get_visible_rect().encloses(sidebar_search.get_global_rect()) and root.get_visible_rect().encloses(footer.get_global_rect())
		and sidebar_bounds.grow(3).encloses(sidebar_search.get_global_rect()) and sidebar_bounds.grow(3).encloses(footer.get_global_rect())
		and footer.is_ancestor_of(sidebar_account) and sidebar_new.size.x < 140.0
		and account_label != null and account_label.size.x >= account_text_width
		and account_menu.get_theme_stylebox(&"normal") is StyleBoxEmpty
		and not gear.visible,
		"Search and combined account/update footer must fit the sidebar; new chat stays compact") and passed

	var message_list := main.find_child("MessageList", true, false) as Control
	var day := main.find_child("TrenvoqDaySeparator", true, false) as Control
	passed = _require(day != null and message_list != null and day.get_parent() == message_list,
		"Date separator must be part of the scrolling transcript") and passed
	var drawer := main.find_child("Sidebar", true, false) as Control
	var rail := main.find_child("TrenvoqSidebarIconRail", true, false) as PanelContainer
	var toggle := main.find_child("DesktopSidebarToggle", true, false) as Button
	var title_bar := main.find_child("TrenvoqTitleBar", true, false) as Control
	var lane := main.find_child("TrenvoqSidebarLane", true, false) as Control
	var toggle_in_place := title_bar.get_global_rect().encloses(toggle.get_global_rect()) if custom_caption else toggle.get_global_rect().position.is_equal_approx(lane.get_global_rect().position + Vector2(5, 12))
	passed = _require(drawer != null and toggle != null and title_bar != null and lane != null
		and drawer.get_global_rect().position.y >= title_bar.get_global_rect().end.y - 2.0
		and toggle_in_place
		and toggle.get_global_rect().end.y <= sidebar_new.get_global_rect().position.y,
		"Sidebar must remain clear of the actual title controls and new chat action") and passed
	if toggle != null and drawer != null:
		var wide := lane.size.x
		var initial_icon := toggle.icon
		var initial_center := toggle.get_global_rect().get_center()
		var initial_mic := mic.get_global_rect().get_center()
		var initial_send := send.get_global_rect().get_center()
		var initial_composer_left_offset := field_frame.get_global_rect().position.x - lane.get_global_rect().end.x
		field.text = "Несохранённый черновик"
		toggle.pressed.emit()
		for frame in range(5):
			await process_frame
		passed = _require(not drawer.visible and toggle.is_visible_in_tree() and rail != null and rail.is_visible_in_tree() and lane.size.x == 42.0 and rail.size.x == 36.0
			and toggle.icon == initial_icon and toggle.tooltip_text == "Развернуть боковую панель"
			and (title_bar.get_global_rect().encloses(toggle.get_global_rect()) if custom_caption else absf(toggle.get_global_rect().get_center().x - rail.get_global_rect().get_center().x) <= 0.5)
			and root.get_visible_rect().encloses(rail.get_global_rect())
			and root.get_visible_rect().encloses(field_frame.get_global_rect())
			and root.get_visible_rect().encloses(mic.get_global_rect())
			and root.get_visible_rect().encloses(send.get_global_rect())
			and field.text == "Несохранённый черновик" and not sidebar_new.is_visible_in_tree(),
			"Collapsed sidebar must preserve the draft and expose its rail and composer") and passed

		var rail_buttons := rail.find_children("SidebarIcon*", "Button", true, false)
		passed = _require(rail_buttons.size() == 4 and rail.find_child("SidebarIconNewChat",true,false)!=null and rail.find_child("SidebarIconSearch",true,false)!=null and rail.find_child("SidebarIconHistory",true,false)!=null and rail.find_child("SidebarIconProfile",true,false)!=null, "Rail must keep the four approved shortcuts; update is conditional") and passed
		for node in rail_buttons:
			var shortcut := node as Button
			passed = _require(shortcut.is_visible_in_tree() and shortcut.text.is_empty()
				and shortcut.icon != null and not shortcut.tooltip_text.is_empty()
				and not shortcut.pressed.get_connections().is_empty()
				and rail.get_global_rect().encloses(shortcut.get_global_rect())
				and absf(shortcut.get_global_rect().get_center().x - rail.get_global_rect().get_center().x) <= 0.5, "Broken rail shortcut") and passed
		var search_shortcut := rail.find_child("SidebarIconSearch", true, false) as Button
		search_shortcut.pressed.emit()
		for frame in range(5):
			await process_frame
		var search_entry := main.find_child("ChatSearch", true, false) as LineEdit
		passed = _require(drawer.visible and search_entry.has_focus() and field.text == "Несохранённый черновик",
			"Search shortcut must reopen and focus the real search field") and passed
		toggle.pressed.emit()
		for frame in range(5):
			await process_frame
		toggle.pressed.emit()
		for frame in range(5):
			await process_frame
		passed = _require(drawer.visible and lane.size.x == wide and sidebar_new.is_visible_in_tree()
			and not rail.visible and toggle.icon == initial_icon and toggle.tooltip_text == "Свернуть боковую панель"
			and toggle.get_global_rect().get_center().is_equal_approx(initial_center),
			"The same button must reopen the sidebar at its original width") and passed
		field.clear()
	var title_row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	var file_menu := main.find_child("DesktopFileMenu", true, false) as MenuButton
	var view_menu := main.find_child("DesktopViewMenu", true, false) as MenuButton
	var plus := main.find_child("ComposerMore", true, false) as MenuButton
	passed = _require(title_row != null and file_menu != null and view_menu != null
		and title_row.is_ancestor_of(view_menu) and plus != null,
		"Desktop needs the working title menu and composer actions from the reference") and passed
	for name in ["DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		var title_button := main.find_child(name, true, false) as MenuButton
		var popup := title_button.get_popup()
		var base := popup.get_theme_stylebox(&"panel", &"PopupMenu") as StyleBoxFlat
		var highlight := popup.get_theme_stylebox(&"hover", &"PopupMenu") as StyleBoxFlat
		passed = _require(base != null and highlight != null and base.bg_color.b > base.bg_color.r
			and base.bg_color.a == 1.0 and base.border_width_left == 1
			and popup.get_theme_icon(&"checked", &"PopupMenu").resource_path.ends_with("/menu_checked.svg")
			and popup.get_theme_icon(&"unchecked", &"PopupMenu").resource_path.ends_with("/menu_unchecked.svg")
			and _contrast(popup.get_theme_color(&"font_color", &"PopupMenu"), base.bg_color) >= 7.0
			and _contrast(popup.get_theme_color(&"font_hover_color", &"PopupMenu"), highlight.bg_color) >= 7.0
			and _contrast(popup.get_theme_color(&"font_accelerator_color", &"PopupMenu"), highlight.bg_color) >= 4.5
			and _contrast(popup.get_theme_color(&"font_disabled_color", &"PopupMenu"), base.bg_color) >= 4.5,
			"Title popup must be opaque violet and keep labels readable: " + name) and passed
	if view_menu != null:
		var popup := view_menu.get_popup()
		var evolution_found := false
		for i in popup.item_count:
			if popup.get_item_text(i) == "Управление развитием":
				evolution_found = true
				popup.id_pressed.emit(popup.get_item_id(i))
				await process_frame
				var surface := main.get_node_or_null("EvolutionRuntime/UserControlSurface")
				var dialog := surface.get("_popup") as Window if surface != null else null
				passed = _require(dialog != null and dialog.visible,
					"View menu must open the real Evolution confirmation surface") and passed
				if dialog != null:
					dialog.hide()
		passed = _require(evolution_found, "View menu must expose Управление развитием") and passed
	var store := main.get("chats") as ChatStore
	var chat_id := store.create_chat("Проверка папок")
	main.call("_refresh_chat_list")
	await process_frame
	var chat_menu: MenuButton
	for action_node in main.find_children("ChatRowMenu", "MenuButton", true, false):
		if str(action_node.get_parent().get_meta(&"chat_id", "")) == chat_id:
			chat_menu = action_node as MenuButton
			break
	if chat_menu != null:
		chat_menu.get_popup().id_pressed.emit(3)
		await process_frame
	var folder_dialog := main.get("_chat_edit_panel") as PanelContainer
	var field_folder := main.find_child("ChatFolderName", true, false) as LineEdit
	passed = _require(folder_dialog != null and field_folder != null and folder_dialog.visible,
		"Chat actions must open a real folder editor") and passed
	if field_folder != null and folder_dialog != null:
		field_folder.text = "Интерфейс"
		folder_dialog.find_child("ChatEditSave",true,false).pressed.emit()
		await process_frame
		await process_frame
		store.load_all()
		var heading := main.find_child("ChatFolderHeading", true, false) as Button
		var folder_rows := main.find_child("ChatFolderRows", true, false) as VBoxContainer
		passed = _require(store.get_chat(chat_id).get("folder") == "Интерфейс"
			and heading != null and folder_rows != null and folder_rows.get_child_count() == 1,
			"Folder assignment must persist and display in the sidebar") and passed
		if heading != null and folder_rows != null:
			heading.pressed.emit()
			passed = _require(not folder_rows.visible, "Chat folder must collapse") and passed
		store.set_chat_folder(chat_id, "")
		passed = _require(not store.get_chat(chat_id).has("folder"),
			"Removing the folder label must preserve the chat") and passed
	var first_category := main.find_child("SettingsNav_general", true, false) as Button
	var second_category := main.find_child("SettingsNav_voice", true, false) as Button
	passed = _require(first_category != null and second_category != null
		and first_category.get_theme_color(&"font_color") != second_category.get_theme_color(&"font_color"),
		"Selected Settings category must keep its own visible state") and passed
	for role in ["user", "assistant"]:
		main.call("_add_message_card", {"role": role, "content": "Проверка оформления"})
		var cards := main.find_children("MessageCard", "PanelContainer", true, false)
		var card := cards.back() as PanelContainer if not cards.is_empty() else null
		var key := &"user_message" if role == "user" else &"assistant_message"
		passed = _require(card != null and (card.get_theme_stylebox(&"panel") == THEME.get_stylebox(key, SURFACE) if role=="user" else card.get_theme_stylebox(&"panel") is StyleBoxEmpty),
			"Dynamically added %s message must use its desktop style" % role) and passed

	main.queue_free()
	await process_frame
	if passed:
		print("TRENVOQ_DESKTOP_VIOLET_SMOKE_OK")
	quit(0 if passed else 1)
