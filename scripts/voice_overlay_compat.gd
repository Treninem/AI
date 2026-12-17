extends "res://scripts/voice_overlay.gd"

func _apply_button(button: Button, accent: bool) -> void:
	var main := get_parent()
	if main != null and main.has_method("_uses_violet_desktop") and bool(main.call("_uses_violet_desktop")):
		preload("res://scripts/trenvoq_desktop_layout.gd").apply_frameless_icon(
			button, preload("res://assets/ui/trenvoq_kit/icon_microphone.svg"), Vector2(37, 32), accent)
		return
	var border := Color(0.30, 0.34, 0.46, 0.6)
	if accent:
		border = Color(0.27, 0.83, 1.0, 0.68)
	button.add_theme_stylebox_override("normal", _style(Color(0.055, 0.066, 0.10, 0.96), border))
	button.add_theme_stylebox_override("hover", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.38, 0.83, 1.0, 0.78)))
	button.add_theme_stylebox_override("pressed", _style(Color(0.14, 0.11, 0.22, 1.0), Color(0.66, 0.54, 1.0, 0.85)))
	button.add_theme_stylebox_override("focus", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.66, 0.54, 1.0, 0.85)))
	button.add_theme_color_override("font_color", Color("eef5ff"))
	button.expand_icon = false
	button.clip_text = true
