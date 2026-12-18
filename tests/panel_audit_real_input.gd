extends "res://tests/ui_real_input_smoke.gd"

func _click_text(node: Node, title: String) -> bool:
	var button := _button_by_text(node, title)
	if not await _ensure_target_in_scroll(button, title):
		return false
	return await _real_click(button, title)

func _capture_panel(label: String, size: Vector2i) -> void:
	var output := OS.get_environment("TRENVOQ_PANEL_SCREENSHOTS")
	if output.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image != null and not image.is_empty():
		var result := image.save_png(output.path_join("%s-%dx%d.png" % [label, size.x, size.y]))
		if result != OK:
			push_warning("Could not save panel preview: " + error_string(result))

func _outside_keeps_open(window: Window, size: Vector2i, label: String) -> bool:
	var point := Vector2(6.0, size.y * 0.63)
	if Rect2(Vector2(window.position), Vector2(window.size)).has_point(point):
		return _fail("Outside test point overlaps the " + label + " window", 30)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	Input.parse_input_event(motion)
	await process_frame
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = point
		click.global_position = point
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		Input.parse_input_event(click)
		await process_frame
	await create_timer(0.10).timeout
	if not window.visible:
		return _fail("Outside click dismissed " + label, 31)
	print("TRENVOQ_OUTSIDE_CLICK_PERSISTS %s %dx%d" % [label, size.x, size.y])
	return true

func _settings_blank_keeps_open(window: Window, size: Vector2i) -> bool:
	var bounds := Rect2i(window.position, window.size)
	if not window.is_embedded() or bounds != Rect2i(root.get_visible_rect()):
		return _fail("Settings must fill the embedded application viewport", 30)
	var content := window.find_child("SettingsRoot", true, false) as Control
	var margin := content.get_parent() as MarginContainer if content != null else null
	if margin == null:
		return _fail("Settings screen margin not found", 42)
	# The desktop pane fills the app, so there is no outside point.
	# Click the visible left gutter within the margin, outside its content.
	var gutter := margin.get_theme_constant(&"margin_left")
	var local := margin.get_global_rect().position + Vector2(gutter * 0.5, margin.size.y * 0.63)
	if gutter < 2 or not Rect2(Vector2.ZERO, Vector2(window.size)).has_point(local) or content.get_global_rect().has_point(local):
		return _fail("No noninteractive Settings gutter at the pointer test point", 43)
	var point := window.get_screen_transform() * local
	await _move_pointer(point)
	await _click_at(point)
	if not window.visible:
		return _fail("Blank click dismissed full-window Settings", 31)
	print("TRENVOQ_SETTINGS_BLANK_CLICK_PERSISTS %dx%d" % [size.x, size.y])
	return true

func _assert_chat_restored(main: Control, chat_id: String, draft: String, scroll_value: int) -> bool:
	var chats := main.get("chats") as ChatStore
	var input := main.get("input") as TextEdit
	var scroll := main.get("message_scroll") as ScrollContainer
	return (chats.active_chat_id == chat_id and input.text == draft and scroll.scroll_vertical == scroll_value) or _fail("Returning from Settings lost chat, draft or scroll", 44)

# Visibility alone cannot distinguish reopening the initial tab from restoring
# the page that launched the dialog. Do not select Tools again in the test:
# the next click must be possible without manual navigation.
func _returned_to_tools(settings: AuroraSettingsOverlay, label: String) -> bool:
	if not await _wait_visible(settings.popup, "Return from " + label):
		return false
	var tools_page := settings.popup.find_child("SettingsPage_tools", true, false) as Control
	if tools_page == null or not tools_page.is_visible_in_tree():
		return _fail("Returning from %s did not restore Settings → Tools" % label, 41)
	print("TRENVOQ_SETTINGS_ROUTE_RESTORED %s" % label)
	return true

func _run_size(packed: PackedScene, size: Vector2i) -> bool:
	var main := await _instantiate(packed, size)
	var chats := main.get("chats") as ChatStore
	var chat_id := chats.create_chat("Settings return pointer fixture")
	for i in range(28):
		chats.add_message("user", "Строка для проверки прокрутки %d" % i)
	main.call("_render_active_chat")
	var input := main.get("input") as TextEdit
	var draft := "Черновик после настроек"
	input.text = draft
	await process_frame
	await process_frame
	var scroll := main.get("message_scroll") as ScrollContainer
	scroll.scroll_vertical = 64
	await process_frame
	var scroll_value := scroll.scroll_vertical
	if scroll_value <= 0 or scroll_value >= scroll.get_v_scroll_bar().max_value - scroll.get_v_scroll_bar().page:
		return _fail("Chat fixture must scroll to a real interior offset", 45)
	var settings := await _open_tools_real(main)
	if settings == null:
		return false
	if not await _settings_blank_keeps_open(settings.popup, size):
		return false
	if not await _click_text(settings.popup, "Открыть базу знаний"):
		return false
	var knowledge := main.get_node("KnowledgeBase") as KnowledgeBaseOverlay
	if not await _wait_visible(knowledge.popup, "Knowledge popup"):
		return false
	if not await _assert_window_inside(knowledge.popup, size, "Knowledge popup") or not await _outside_keeps_open(knowledge.popup, size, "Knowledge"):
		return false
	await process_frame
	await process_frame
	await _capture_panel("Knowledge", size)
	if not await _click_text(knowledge.popup, "Обновить"):
		return false
	if not await _click_text(knowledge.popup, "Добавить файлы…"):
		return false
	if not await _wait_visible(knowledge.file_picker, "Knowledge file picker"):
		return false
	knowledge.file_picker.hide()
	knowledge.popup.grab_focus()
	await process_frame
	await process_frame
	knowledge.call("_set_import_busy", true)
	await process_frame
	await process_frame
	if not await _click_text(knowledge.popup, "Остановить после текущего файла"):
		return false
	var cancelled := knowledge.find_child("KnowledgeCancelImportButton", true, false) as Button
	if not cancelled.disabled:
		return _fail("cancel button may be pressed again", 20)
	knowledge.call("_set_import_busy", false)
	if not await _real_click(knowledge.find_child("KnowledgeCloseButton", true, false), "Knowledge done"):
		return false
	if not await _returned_to_tools(settings, "Knowledge"):
		return false
	if not await _real_click(settings.popup.find_child("SettingsDoneButton", true, false), "Вернуться в приложение"):
		return false
	if settings.popup.visible or not _assert_chat_restored(main, chat_id, draft, scroll_value):
		return false
	var file_menu := main.find_child("DesktopFileMenu", true, false) as MenuButton
	if not await _real_click(file_menu, "Файл") or not await _click_popup_item(file_menu.get_popup(), "Файл", "Работа", 1):
		return false
	var work := main.get_node("WorkOverlay")
	var popup: Window = work.get("popup")
	if not await _wait_visible(popup, "Work") or not await _outside_keeps_open(popup, size, "Work"):
		return false
	if not await _real_click(popup.find_child("WorkNewProjectButton", true, false), "New Work project"):
		return false
	var title: LineEdit = work.get("title_edit")
	var instructions: TextEdit = work.get("instructions_edit")
	title.text = "UI Test Test Workspace"
	instructions.text = "Private offline test instructions"
	if not await _click_text(popup, "Сохранить инструкции"):
		return false
	var store = work.get("manager").store
	if store.get_active_project().get("instructions", "") != instructions.text:
		return _fail("Work instructions not saved in local store", 21)
	if not await _click_text(popup, "Добавить файлы"):
		return false
	var picker: FileDialog = work.get("file_dialog")
	if not await _wait_visible(picker, "Work file picker"):
		return false
	picker.hide()
	popup.grab_focus()
	await process_frame
	if not popup.visible:
		return _fail("Work window was hidden when file selection ended", 26)
	var prompt: TextEdit = work.get("prompt_edit")
	prompt.text = ""
	if not await _click_text(popup, "Запустить задачу"):
		return false
	var status: Label = work.get("status_label")
	if status.text != "Сначала опиши задачу":
		return _fail("Empty Work validation absent", 22)
	var results: TextEdit = work.get("result_edit")
	results.text = "Existing project prior result (UI fixture)"
	if not await _real_click(popup.find_child("WorkNewProjectButton", true, false), "New blank Work project"):
		return false
	if not results.text.is_empty():
		return _fail("Work displayed a previous project result in a new project", 25)
	await _capture_panel("Work", size)
	if not await _click_text(popup, "Закрыть"):
		return false
	if popup.visible or settings.popup.visible:
		return _fail("Work opened from File must return to the application, not Settings", 46)
	settings = await _open_tools_real(main)
	if settings == null:
		return false
	for target: Array in [["Настроить компьютерный режим", "ComputerOverlay", "Готово"], ["Открыть API и интеграции", "ApiSettings", "Закрыть"]]:
		if not await _click_text(settings.popup, target[0]):
			return false
		var nested := main.get_node(str(target[1])).get("popup") as Window
		if not await _wait_visible(nested, target[1]):
			return false
		if not await _assert_window_inside(nested, size, target[1]) or not await _outside_keeps_open(nested, size, target[1]):
			return false
		await _capture_panel(target[1], size)
		if not await _click_text(nested, target[2]):
			return false
		if not await _returned_to_tools(settings, str(target[1])):
			return false
	for key: String in ["general", "voice", "files", "autonomy", "developer", "account", "updates"]:
		if not await _real_click(settings.popup.find_child("SettingsNav_" + key, true, false), "Settings tab " + key):
			return false
		var page := settings.popup.find_child("SettingsPage_" + key, true, false) as Control
		if not page.is_visible_in_tree() or not await _assert_window_inside(settings.popup, size, "Settings " + key):
			return _fail("Settings page did not show within window: " + key, 23)
		await _capture_panel("Settings-" + key, size)
		if key == "general" and _button_by_text(page, "Показать ресурсные пределы") != null:
			return _fail("Resource limits leaked into ordinary Settings", 36)
		if key == "developer":
			if not await _click_text(page, "Показать ресурсные пределы") or not await _click_text(page, "Скрыть ресурсные пределы"):
				return false
			for advanced: String in ["SettingsWebLimitsToggle", "SettingsCoreWaitToggle"]:
				var fold := page.find_child(advanced, true, false) as Button
				var advanced_details := page.find_child(advanced + "Details", true, false) as Control
				if advanced_details == null or advanced_details.visible or not await _ensure_target_in_scroll(fold, advanced):
					return _fail("Developer limits must be available and folded: " + advanced, 37)
				if not await _real_click(fold, advanced + " open") or not advanced_details.visible:
					return _fail("Could not expand " + advanced, 38)
				if not await _real_click(fold, advanced + " close") or advanced_details.visible:
					return _fail("Could not collapse " + advanced, 39)
			var toggle := settings.popup.find_child("SettingsFileLimitsToggle", true, false) as Button
			var details := settings.popup.find_child("SettingsFileLimitsToggleDetails", true, false) as Control
			if details == null or details.visible or not await _ensure_target_in_scroll(toggle, "File limits"):
				return _fail("File limits should start collapsed", 32)
			if not await _real_click(toggle, "Show File Intelligence limits") or not details.visible:
				return _fail("File limits did not expand", 33)
			var exact_limit := false
			for field in details.find_children("*", "SpinBox", true, false):
				var row := field.get_parent()
				if row.get_child(0) is Label and row.get_child(0).text == "Текст по умолчанию, символов":
					exact_limit = field.value == 160000 and field.custom_arrow_step == 1000
			if not exact_limit:
				return _fail("Displayed default file text limit was rounded", 34)
			if not await _real_click(toggle, "Hide File Intelligence limits") or details.visible:
				return _fail("File limits did not collapse", 35)
		elif key == "files":
			if page.find_child("SettingsFileLimitsToggle", true, false) != null:
				return _fail("Developer parser limits leaked into ordinary Settings", 40)
			if not await _click_text(settings.popup, "Добавить папку"):
				return false
			if not await _wait_visible(settings.project_picker, "Settings folder picker"):
				return false
			settings.project_picker.hide()
			await process_frame
			if not settings.popup.visible:
				return _fail("Settings must remain open after folder chooser cancels", 29)
	for toggle_title: String in ["Автоматически проверять обновления", "Автоматически скачивать проверенные обновления", "Автоматически применять проверенные обновления"]:
		var toggle := _button_by_text(settings.popup, toggle_title) as CheckButton
		if toggle.button_pressed and not await _click_text(settings.popup, toggle_title):
			return false
		if toggle.button_pressed:
			return _fail("Updater toggle did not change: " + toggle_title, 24)
	if not await _real_click(settings.popup.find_child("SettingsDoneButton", true, false), "Settings done"):
		return false
	if settings.popup.visible or not _assert_chat_restored(main, chat_id, draft, scroll_value):
		return false
	if not await _open_settings_from_account(main):
		return false
	if not await _wait_visible(settings.popup, "Settings before Escape"):
		return false
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	Input.parse_input_event(escape)
	await process_frame
	await create_timer(0.10).timeout
	if settings.popup.visible:
		return _fail("Escape did not leave Settings", 28)
	if not _assert_chat_restored(main, chat_id, draft, scroll_value):
		return false
	escape = InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	Input.parse_input_event(escape)
	main.queue_free()
	await process_frame
	return true

func _run() -> void:
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false)
	var packed := load("res://main.tscn") as PackedScene
	if packed == null:
		_fail("main.tscn could not be loaded", 16)
		return
	if not await _run_size(packed, Vector2i(1440, 900)):
		return
	if not await _run_size(packed, Vector2i(960, 640)):
		return
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", false)
	print("TRENVOQ_PANEL_REAL_INPUT_OK wide_and_compact settings knowledge work update_preferences")
	quit(0)
