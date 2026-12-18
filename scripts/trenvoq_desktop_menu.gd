extends RefCounted
## Desktop menus. The host owns the title-row layout and the native window frame.

const Brand = preload("res://ui/display_brand.gd")
const DesktopLayout = preload("res://scripts/trenvoq_desktop_layout.gd")

enum Action { NEW_CHAT, ATTACH, WORK, SETTINGS, FOCUS_COMPOSER, SELECT_ALL, SIDEBAR, EVOLUTION, ABOUT }

static func install(row: HBoxContainer, main: Control) -> void:
	if not is_instance_valid(row) or not is_instance_valid(main):
		return
	if OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false)):
		return
	if row.get_node_or_null("DesktopFileMenu") != null:
		return

	var file := _menu(row, &"DesktopFileMenu", "Файл")
	file.add_item("Новый чат", Action.NEW_CHAT)
	file.add_item("Прикрепить файлы…", Action.ATTACH)
	file.add_separator()
	file.add_item("Работа", Action.WORK)
	file.add_item("Настройки…", Action.SETTINGS)
	file.about_to_popup.connect(func() -> void:
		file.set_item_disabled(file.get_item_index(Action.NEW_CHAT), not main.has_method(&"_new_chat"))
		file.set_item_disabled(file.get_item_index(Action.ATTACH), not main.has_method(&"_open_file_dialog"))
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
	edit.add_item("Перейти к вводу", Action.FOCUS_COMPOSER)
	edit.add_item("Выделить весь текст", Action.SELECT_ALL)
	edit.about_to_popup.connect(func() -> void:
		var composer := _composer(main)
		edit.set_item_disabled(edit.get_item_index(Action.FOCUS_COMPOSER), composer == null)
		edit.set_item_disabled(edit.get_item_index(Action.SELECT_ALL), composer == null or composer.text.is_empty())
	)
	edit.id_pressed.connect(func(id: int) -> void:
		var composer := _composer(main)
		if composer == null:
			return
		composer.grab_focus()
		if id == Action.SELECT_ALL:
			composer.select_all()
	)

	var view := _menu(row, &"DesktopViewMenu", "Вид")
	view.add_check_item("Боковая панель", Action.SIDEBAR)
	view.add_item("Evolution Engine", Action.EVOLUTION)
	view.about_to_popup.connect(func() -> void:
		var sidebar := _sidebar(row, main)
		var index := view.get_item_index(Action.SIDEBAR)
		view.set_item_disabled(index, sidebar == null)
		view.set_item_checked(index, sidebar != null and sidebar.visible)
		view.set_item_disabled(view.get_item_index(Action.EVOLUTION), _launcher(main, "EvolutionLauncher") == null)
	)
	view.id_pressed.connect(func(id: int) -> void:
		match id:
			Action.SIDEBAR:
				var sidebar := _sidebar(row, main)
				if sidebar != null:
					DesktopLayout.toggle_sidebar(main, sidebar)
			Action.EVOLUTION:
				_open_launcher(main, "EvolutionLauncher")
	)

	var help := _menu(row, &"DesktopHelpMenu", "Справка")
	help.add_item("О программе", Action.ABOUT)
	help.id_pressed.connect(func(id: int) -> void:
		if id == Action.ABOUT:
			_open_about(main)
	)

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
	return button.get_popup()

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
