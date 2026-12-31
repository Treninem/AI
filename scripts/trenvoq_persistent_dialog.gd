extends RefCounted

## A borderless Window has a rectangular backing surface. Its skin must
## fill that rectangle, not borrow transparent corners or an outer shadow
## from a floating menu. Always duplicate: the source is shared by menus.
static func window_background_style(style: StyleBoxFlat) -> StyleBoxFlat:
	var window_style := style.duplicate() as StyleBoxFlat
	window_style.set_corner_radius_all(0)
	window_style.shadow_size = 0
	window_style.shadow_offset = Vector2.ZERO
	var color := window_style.bg_color
	color.a = 1.0
	window_style.bg_color = color
	window_style.draw_center = true
	return window_style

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
	# A borderless Window is rectangular even when a rounded panel is drawn
	# inside it. Fill its corners with the same opaque surface, without
	# mutating the caller's shared theme or any other control.
	background.add_theme_stylebox_override(&"panel", window_background_style(style))
	dialog.add_child(background)
	return dialog

static func open(dialog: Window, parent_window: Window, preferred: Vector2i, minimum_inside := Vector2i.ZERO, always_native := false) -> void:
	if dialog is PopupPanel:
		dialog.popup_centered()
		return
	if dialog.visible:
		dialog.grab_focus()
		return
	var room := (parent_window.size - Vector2i(40, 40)).max(Vector2i.ONE)
	var too_small := room.x < minimum_inside.x or room.y < minimum_inside.y
	dialog.force_native = always_native or (too_small and DisplayServer.get_name() != "headless")
	var native_surface := dialog.force_native or not parent_window.gui_embed_subwindows
	if native_surface and DisplayServer.get_name() != "headless":
		var screen := DisplayServer.screen_get_usable_rect(parent_window.current_screen)
		var screen_room := (screen.size - Vector2i(16, 16)).max(Vector2i.ONE)
		dialog.size = preferred.max(minimum_inside).min(screen_room) if too_small else preferred.min(screen_room)
		var origin := parent_window.position + (parent_window.size - dialog.size) / 2
		dialog.position = origin.clamp(screen.position, screen.position + screen.size - dialog.size)
	else:
		dialog.size = preferred.min(room)
		dialog.position = (parent_window.size - dialog.size) / 2
	dialog.show()
	dialog.grab_focus()
