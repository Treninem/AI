extends RefCounted
## Desktop menus. The host owns the title-row layout and the native window frame.

const Brand = preload("res://ui/display_brand.gd")
const DesktopLayout = preload("res://scripts/trenvoq_desktop_layout.gd")
const TITLE_POPUP_THEME: Theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")

enum Action {
	NEW_CHAT, ATTACH, WORK, SETTINGS, FOCUS_COMPOSER, SELECT_ALL, SIDEBAR, EVOLUTION, ABOUT,
	UNDO, REDO, CUT, COPY, PASTE, DELETE_SELECTION, ZOOM_IN, ZOOM_OUT, ZOOM_RESET,
	FULLSCREEN, SHORTCUTS,
}
const EDIT_ACTIONS := {
	Action.UNDO: "undo", Action.REDO: "redo", Action.CUT: "cut", Action.COPY: "copy",
	Action.PASTE: "paste", Action.DELETE_SELECTION: "delete", Action.SELECT_ALL: "select_all",
}
const LINE_EDIT_ACTIONS := {
	Action.UNDO: LineEdit.MENU_UNDO, Action.REDO: LineEdit.MENU_REDO, Action.CUT: LineEdit.MENU_CUT,
	Action.COPY: LineEdit.MENU_COPY, Action.PASTE: LineEdit.MENU_PASTE,
	Action.SELECT_ALL: LineEdit.MENU_SELECT_ALL,
}
const ZOOM_MIN := 0.75
const ZOOM_MAX := 1.35
const ZOOM_STEP := 0.10


static func install(row: HBoxContainer, main: Control) -> void:
	if not is_instance_valid(row) or not is_instance_valid(main):
		return
	if OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false)):
		return
	if row.get_node_or_null("DesktopFileMenu") != null:
		return

	var file := _menu(row, &"DesktopFileMenu", "Файл")
	file.add_item("Новый чат", Action.NEW_CHAT, KEY_MASK_CTRL | KEY_N)
	file.add_item("Прикрепить файлы…", Action.ATTACH)
	file.add_separator()
	file.add_item("Работа", Action.WORK)
	file.add_item("Настройки…", Action.SETTINGS, KEY_MASK_CTRL | KEY_COMMA)
	file.about_to_popup.connect(func() -> void:
		var busy := bool(main.get("request_busy")) or bool(main.get("file_processing_busy"))
		file.set_item_disabled(file.get_item_index(Action.NEW_CHAT), busy or not main.has_method(&"_new_chat"))
		file.set_item_disabled(file.get_item_index(Action.ATTACH), busy or not main.has_method(&"_open_file_dialog"))
		file.set_item_disabled(file.get_item_index(Action.WORK), _launcher(main, "WorkButton") == null)
		file.set_item_disabled(file.get_item_index(Action.SETTINGS), not main.has_method(&"_show_tools_info"))
	)
	file.id_pressed.connect(func(id: int) -> void:
		match id:
			Action.NEW_CHAT:
				_call_if_present(main, &"_new_chat")
			Action.ATTACH:
				_call_if_present(main, &"_open_file_dialog")
			Action.WORK:
				_open_launcher(main, "WorkButton")
			Action.SETTINGS:
				_call_if_present(main, &"_show_tools_info")
	)

	var edit := _menu(row, &"DesktopEditMenu", "Правка")
	edit.add_item("Отменить", Action.UNDO, KEY_MASK_CTRL | KEY_Z)
	edit.add_item("Повторить", Action.REDO, KEY_MASK_CTRL | KEY_Y)
	edit.add_separator()
	edit.add_item("Вырезать", Action.CUT, KEY_MASK_CTRL | KEY_X)
	edit.add_item("Скопировать", Action.COPY, KEY_MASK_CTRL | KEY_C)
	edit.add_item("Вставить", Action.PASTE, KEY_MASK_CTRL | KEY_V)
	edit.add_item("Удалить выделенное", Action.DELETE_SELECTION)
	edit.add_item("Выделить весь текст", Action.SELECT_ALL, KEY_MASK_CTRL | KEY_A)
	edit.add_separator()
	edit.add_item("Перейти к вводу", Action.FOCUS_COMPOSER)
	var context := {"editor": null}
	var viewport := main.get_viewport()
	var on_focus_changed := func(control: Control) -> void:
		if not is_instance_valid(main) or not is_instance_valid(row):
			return
		var previous = context.get("editor")
		if control != null and control != previous and not row.is_ancestor_of(control) and is_instance_valid(previous) and previous is RichTextLabel:
			previous.deselect()
		if (control is TextEdit or control is LineEdit or (control is RichTextLabel and control.selection_enabled)) and main.is_ancestor_of(control):
			context.editor = control
			# Switching focus from text to the title menu must not erase the selection.
			control.deselect_on_focus_loss_enabled = false
		elif control != null and not row.is_ancestor_of(control):
			context.editor = null
	viewport.gui_focus_changed.connect(on_focus_changed)
	main.tree_exiting.connect(func() -> void:
		if is_instance_valid(viewport) and viewport.gui_focus_changed.is_connected(on_focus_changed):
			viewport.gui_focus_changed.disconnect(on_focus_changed)
	, CONNECT_ONE_SHOT)
	edit.about_to_popup.connect(func():
		for action in EDIT_ACTIONS:
			edit.set_item_disabled(edit.get_item_index(action), not _can_edit(_editor(main, context), action))
		edit.set_item_disabled(edit.get_item_index(Action.FOCUS_COMPOSER), _composer(main) == null)
	)
	edit.id_pressed.connect(func(id: int):
		if id == Action.FOCUS_COMPOSER:
			var composer := _composer(main)
			if composer != null:
				composer.call_deferred("grab_focus")
		elif EDIT_ACTIONS.has(id):
			_run_edit(_editor(main, context), id)
	)

	var view := _menu(row, &"DesktopViewMenu", "Вид")
	view.add_check_item("Боковая панель", Action.SIDEBAR, KEY_MASK_CTRL | KEY_MASK_SHIFT | KEY_S)
	view.add_item("Управление развитием", Action.EVOLUTION)
	view.add_separator()
	view.add_item("Увеличить", Action.ZOOM_IN, KEY_MASK_CTRL | KEY_MASK_SHIFT | KEY_EQUAL)
	view.add_item("Уменьшить", Action.ZOOM_OUT, KEY_MASK_CTRL | KEY_MINUS)
	view.add_item("Фактический размер", Action.ZOOM_RESET, KEY_MASK_CTRL | KEY_0)
	view.add_separator()
	view.add_check_item("Полноэкранный режим", Action.FULLSCREEN, KEY_F11)
	view.about_to_popup.connect(func() -> void:
		var sidebar := _sidebar(row, main)
		var index := view.get_item_index(Action.SIDEBAR)
		view.set_item_disabled(index, sidebar == null)
		view.set_item_checked(index, sidebar != null and sidebar.visible)
		view.set_item_disabled(view.get_item_index(Action.EVOLUTION), _launcher(main, "EvolutionLauncher") == null)
		var window := main.get_window()
		view.set_item_checked(view.get_item_index(Action.FULLSCREEN), _fullscreen(window))
		view.set_item_disabled(view.get_item_index(Action.ZOOM_IN), window.content_scale_factor >= ZOOM_MAX - 0.001)
		view.set_item_disabled(view.get_item_index(Action.ZOOM_OUT), window.content_scale_factor <= ZOOM_MIN + 0.001)
		view.set_item_disabled(view.get_item_index(Action.ZOOM_RESET), is_equal_approx(window.content_scale_factor, 1.0))
	)
	view.id_pressed.connect(func(id: int) -> void:
		match id:
			Action.SIDEBAR:
				var sidebar := _sidebar(row, main)
				if sidebar != null:
					DesktopLayout.toggle_sidebar(main, sidebar)
			Action.EVOLUTION:
				_open_launcher(main, "EvolutionLauncher")
			Action.ZOOM_IN, Action.ZOOM_OUT, Action.ZOOM_RESET:
				_scale_window(main, id)
			Action.FULLSCREEN:
				var window := main.get_window()
				if _fullscreen(window):
					window.mode = int(window.get_meta(&"trenvoq_previous_window_mode", Window.MODE_WINDOWED))
				else:
					window.set_meta(&"trenvoq_previous_window_mode", window.mode)
					window.mode = Window.MODE_FULLSCREEN
	)

	var help := _menu(row, &"DesktopHelpMenu", "Справка")
	help.add_item("Сочетания клавиш", Action.SHORTCUTS, KEY_MASK_CTRL | KEY_SLASH)
	help.add_item("О программе", Action.ABOUT)
	help.id_pressed.connect(func(id: int) -> void:
		if id == Action.ABOUT:
			_open_about(main)
		elif id == Action.SHORTCUTS:
			_open_shortcuts(main)
	)

static func _editor(main: Control, context: Dictionary) -> Control:
	var candidate = context.get("editor")
	if is_instance_valid(candidate) and candidate.is_visible_in_tree():
		return candidate
	return _composer(main)


static func _can_edit(editor: Control, id: int) -> bool:
	if editor is RichTextLabel:
		match id:
			Action.COPY: return not editor.get_selected_text().is_empty()
			Action.SELECT_ALL: return editor.selection_enabled and not editor.get_parsed_text().is_empty()
		return false
	if not (editor is TextEdit or editor is LineEdit):
		return false
	if id == Action.COPY:
		return editor.has_selection()
	if id == Action.SELECT_ALL:
		return not editor.text.is_empty()
	if not editor.editable:
		return false
	match id:
		Action.UNDO: return editor.has_undo()
		Action.REDO: return editor.has_redo()
		Action.CUT, Action.DELETE_SELECTION: return editor.has_selection()
		Action.PASTE: return true
	return false


static func _run_edit(editor: Control, id: int) -> void:
	if not _can_edit(editor, id):
		return
	if editor is RichTextLabel:
		if id == Action.COPY:
			DisplayServer.clipboard_set(editor.get_selected_text())
		elif id == Action.SELECT_ALL:
			editor.select_all()
	elif editor is LineEdit:
		if id == Action.DELETE_SELECTION:
			editor.delete_text(editor.get_selection_from_column(), editor.get_selection_to_column())
		else:
			editor.get_menu().id_pressed.emit(LINE_EDIT_ACTIONS[id])
	else:
		var method := "delete_selection" if id == Action.DELETE_SELECTION else str(EDIT_ACTIONS[id])
		editor.call(method)
	editor.call_deferred("grab_focus")


static func _fullscreen(window: Window) -> bool:
	return window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


static func _scale_window(main: Control, id: int) -> void:
	var window := main.get_window()
	if id == Action.ZOOM_RESET:
		window.content_scale_factor = 1.0
	else:
		var step := ZOOM_STEP if id == Action.ZOOM_IN else -ZOOM_STEP
		window.content_scale_factor = clampf(snappedf(window.content_scale_factor + step, 0.01), ZOOM_MIN, ZOOM_MAX)
	# Preserve the minimum logical client area at the chosen zoom.
	var floor_size := Vector2(DesktopLayout.MIN_DESKTOP_WINDOW) * window.content_scale_factor
	window.min_size = Vector2i(ceili(floor_size.x), ceili(floor_size.y))
	if window.mode == Window.MODE_WINDOWED:
		window.size = window.size.max(window.min_size)
	main.call_deferred("_on_viewport_resized")


static func _open_shortcuts(main: Control) -> void:
	var dialog := main.get_node_or_null("TrenvoqShortcutsDialog") as AcceptDialog
	if dialog == null:
		dialog = AcceptDialog.new()
		dialog.name = "TrenvoqShortcutsDialog"
		dialog.title = "Сочетания клавиш"
		DesktopLayout.style_desktop_dialog(dialog)
		dialog.ok_button_text = "Закрыть"
		var scroll := ScrollContainer.new()
		scroll.name = "ShortcutHelpScroll"
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		var label := Label.new()
		label.name = "ShortcutHelpText"
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.text = "\n".join(PackedStringArray([
			"Сочетания клавиш", "",
			"Ctrl+N  Новый чат",
			"Enter  Отправить • Shift+Enter  Новая строка",
			"Ctrl+Z / Ctrl+Y  Отменить / повторить",
			"Ctrl+X / C / V / A  Вырезать / скопировать / вставить / выделить всё",
			"Ctrl+,  Настройки • Ctrl+Shift+S  Боковая панель",
			"Ctrl+Shift+= / Ctrl+- / Ctrl+0  Масштаб",
			"F11  Полноэкранный режим • Ctrl+/  Эта справка",
		]))
		scroll.add_child(label)
		dialog.add_child(scroll)
		main.add_child(dialog)
	var bounds := main.get_viewport_rect().size
	var size := Vector2i(mini(530, int(bounds.x) - 24), mini(285, int(bounds.y) - 24))
	var area := dialog.get_node("ShortcutHelpScroll") as ScrollContainer
	area.custom_minimum_size = Vector2(maxi(120, size.x - 40), maxi(100, size.y - 90))
	dialog.popup_centered(size)


static func _menu(row: HBoxContainer, stable_name: StringName, caption: String) -> PopupMenu:
	var button := MenuButton.new()
	button.name = stable_name
	button.text = caption
	button.accessibility_name = caption
	button.flat = true
	button.focus_mode = Control.FOCUS_ALL
	button.switch_on_hover = true
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.custom_minimum_size.y = 36.0
	row.add_child(button)
	var popup := button.get_popup()
	popup.theme = TITLE_POPUP_THEME
	return popup

static func _call_if_present(main: Control, method: StringName) -> void:
	if main.has_method(method):
		main.call(method)

static func _launcher(main: Control, node_name: String) -> BaseButton:
	var button := main.find_child(node_name, true, false) as BaseButton
	if button == null or button.disabled or button.pressed.get_connections().is_empty():
		return null
	return button

static func _open_launcher(main: Control, node_name: String) -> void:
	var button := _launcher(main, node_name)
	if button != null:
		button.pressed.emit()

static func _composer(main: Control) -> TextEdit:
	return main.find_child("MessageInput", true, false) as TextEdit

static func _sidebar(row: HBoxContainer, main: Control) -> Control:
	var sidebar := main.find_child("Sidebar", true, false) as Control
	# A host placed inside the sidebar must never hide its own recovery toggle.
	if sidebar == null or sidebar.is_ancestor_of(row):
		return null
	return sidebar

static func _open_about(main: Control) -> void:
	var about := main.get_node_or_null("TrenvoqAboutDialog") as AcceptDialog
	if about == null:
		about = AcceptDialog.new()
		about.name = "TrenvoqAboutDialog"
		about.title = "О программе %s" % Brand.DISPLAY_NAME
		about.dialog_text = "%s\nВерсия %s" % [
			Brand.DISPLAY_NAME,
			ProjectSettings.get_setting("application/config/version", ""),
		]
		about.ok_button_text = "Закрыть"
		main.add_child(about)
	about.popup_centered(Vector2i(320, 140))
