extends SceneTree

func _init() -> void:
	call_deferred("_run")

func _fail(message: String, code: int) -> bool:
	push_error(message)
	quit(code)
	return false

func _button_by_text(node: Node, text: String) -> Button:
	if node == null:
		return null
	if node is Button and (node as Button).text == text:
		return node as Button
	for child in node.get_children():
		var found := _button_by_text(child, text)
		if found != null:
			return found
	return null

func _wait_visible(window: Window, label: String, timeout_seconds := 8.0) -> bool:
	if window == null:
		return _fail("Window missing: " + label, 2)
	var left := timeout_seconds
	while left > 0.0:
		if window.visible:
			return true
		await create_timer(0.08).timeout
		left -= 0.08
	return _fail("Window did not become visible after real input: " + label, 3)

func _control_screen_center(control: Control) -> Vector2:
	var local_center := control.size * 0.5
	return control.get_viewport().get_screen_transform() * control.get_global_transform_with_canvas() * local_center

func _nearest_scroll_container(control: Control) -> ScrollContainer:
	var current := control.get_parent()
	while current != null:
		if current is ScrollContainer:
			return current as ScrollContainer
		current = current.get_parent()
	return null

func _ensure_target_in_scroll(control: Control, label: String) -> bool:
	if control == null:
		return _fail("Scrollable target missing: " + label, 17)
	var scroll := _nearest_scroll_container(control)
	if scroll == null:
		return true
	var target_rect := control.get_global_rect()
	var viewport_rect := scroll.get_global_rect()
	if viewport_rect.has_point(target_rect.get_center()):
		return true
	var current_scroll := float(scroll.scroll_vertical)
	var relative_y := target_rect.position.y - viewport_rect.position.y + current_scroll
	var centered_y := relative_y - maxf(8.0, (viewport_rect.size.y - target_rect.size.y) * 0.5)
	scroll.scroll_vertical = maxi(0, int(centered_y))
	await process_frame
	await process_frame
	target_rect = control.get_global_rect()
	viewport_rect = scroll.get_global_rect()
	if not viewport_rect.has_point(target_rect.get_center()):
		return _fail("Scrollable target did not enter viewport: " + label, 18)
	print("UI_REAL_SCROLL %s scroll=%d" % [label, scroll.scroll_vertical])
	return true

func _move_pointer(position: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = position
	motion.global_position = position
	Input.parse_input_event(motion)
	await process_frame
	await create_timer(0.03).timeout


func _click_at(position: Vector2) -> void:
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	down.position = position
	down.global_position = position
	down.pressed = true
	Input.parse_input_event(down)
	await process_frame

	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.button_mask = 0
	up.position = position
	up.global_position = position
	up.pressed = false
	Input.parse_input_event(up)
	await process_frame
	await create_timer(0.10).timeout


func _real_click(button: Button, label: String) -> bool:
	if button == null:
		return _fail("Real-input target missing: " + label, 4)
	if button.disabled or not button.is_visible_in_tree():
		return _fail("Real-input target unavailable: " + label, 5)
	if button.size.x < 2.0 or button.size.y < 2.0:
		return _fail("Real-input target has invalid hit area: " + label, 6)

	var received := {"pressed": false}
	var listener := func(): received["pressed"] = true
	button.pressed.connect(listener)

	var position := _control_screen_center(button)
	await _move_pointer(position)
	await _click_at(position)

	if is_instance_valid(button) and button.pressed.is_connected(listener):
		button.pressed.disconnect(listener)
	if not bool(received["pressed"]):
		return _fail("Pointer dispatch did not hit intended control: " + label, 7)
	print("UI_REAL_CLICK %s position=%s" % [label, str(position)])
	return true

func _instantiate(packed: PackedScene, size: Vector2i) -> Control:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", true)
	root.wrap_controls = false
	root.min_size = Vector2i(1, 1)
	root.size = size
	root.content_scale_size = size
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.gui_embed_subwindows = true
	var main := packed.instantiate() as Control
	root.add_child(main)
	await create_timer(1.3).timeout
	root.wrap_controls = false
	root.min_size = Vector2i(1, 1)
	root.size = size
	await process_frame
	await process_frame
	return main

func _open_settings_from_account(main: Control) -> bool:
	var dropdown := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	var opener: Button = dropdown
	if dropdown == null:
		return _fail("Desktop account menu missing", 23)
	if not dropdown.is_visible_in_tree():
		opener = main.find_child("SidebarIconProfile", true, false) as Button
	if not await _real_click(opener, "Меню аккаунта"):
		return false
	var popup := dropdown.get_popup()
	return await _click_popup_item(popup, "Меню аккаунта", "Настройки", 0)

func _click_popup_item(popup: PopupMenu, menu_label: String, item_label: String, rows_after: int) -> bool:
	if not await _wait_visible(popup, menu_label):
		return false
	await process_frame # Let the sidebar finish positioning the account popup.
	if not popup.is_embedded():
		return _fail(menu_label + " is not embedded in the pointer test viewport", 24)
	var item_index := popup.item_count - 1 - rows_after
	if item_index < 0 or popup.get_item_text(item_index) != item_label or popup.is_item_disabled(item_index):
		return _fail("Expected enabled item in %s: %s" % [menu_label, item_label], 25)

	# PopupMenu items are not Control nodes. Derive their center from the
	# bottom panel margin and actual font/icon metrics of the trailing rows.
	var panel := popup.theme.get_stylebox(&"panel", &"PopupMenu")
	var font := popup.theme.get_font(&"font", &"PopupMenu")
	var font_size := popup.theme.get_font_size(&"font_size", &"PopupMenu")
	var separation := popup.theme.get_constant(&"v_separation", &"PopupMenu")
	var y := float(popup.size.y) - panel.get_margin(SIDE_BOTTOM)
	for row in range(popup.item_count - 1, item_index - 1, -1):
		if popup.is_item_separator(row):
			return _fail("Unexpected separator after " + item_label, 26)
		var height := font.get_height(font_size)
		var icon := popup.get_item_icon(row)
		if icon != null:
			var icon_width_limit := popup.get_item_icon_max_width(row)
			var scale := minf(1.0, float(icon_width_limit) / maxf(1.0, icon.get_width())) if icon_width_limit > 0 else 1.0
			height = maxf(height, icon.get_height() * scale)
		y -= (height * 0.5 if row == item_index else height + separation)
	var position := popup.get_screen_transform() * Vector2(popup.size.x * 0.5, y)
	var activated := {"index": -1}
	var listener := func(index: int): activated["index"] = index
	popup.index_pressed.connect(listener, CONNECT_ONE_SHOT)
	await _move_pointer(position)
	await _click_at(position)
	if popup.visible or int(activated["index"]) != item_index:
		return _fail("Pointer did not activate %s → %s" % [menu_label, item_label], 27)
	print("UI_REAL_CLICK %s → %s position=%s" % [menu_label, item_label, str(position)])
	return true


func _open_tools_real(main: Control) -> AuroraSettingsOverlay:
	var settings := main.get_node_or_null("SettingsOverlay") as AuroraSettingsOverlay
	if settings == null:
		_fail("SettingsOverlay missing in real-input smoke", 8)
		return null
	if not settings.popup.visible and not await _open_settings_from_account(main):
		return null
	if not await _wait_visible(settings.popup, "SettingsPopup"):
		return null
	var tools := settings.popup.find_child("SettingsNav_tools", true, false) as Button
	if not await _real_click(tools, "Настройки → Инструменты"):
		return null
	return settings

func _assert_window_inside(window: Window, size: Vector2i, label: String) -> bool:
	if window == null or not window.visible:
		return _fail(label + " is not visible", 9)
	if window.size.x <= 0 or window.size.y <= 0 or window.size.x > size.x or window.size.y > size.y:
		return _fail("%s geometry exceeds viewport: %s vs %s" % [label, str(window.size), str(size)], 10)
	return true

func _exercise_work(main: Control, size: Vector2i) -> bool:
	var file_menu := main.find_child("DesktopFileMenu", true, false) as MenuButton
	if not await _real_click(file_menu, "Файл"):
		return false
	if not await _click_popup_item(file_menu.get_popup(), "Файл", "Работа", 1):
		return false
	var work_popup := main.find_child("AuroraWorkPopup", true, false) as Window
	if not await _wait_visible(work_popup, "AuroraWorkPopup"):
		return false
	if not _assert_window_inside(work_popup, size, "Work popup"):
		return false
	var task_scroll := work_popup.find_child("WorkTaskScroll", true, false) as ScrollContainer
	if task_scroll == null or not task_scroll.is_visible_in_tree():
		return _fail("Compact-safe Work task scroll is missing", 11)
	var close := _button_by_text(work_popup, "Закрыть")
	if not await _real_click(close, "Работа → Закрыть"):
		return false
	return true

func _exercise_computer(main: Control, size: Vector2i) -> bool:
	var settings := await _open_tools_real(main)
	if settings == null:
		return false
	var open_computer := _button_by_text(settings.popup, "Настроить компьютерный режим")
	if not await _ensure_target_in_scroll(open_computer, "Инструменты → Настроить компьютерный режим"):
		return false
	if not await _real_click(open_computer, "Инструменты → Настроить компьютерный режим"):
		return false
	var standalone := main.find_child("ComputerAgentPopup", true, false) as Window
	var computer_popup: Window = settings.popup
	await process_frame
	if standalone == null or standalone.visible or computer_popup.find_child("SettingsInlineSurface", true, false) == null:
		return _fail("Computer mode did not open inside Settings", 12)
	if not _assert_window_inside(computer_popup, size, "Computer popup"):
		return false
	var enabled := computer_popup.find_child("ComputerAgentToggle", true, false) as CheckButton
	var automatic := computer_popup.find_child("ComputerAgentAuto", true, false) as CheckButton
	if enabled == null or automatic == null:
		return _fail("Computer permission controls missing", 12)
	if enabled.button_pressed or ComputerClient.computer_control_enabled():
		return _fail("Computer permission must remain default OFF", 13)
	if not automatic.disabled:
		return _fail("Computer auto-chain must stay disabled while permission is OFF", 14)
	if not await _ensure_target_in_scroll(enabled, "Компьютерный режим → доступ ON"):
		return false
	if not await _real_click(enabled, "Компьютерный режим → доступ ON"):
		return false
	if not enabled.button_pressed or not ComputerClient.computer_control_enabled():
		return _fail("Computer permission toggle did not propagate process-wide ON", 19)
	if automatic.disabled:
		return _fail("Computer auto-chain must become available after explicit permission", 20)
	if not await _real_click(enabled, "Компьютерный режим → доступ OFF"):
		return false
	if enabled.button_pressed or ComputerClient.computer_control_enabled():
		return _fail("Computer permission toggle did not propagate process-wide OFF", 21)
	if not automatic.disabled:
		return _fail("Computer auto-chain must disable again with permission OFF", 22)
	var done := _button_by_text(computer_popup, "← Назад к настройкам")
	if not await _real_click(done, "Компьютерный режим → Назад"):
		return false
	return true

func _run_size(packed: PackedScene, size: Vector2i) -> bool:
	var main := await _instantiate(packed, size)
	if main == null:
		return _fail("Main scene instantiate failed", 15)
	if size.x <= 960:
		var dropdown := main.find_child("DesktopAccountMenu", true, false) as MenuButton
		if dropdown != null and dropdown.is_visible_in_tree():
			var toggle := main.find_child("DesktopSidebarToggle", true, false) as Button
			if not await _real_click(toggle, "Свернуть боковую панель"):
				return false
		var compact_profile := main.find_child("SidebarIconProfile", true, false) as Button
		if compact_profile == null or not compact_profile.is_visible_in_tree():
			return _fail("Compact account profile button is unavailable", 28)
	if not await _exercise_work(main, size):
		return false
	if not await _exercise_computer(main, size):
		return false
	main.queue_free()
	await process_frame
	return true

func _run() -> void:
	var packed := load("res://main.tscn") as PackedScene
	if packed == null:
		_fail("main.tscn could not be loaded", 16)
		return
	if not await _run_size(packed, Vector2i(1440, 900)):
		return
	if not await _run_size(packed, Vector2i(960, 640)):
		return
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", false)
	print("AURORA_UI_REAL_INPUT_OK wide_and_compact work computer permission_on_off")
	quit(0)
