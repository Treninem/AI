extends SceneTree

const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")

func _init() -> void:
	call_deferred("_run")

func _square(panel: StyleBoxFlat) -> bool:
	return panel.corner_radius_top_left == 0 and panel.corner_radius_top_right == 0 and panel.corner_radius_bottom_left == 0 and panel.corner_radius_bottom_right == 0

func _run() -> void:
	var original := StyleBoxFlat.new()
	original.bg_color = Color("#171024")
	original.set_corner_radius_all(13)
	original.set_border_width_all(1)
	var window := PersistentDialog.create(root, "Тест", Vector2i(320, 220), original)
	var background := window.get_node("DesktopDialogBackground") as Panel
	var style := background.get_theme_stylebox(&"panel") as StyleBoxFlat
	if not (_square(style) and style.bg_color == original.bg_color and style.border_width_left == 1 and original.corner_radius_top_left == 13 and style != original):
		push_error("Persistent dialog surface or caller theme changed unexpectedly")
		quit(1)
		return
	var dialog := AcceptDialog.new()
	root.add_child(dialog)
	Layout.style_desktop_dialog(dialog)
	var accept_style := dialog.theme.get_stylebox(&"panel", &"AcceptDialog") as StyleBoxFlat
	var normal := dialog.theme.get_stylebox(&"normal", &"Button") as StyleBoxFlat
	if not (_square(accept_style) and normal.corner_radius_top_left == 7):
		push_error("Accept dialog corner policy invalid")
		quit(1)
		return
	window.free()
	dialog.free()
	print("TRENVOQ_DESKTOP_DIALOG_SURFACE_1601_OK")
	quit(0)
