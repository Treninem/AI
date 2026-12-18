extends RefCounted

## Settings surfaces are windows rather than menus: focus going back to
## the chat or to a file chooser must not dismiss them.
static func create(parent: Node, title: String, preferred: Vector2i, style: StyleBoxFlat) -> Window:
	var dialog := Window.new()
	dialog.title = title
	dialog.size = preferred
	dialog.visible = false
	dialog.borderless = true
	dialog.wrap_controls = false
	dialog.close_requested.connect(dialog.hide)
	parent.add_child(dialog)
	var background := Panel.new()
	background.name = "DesktopDialogBackground"
	background.add_to_group("desktop_popup_background")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.add_theme_stylebox_override(&"panel", style)
	dialog.add_child(background)
	return dialog

static func open(dialog: Window, parent_window: Window, preferred: Vector2i) -> void:
	if dialog is PopupPanel:
		dialog.popup_centered()
		return
	var room := (parent_window.size - Vector2i(40, 40)).max(Vector2i.ONE)
	dialog.size = preferred.min(room)
	var offset := (parent_window.size - dialog.size) / 2
	dialog.position = offset if parent_window.gui_embed_subwindows and not dialog.force_native else parent_window.position + offset
	dialog.show()
	dialog.grab_focus()
