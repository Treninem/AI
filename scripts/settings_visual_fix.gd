class_name AuroraSettingsVisualFix
extends Node

const BUNDLED_CORE_NOTE := "Ядро TRENVOQ AI встроено в приложение"

func _ready() -> void:
	call_deferred("_apply")

func _apply() -> void:
	for _i in range(5):
		await get_tree().process_frame
	var main := get_parent()
	if main == null:
		return
	var overlay := main.get_node_or_null("SettingsOverlay")
	if overlay == null:
		return
	var popup = overlay.get("popup")
	if not popup is Window:
		return
	var panel := popup as Window
	if panel is PopupPanel:
		(panel as PopupPanel).add_theme_stylebox_override("panel", _panel_style())
		(panel as PopupPanel).transparent_bg = false
	if overlay.has_method("_fit_popup"):
		overlay.call("_fit_popup")
	_hide_legacy_model_management(panel)
	_fix_mobile_navigation(panel)
	if overlay.has_method("_compact_controls") and not _is_mobile_layout():
		overlay.call("_compact_controls", overlay.get("page_stack"))
	_apply_controls(panel)
	# Generic visual normalization must not flatten the selected state of
	# the category navigation. Ask the settings controller to repaint it last.
	if overlay.has_method("_select_page"):
		var pages = overlay.get("page_stack")
		var indices = overlay.get("nav_indices")
		if pages is TabContainer and indices is Dictionary:
			var current_key := "general"
			for key in indices.keys():
				if int(indices[key]) == pages.current_tab:
					current_key = str(key)
					break
			overlay.call("_select_page", current_key)

func _hide_legacy_model_management(panel: Window) -> void:
	# Bundled AuroraFox Core is the normal self-contained product path. New UI
	# does not create a model-management button at all; this guard only neutralizes
	# a legacy/compatibility control if an older overlay injects one at runtime.
	for node in panel.find_children("*", "Button", true, false):
		var button := node as Button
		var normalized := button.text.to_lower()
		var legacy_model_control := (
			button.name == "ModelSetupButton"
			or normalized.contains("локальные модели")
			or normalized.contains("gguf")
			or (normalized.contains("модел") and normalized.contains("измен"))
		)
		if legacy_model_control:
			button.visible = false
			button.disabled = true
			button.focus_mode = Control.FOCUS_NONE
			button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Keep a truthful built-in-Core fallback description available if a future
	# compatibility layout exposes an otherwise-empty Core status label.
	var core_status := panel.find_child("CoreStatus", true, false) as Label
	if core_status != null and core_status.text.strip_edges().is_empty():
		core_status.text = BUNDLED_CORE_NOTE

func _is_mobile_layout() -> bool:
	return OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))

func _fix_mobile_navigation(panel: Window) -> void:
	if not _is_mobile_layout():
		return
	# Current mobile settings use one OptionButton selector. Keep this legacy
	# ribbon guard only for older compatibility layouts; it must never create one.
	var scroll := panel.find_child("SettingsMobileNavigationScroll", true, false) as ScrollContainer
	var nav := panel.find_child("SettingsMobileNavigation", true, false) as HFlowContainer
	if scroll == null or nav == null:
		return

	scroll.custom_minimum_size.y = 52
	scroll.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	nav.custom_minimum_size = Vector2(930, 46)
	nav.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	nav.add_theme_constant_override("h_separation", 7)
	nav.add_theme_constant_override("v_separation", 0)

	var widths := {
		"SettingsNav_general": 132.0,
		"SettingsNav_voice": 112.0,
		"SettingsNav_files": 168.0,
		"SettingsNav_autonomy": 154.0,
		"SettingsNav_tools": 144.0,
		"SettingsNav_updates": 146.0
	}
	for child in nav.get_children():
		if child is Button:
			var button := child as Button
			button.custom_minimum_size = Vector2(float(widths.get(button.name, 140.0)), 44)
			button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			button.clip_text = false

func _apply_controls(node: Node) -> void:
	for child in node.get_children():
		if child is Window:
			continue
		if child is Label:
			var label := child as Label
			if not _is_mobile_layout() and not label.has_theme_font_size_override("font_size"):
				label.add_theme_font_size_override("font_size", 14)
			label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.42))
			label.add_theme_constant_override("shadow_offset_x", 1)
			label.add_theme_constant_override("shadow_offset_y", 1)
		elif child is LineEdit:
			var line := child as LineEdit
			line.add_theme_stylebox_override("normal", _input_style(false))
			line.add_theme_stylebox_override("focus", _input_style(true))
			line.add_theme_color_override("font_color", Color("f4f7ff"))
			line.add_theme_color_override("font_placeholder_color", Color("#b7a8cc"))
		elif child is TextEdit:
			var edit := child as TextEdit
			edit.add_theme_stylebox_override("normal", _input_style(false))
			edit.add_theme_stylebox_override("focus", _input_style(true))
			edit.add_theme_color_override("font_color", Color("f4f7ff"))
			edit.add_theme_color_override("font_placeholder_color", Color("#b7a8cc"))
		elif child is Button:
			var button := child as Button
			if button.has_meta(&"settings_compact") or button.has_meta(&"settings_action_label"): continue
			if not _is_mobile_layout() and (button.name.begins_with("SettingsNav_") or button.name.begins_with("SettingsSearchResult") or button.name == &"SettingsDoneButton"):
				continue
			if not _is_mobile_layout():
				button.add_theme_font_size_override("font_size", 13)
			if not button.name.begins_with("SettingsNav_") and not _is_mobile_layout():
				button.add_theme_stylebox_override("normal", _button_style(Color("#211334"), Color("#68468c")))
				button.add_theme_stylebox_override("hover", _button_style(Color("#34204e"), Color("#a477da")))
				button.add_theme_stylebox_override("pressed", _button_style(Color("#3a1c60"), Color("#c38bea")))
				button.add_theme_stylebox_override("focus", _button_style(Color(0.10, 0.08, 0.18, 1.0), Color("#cd9aff")))
				button.add_theme_color_override("font_color", Color("#f4edf9"))
				button.add_theme_color_override("font_hover_color", Color("#fff9ff"))
				button.add_theme_color_override("font_pressed_color", Color("#fff9ff"))
			elif not button.name.begins_with("SettingsNav_"):
				button.add_theme_stylebox_override("normal", _button_style(Color(0.058, 0.064, 0.105, 1.0), Color(0.28, 0.44, 0.68, 0.66)))
				button.add_theme_stylebox_override("hover", _button_style(Color(0.105, 0.08, 0.19, 1.0), Color(0.48, 0.77, 1.0, 0.90)))
				button.add_theme_stylebox_override("pressed", _button_style(Color(0.14, 0.07, 0.22, 1.0), Color(0.66, 0.53, 1.0, 0.94)))
				button.add_theme_stylebox_override("focus", _button_style(Color(0.10, 0.08, 0.18, 1.0), Color(0.38, 0.82, 1.0, 0.90)))
				button.add_theme_color_override("font_color", Color("f4f7ff"))
			button.clip_text = false
			if button.get_parent() is HFlowContainer:
				button.custom_minimum_size.y = maxf(button.custom_minimum_size.y, 40.0 if _is_mobile_layout() else 30.0)
				button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_apply_controls(child)

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.020, 0.024, 0.041, 1.0)
	style.border_color = Color(0.34, 0.50, 0.78, 0.78)
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	style.shadow_color = Color(0, 0, 0, 0.76)
	style.shadow_size = 0
	return style

func _input_style(focused: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.041, 0.068, 1.0) if _is_mobile_layout() else Color("#150d23")
	if _is_mobile_layout():
		style.border_color = Color(0.46, 0.76, 1.0, 0.86) if focused else Color(0.22, 0.31, 0.48, 0.76)
	else:
		style.border_color = Color("#c491f0") if focused else Color("#69478a")
	style.set_border_width_all(1)
	style.set_corner_radius_all(12)
	style.content_margin_left = 11
	style.content_margin_right = 11
	style.content_margin_top = 8 if _is_mobile_layout() else 5
	style.content_margin_bottom = 8 if _is_mobile_layout() else 5
	return style

func _button_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(12)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8 if _is_mobile_layout() else 5
	style.content_margin_bottom = 8 if _is_mobile_layout() else 5
	return style
