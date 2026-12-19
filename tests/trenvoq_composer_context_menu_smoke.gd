extends SceneTree

const MENU_THEME = preload("res://ui/themes/TrenvoqTitlePopup.tres")
const DRAFT := "Тестовый черновик"
var _failed := false

func _initialize() -> void:
	_run.call_deferred()

func _frames() -> void:
	for frame in 5:
		await process_frame

func _expect(condition: bool, detail: String) -> void:
	if not condition:
		_failed = true
		push_error(detail)

func _key(target: Viewport, key: Key, ctrl := false) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.ctrl_pressed = ctrl
		event.pressed = pressed
		target.push_input(event)

func _right_click(editor: TextEdit) -> void:
	var point := editor.get_global_rect().get_center()
	if DisplayServer.get_name() != "headless":
		root.warp_mouse(point)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_RIGHT
		event.position = point
		event.pressed = pressed
		root.push_input(event)

func _find_submenu(menu: PopupMenu, id: int) -> PopupMenu:
	var index := menu.get_item_index(id)
	return menu.get_item_submenu_node(index) if index >= 0 else null

func _labels(menu: PopupMenu, ids: Array) -> void:
	_expect(menu.theme == MENU_THEME and menu.has_theme_stylebox(&"panel"), "Popup must use the exact TRENVOQ dark-violet theme.")
	for id in ids:
		var index := menu.get_item_index(id)
		_expect(index >= 0, "Original menu action ID is missing: %s." % id)
		if index >= 0:
			var title := menu.get_item_text(index)
			var has_russian := false
			for i in title.length():
				var cp := title.unicode_at(i)
				if cp >= 0x0400 and cp <= 0x04FF:
					has_russian = true
					break
			_expect(has_russian, "The original menu action %s must have a Russian label, found: %s." % [id, title])

func _enter_item(popup: PopupMenu, id: int) -> void:
	popup.set_focused_item(popup.get_item_index(id))
	_key(root, KEY_ENTER)
	await _frames()

func _right_submenu(popup: PopupMenu, id: int) -> void:
	popup.set_focused_item(popup.get_item_index(id))
	_key(root, KEY_RIGHT)
	await _frames()

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.content_scale_size = Vector2i.ZERO
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await _frames()
	root.size = Vector2i(850, 620)
	var chats := main.get("chats") as ChatStore
	chats.create_chat("Контекстное меню")
	chats.add_message("user", "Проверка редактора")
	main.call("_render_active_chat")
	await _frames()
	var editor := main.get("input") as TextEdit
	var menu := editor.get_menu()
	var direction := _find_submenu(menu, TextEdit.MENU_SUBMENU_TEXT_DIR)
	var controls := _find_submenu(menu, TextEdit.MENU_SUBMENU_INSERT_UCC)
	if direction == null or controls == null:
		push_error("Must retain both native TextEdit submenus.")
		quit(1)
		return
	var root_items := [
		TextEdit.MENU_CUT, TextEdit.MENU_COPY, TextEdit.MENU_PASTE, TextEdit.MENU_SELECT_ALL,
		TextEdit.MENU_CLEAR, TextEdit.MENU_UNDO, TextEdit.MENU_REDO, TextEdit.MENU_SUBMENU_TEXT_DIR,
		TextEdit.MENU_DISPLAY_UCC, TextEdit.MENU_SUBMENU_INSERT_UCC,
	]
	if menu.get_item_index(TextEdit.MENU_EMOJI_AND_SYMBOL) >= 0:
		root_items.append(TextEdit.MENU_EMOJI_AND_SYMBOL)
	var direction_items := [TextEdit.MENU_DIR_INHERITED, TextEdit.MENU_DIR_AUTO, TextEdit.MENU_DIR_LTR, TextEdit.MENU_DIR_RTL]
	var control_items := range(TextEdit.MENU_INSERT_LRM, TextEdit.MENU_INSERT_SHY + 1)
	editor.text = DRAFT
	editor.grab_focus()
	_right_click(editor)
	await _frames()
	_expect(menu.visible, "Actual right-click must open the native editor PopupMenu.")
	_labels(menu, root_items)
	_labels(direction, direction_items)
	_labels(controls, control_items)
	for id in [TextEdit.MENU_CUT, TextEdit.MENU_COPY, TextEdit.MENU_PASTE, TextEdit.MENU_UNDO, TextEdit.MENU_REDO, TextEdit.MENU_SELECT_ALL]:
		_expect(menu.get_item_accelerator(menu.get_item_index(id)) != KEY_NONE, "A stock shortcut must remain on menu action %s." % id)
	await _right_submenu(menu, TextEdit.MENU_SUBMENU_TEXT_DIR)
	_expect(direction.visible, "The actual direction submenu must open.")
	await _enter_item(direction, TextEdit.MENU_DIR_RTL)
	_expect(editor.text_direction == Control.TEXT_DIRECTION_RTL, "Selecting native RTL must update TextEdit.")
	direction.hide()
	menu.hide()
	editor.grab_focus()
	_right_click(editor)
	await _frames()
	_expect(menu.visible and direction.is_item_checked(direction.get_item_index(TextEdit.MENU_DIR_RTL)), "Reopened menu must preserve its route/check state and localization.")
	_labels(menu, root_items)
	_labels(direction, direction_items)
	await _right_submenu(menu, TextEdit.MENU_SUBMENU_INSERT_UCC)
	_expect(controls.visible, "The actual control character submenu must open.")
	await _enter_item(controls, TextEdit.MENU_INSERT_LRM)
	_expect(editor.text.contains("\u200e"), "Native LRM command must insert the original control character.")
	controls.hide()
	menu.hide()
	editor.text = DRAFT
	editor.grab_focus()
	_key(root, KEY_A, true)
	await _frames()
	_expect(editor.get_selected_text() == DRAFT, "Ctrl+A still selects the composer draft.")
	if DisplayServer.get_name() != "headless":
		_key(root, KEY_C, true)
		await _frames()
		_expect(DisplayServer.clipboard_get() == DRAFT, "Ctrl+C still copies the draft.")
		_key(root, KEY_X, true)
		await _frames()
		_expect(editor.text.is_empty() and DisplayServer.clipboard_get() == DRAFT, "Ctrl+X still cuts the draft.")
		_key(root, KEY_V, true)
		await _frames()
		_expect(editor.text == DRAFT, "Ctrl+V still pastes the original draft.")
	editor.editable = false
	_right_click(editor)
	await _frames()
	_expect(menu.visible and menu.is_item_disabled(menu.get_item_index(TextEdit.MENU_CUT)) and menu.is_item_disabled(menu.get_item_index(TextEdit.MENU_PASTE))
		and not menu.is_item_disabled(menu.get_item_index(TextEdit.MENU_COPY)), "Read-only state must keep native disabled/available actions.")
	_labels(menu, root_items)
	if not _failed:
		print("TRENVOQ_COMPOSER_CONTEXT_MENU_OK right_click=true submenus=2 original_routes=true ru=true editable_guard=true clipboard=", DisplayServer.get_name() != "headless")
	menu.hide()
	main.queue_free()
	await _frames()
	quit(1 if _failed else 0)
