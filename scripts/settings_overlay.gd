class_name AuroraSettingsOverlay
extends Node

const Brand = preload("res://ui/display_brand.gd")

const SETTINGS_NAV_FACE = preload("res://assets/fonts/settings/SofiaSansCondensed-700.ttf")
const SETTINGS_SUBHEAD_FACE = preload("res://assets/fonts/settings/Exo2-700.ttf")
const SETTINGS_NOTE_FACE = preload("res://assets/fonts/settings/Jura-500.ttf")
var _settings_readable_notes: FontVariation
var _settings_subheadings: FontVariation

func _settings_face(font: Font, glyph_gap: int, word_gap: int) -> FontVariation:
	var face := FontVariation.new()
	face.base_font = font
	face.spacing_glyph = glyph_gap
	face.spacing_space = word_gap
	return face

const BG := Color(0.018, 0.022, 0.038, 0.995)
const SURFACE := Color(0.043, 0.050, 0.078, 0.985)
const SURFACE_HOVER := Color(0.074, 0.086, 0.132, 0.995)
const BORDER := Color(0.30, 0.36, 0.50, 0.52)
const ACCENT := Color("a98aff")
const CYAN := Color("45d8ff")
const GREEN := Color("64ff9d")
const MUTED := Color("bfb2d3")
const WHITE := Color("f3f6ff")
const WARNING := Color("ffbd75")
# Retain search discoverability for renamed controls without visible duplicate labels.
const SETTINGS_SEARCH_ALIASES := {
	"обновить состояние ии и голоса": "проверить локальный ии и голос",
	"создать ярлык trenvoq ai": "исправить старый ярлык",
	"разбор файлов": "file intelligence",
	"проверить начало файла…": "проверить выбранный файл…",
	"стабильный канал": "stable-канал"
}
const DESKTOP_NAV_ICONS := {
	"general": preload("res://assets/ui/trenvoq_kit/icon_settings_clean.svg"),
	"voice": preload("res://assets/ui/trenvoq_kit/icon_microphone.svg"),
	"files": preload("res://assets/ui/trenvoq_kit/icon_attachment.svg"),
	"autonomy": preload("res://assets/ui/trenvoq_kit/sidebar_history.svg"),
	"tools": preload("res://assets/ui/icon_computer.svg"),
	"updates": preload("res://assets/ui/trenvoq_kit/sidebar_update_tray.svg"),
	"developer": preload("res://assets/ui/trenvoq_kit/icon_developer_code.svg"),
	"account": preload("res://assets/ui/trenvoq_kit/icon_profile_outline.svg"),
}

# Existing four transparent 64px icons have larger internal margins than the
# other navigation glyphs. Crop only their unused canvas at the Settings
# texture level, without altering the shared images or the button-row theme.
const DESKTOP_NAV_ICON_CROPS := {
	"general": Rect2(10, 10, 44, 44),
	"voice": Rect2(12, 13, 39, 39),
	"files": Rect2(14, 12, 40, 40),
	"autonomy": Rect2(14, 14, 36, 36)
}
var _desktop_nav_icon_cache := {}

func _desktop_nav_icon(key: String) -> Texture2D:
	var source := DESKTOP_NAV_ICONS.get(key) as Texture2D
	if source == null or not DESKTOP_NAV_ICON_CROPS.has(key):
		return source
	if _desktop_nav_icon_cache.has(key):
		return _desktop_nav_icon_cache[key] as Texture2D
	var normalized := AtlasTexture.new()
	normalized.atlas = source
	normalized.region = DESKTOP_NAV_ICON_CROPS[key]
	normalized.filter_clip = true
	_desktop_nav_icon_cache[key] = normalized
	return normalized

var popup: Window
var _settings_search: LineEdit
var _settings_search_results: VBoxContainer
var _settings_search_nav: VBoxContainer
var _settings_search_flash: Panel
var _settings_search_tween: Tween
var _settings_search_epoch := 0
var page_stack: TabContainer
var nav_buttons: Array[Button] = []
var nav_keys: Array[String] = []
var nav_indices: Dictionary = {}
var mobile_nav: OptionButton

var core_status: Label
var update_status: Label
var update_auto_check: CheckButton
var update_auto_download: CheckButton
var update_auto_apply: CheckButton
var _last_update_settings_warning := ""
var file_status: Label
var voice_status: Label
var project_status: Label
var improvement_status: Label
var project_picker: FileDialog
var project_select: OptionButton

func _ready() -> void:
	_build_ui()
	_bind_runtime_signals()
	if not _is_mobile_layout():
		get_viewport().size_changed.connect(_fit_popup)
		popup.visibility_changed.connect(_desktop_visibility_changed)

func _bind_runtime_signals() -> void:
	var updater := _update_manager()
	if updater != null:
		if updater.has_signal("update_available"):
			updater.connect("update_available", Callable(self, "_on_update_available"))
		if updater.has_signal("no_update"):
			updater.connect("no_update", Callable(self, "_on_no_update"))
		if updater.has_signal("update_error"):
			updater.connect("update_error", Callable(self, "_on_update_error"))
		if updater.has_signal("settings_changed"):
			updater.connect("settings_changed", Callable(self, "_sync_update_switches"))
	var voice := _voice_manager()
	if voice != null and voice.has_signal("backend_status"):
		voice.connect("backend_status", Callable(self, "_on_voice_backend_status"))
	var autonomy := _autonomy_settings()
	if autonomy != null:
		autonomy.settings_changed.connect(func(_settings: Dictionary) -> void: _sync_improvement_status())

func _on_update_available(info: Dictionary) -> void:
	if update_status != null:
		update_status.text = "Доступна версия %s" % str(info.get("version", ""))
		update_status.add_theme_color_override("font_color", CYAN)

func _on_no_update(version: String) -> void:
	if update_status != null:
		update_status.text = "Установлена актуальная версия %s" % version
		update_status.add_theme_color_override("font_color", GREEN)

func _on_update_error(message: String) -> void:
	if update_status != null and popup != null and popup.visible:
		update_status.text = "Обновление сейчас недоступно • %s" % message
		update_status.add_theme_color_override("font_color", WARNING)

func _on_voice_backend_status(ready: bool, _info: Dictionary) -> void:
	if voice_status != null:
		voice_status.text = "Голосовой модуль: %s" % ("готов" if ready else "не подключён")
		voice_status.add_theme_color_override("font_color", GREEN if ready else MUTED)

func _voice_manager() -> Node:
	return get_node_or_null("/root/AuroraVoice")

func _update_manager() -> Node:
	return get_node_or_null("/root/AuroraUpdate")

func _desktop_features() -> bool:
	return not _is_mobile_layout()

func _voice_settings() -> Dictionary:
	var voice := _voice_manager()
	if voice == null:
		return {}
	var raw = voice.get("settings")
	if raw is Dictionary:
		return raw.duplicate(true)
	return {}

func _voice_value(key: String, fallback: Variant) -> Variant:
	return _voice_settings().get(key, fallback)

func _set_voice_setting(key: String, value: Variant) -> void:
	var voice := _voice_manager()
	if voice == null:
		return
	if voice.has_method("update_setting"):
		voice.call("update_setting", key, value)

func _set_voice_enabled(value: bool) -> void:
	var voice := _voice_manager()
	if voice != null and voice.has_method("set_enabled"):
		voice.call("set_enabled", value)

func _set_auto_speak(value: bool) -> void:
	var voice := _voice_manager()
	if voice != null and voice.has_method("set_auto_speak"):
		voice.call("set_auto_speak", value)

func _set_voice_volume(value: float) -> void:
	var voice := _voice_manager()
	if voice != null and voice.has_method("set_volume"):
		voice.call("set_volume", value)

func _set_mic_mode(value: String) -> void:
	var voice := _voice_manager()
	if voice != null and voice.has_method("set_mic_mode"):
		voice.call("set_mic_mode", value)

func show_settings(initial_page := "general") -> void:
	if not _is_mobile_layout() and is_instance_valid(_settings_search) and not _settings_search.text.is_empty():
		_settings_search.text = ""
		_refresh_settings_search("")
	_select_page(initial_page)
	var updater := _update_manager()
	if updater != null and updater.has_method("get_settings"):
		_sync_update_switches(updater.call("get_settings"))
	_fit_popup()
	if _is_mobile_layout():
		popup.popup_centered()
	else:
		if not get_window().gui_embed_subwindows:
			push_error("Desktop Settings requires embedded subwindows")
			return
		popup.show()
		popup.grab_focus()
	# Health probes can involve a slow local Core or file runtime. Paint the
	# window first and refresh its status without blocking the opening action.
	call_deferred("_sync_status")
	call_deferred("_refresh_project_list")

func _is_mobile_layout() -> bool:
	return OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))

func _fit_popup() -> void:
	if popup == null:
		return
	var viewport := get_viewport().get_visible_rect().size
	if _is_mobile_layout():
		popup.size = Vector2i(
			maxi(320, int(viewport.x - 16.0)),
			maxi(500, int(viewport.y - 20.0))
		)
	else:
		var bounds := Rect2i(get_viewport().get_visible_rect())
		# Optional titlebar preview keeps the menu above this page; the standard
		# Settings route continues using the entire ordinary viewport.
		var preview_bar := get_meta(&"preview_caption_bar", null) as Control if has_meta(&"preview_caption_bar") else null
		if is_instance_valid(preview_bar):
			var top_gap := clampi(ceili(preview_bar.get_global_rect().end.y) - bounds.position.y, 0, maxi(0, bounds.size.y - 1))
			bounds.position.y += top_gap
			bounds.size.y -= top_gap
		popup.size = bounds.size.max(Vector2i.ONE)
		popup.position = bounds.position
		var nav_panel := popup.find_child("SettingsNavigationPanel", true, false) as Control
		if nav_panel != null:
			nav_panel.custom_minimum_size.x = 112.0 if bounds.size.x < 500 else (166.0 if bounds.size.x < 660 else 212.0)
			# A 112px navigation lane must preserve complete words; the familiar
			# icons return when space is available instead of wrapping a word by one letter.
			for i in range(nav_buttons.size()):
				nav_buttons[i].icon = null if bounds.size.x < 500 else _desktop_nav_icon(nav_keys[i])


func _desktop_visibility_changed() -> void:
	if popup.visible:
		return
	_settings_search_epoch += 1
	_clear_settings_search_flash()

func _close_settings() -> void:
	popup.hide()


func _style(fill: Color, border := BORDER, radius := 14) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style

func _panel_style() -> StyleBoxFlat:
	var style := _style(BG, Color(0.34, 0.50, 0.78, 0.72), 20) if _is_mobile_layout() else _style(Color("#10091c"), Color("#8961b4"), 18)
	style.shadow_color = Color(0, 0, 0, 0.68)
	style.shadow_size = 18
	return style

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 110
	add_child(layer)

	popup = PopupPanel.new() if _is_mobile_layout() else Window.new()
	popup.name = "SettingsPopup"
	popup.size = Vector2i(1000, 760)
	popup.visible = false
	if popup is PopupPanel:
		(popup as PopupPanel).add_theme_stylebox_override("panel", _panel_style())
	else:
		popup.title = "Настройки %s" % Brand.DISPLAY_NAME
		popup.force_native = false
		popup.wrap_controls = false
		popup.borderless = true
		popup.transient = false
		popup.exclusive = false
		popup.close_requested.connect(_close_settings)
		popup.window_input.connect(_on_settings_window_input)
	# Scope type to this window; its theme is not inherited by the chat.
	var settings_theme := Theme.new()
	settings_theme.default_font = _settings_face(SETTINGS_NAV_FACE, 0, 0)
	_settings_subheadings = _settings_face(SETTINGS_SUBHEAD_FACE, 0, -1)
	_settings_readable_notes = _settings_face(SETTINGS_NOTE_FACE, 0, -1)
	popup.theme = settings_theme
	layer.add_child(popup)
	if not popup is PopupPanel:
		var background := Panel.new()
		background.name = "SettingsWindowBackground"
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		background.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var screen_style := _panel_style()
		screen_style.set_corner_radius_all(0)
		screen_style.set_border_width_all(0)
		screen_style.shadow_size = 0
		background.add_theme_stylebox_override("panel", screen_style)
		popup.add_child(background)

	var legacy_sink := VBoxContainer.new()
	legacy_sink.name = "LegacySettingsInjectionSink"
	legacy_sink.visible = false
	for i in range(5):
		legacy_sink.add_child(Control.new())
	popup.add_child(legacy_sink)

	var outer := MarginContainer.new()
	outer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		outer.add_theme_constant_override(side, 14 if _is_mobile_layout() else (5 if side == "margin_top" else 12))
	popup.add_child(outer)

	var root := VBoxContainer.new()
	root.name = "SettingsRoot"
	root.add_theme_constant_override("separation", 14 if _is_mobile_layout() else 8)
	outer.add_child(root)

	var header := HBoxContainer.new()
	header.name = "SettingsHeader"
	header.add_theme_constant_override("separation", 12)
	root.add_child(header)

	var heading_box := VBoxContainer.new()
	heading_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(heading_box)
	var title := Label.new()
	title.name = "SettingsTitle"
	title.text = "Настройки"
	title.add_theme_font_size_override("font_size", 22 if not _is_mobile_layout() else 24)
	title.add_theme_color_override("font_color", WHITE)
	heading_box.add_child(title)
	var version := Label.new()
	version.name = "SettingsProductVersion"
	version.text = "%s %s" % [Brand.DISPLAY_NAME, ProjectSettings.get_setting("application/config/version", "0.0.0")]
	if _is_mobile_layout():
		version.text += " • Godot %s" % Engine.get_version_info().get("string", "4.7.1")
	version.add_theme_font_override("font", _settings_readable_notes)
	version.add_theme_font_size_override("font_size", 13)
	version.add_theme_color_override("font_color", MUTED)
	heading_box.add_child(version)

	var done := Button.new()
	done.name = "SettingsDoneButton"
	done.text = "Готово" if _is_mobile_layout() else "← Вернуться в приложение"
	done.custom_minimum_size = Vector2(96, 42)
	done.pressed.connect(_close_settings)
	done.add_theme_stylebox_override("normal", _style(Color(0.11, 0.075, 0.18, 0.98), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.72), 12))
	done.add_theme_stylebox_override("hover", _style(Color(0.17, 0.10, 0.28, 1.0), Color(CYAN.r, CYAN.g, CYAN.b, 0.86), 12))
	header.add_child(done)
	if not _is_mobile_layout():
		header.move_child(done, 0)
		done.custom_minimum_size = Vector2(0, 30)
		done.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		done.add_theme_font_size_override("font_size", 13)
		done.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		done.add_theme_stylebox_override("hover", _desktop_nav_style(Color("#241437")))

		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		version.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var balance := Control.new()
		balance.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header.add_child(balance)
		var update_balance := func() -> void:
			var side_width := done.get_combined_minimum_size().x
			var heading_width := heading_box.get_combined_minimum_size().x
			var row_gap := header.get_theme_constant(&"separation")
			var fits := header.size.x >= side_width * 2.0 + heading_width + row_gap * 2.0
			balance.custom_minimum_size.x = side_width
			balance.visible = fits
		header.resized.connect(update_balance)
		done.minimum_size_changed.connect(update_balance)
		update_balance.call_deferred()

	if _is_mobile_layout():
		_build_mobile_navigation(root)
	else:
		_build_desktop_navigation(root)

	_build_pages()
	_select_page("general")

	project_picker = FileDialog.new()
	project_picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	project_picker.access = FileDialog.ACCESS_FILESYSTEM
	project_picker.use_native_dialog = true
	project_picker.dir_selected.connect(_on_project_selected)
	if _is_mobile_layout():
		add_child(project_picker)
	else:
		project_picker.transient = true
		project_picker.exclusive = true
		popup.add_child(project_picker)

func _on_settings_window_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or event.keycode != KEY_ESCAPE:
		return
	if project_picker != null and project_picker.visible:
		return
	popup.set_input_as_handled()
	_close_settings()

func _build_desktop_navigation(root: VBoxContainer) -> void:
	var body := HBoxContainer.new()
	body.name = "SettingsBody"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	root.add_child(body)

	var nav_panel := PanelContainer.new()
	nav_panel.name = "SettingsNavigationPanel"
	nav_panel.custom_minimum_size.x = 212
	nav_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	body.add_child(nav_panel)
	var nav_margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		nav_margin.add_theme_constant_override(side, 0)
	nav_panel.add_child(nav_margin)
	var nav_column := VBoxContainer.new()
	nav_column.add_theme_constant_override("separation", 6)
	nav_margin.add_child(nav_column)
	_settings_search = LineEdit.new()
	_settings_search.name = "SettingsSearch"
	_settings_search.placeholder_text = "Поиск"
	_settings_search.right_icon = preload("res://assets/ui/icon_search.svg")
	_settings_search.clear_button_enabled = true
	_settings_search.custom_minimum_size.y = 31
	_settings_search.icon_expand_mode = LineEdit.EXPAND_MODE_FIT_TO_TEXT
	_settings_search.add_theme_font_size_override(&"font_size", 12)
	_settings_search.text_changed.connect(_refresh_settings_search)
	nav_column.add_child(_settings_search)
	var navigation_scroll := ScrollContainer.new()
	navigation_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	navigation_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	nav_column.add_child(navigation_scroll)
	var nav_content := VBoxContainer.new()
	nav_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	navigation_scroll.add_child(nav_content)
	var nav := VBoxContainer.new()
	nav.name = "SettingsNavigation"
	nav.size_flags_vertical = Control.SIZE_EXPAND_FILL
	nav.add_theme_constant_override("separation", 3)
	nav_content.add_child(nav)
	_settings_search_nav = nav
	_settings_search_results = VBoxContainer.new()
	_settings_search_results.name = "SettingsSearchResults"
	_settings_search_results.hide()
	nav_content.add_child(_settings_search_results)
	_build_nav_buttons(nav)
	var developer := nav.get_node_or_null("SettingsNav_developer")
	if developer != null:
		var spring := Control.new()
		spring.name = "SettingsDeveloperSpacer"
		spring.size_flags_vertical = Control.SIZE_EXPAND_FILL
		spring.mouse_filter = Control.MOUSE_FILTER_IGNORE
		nav.add_child(spring)
		nav.move_child(spring, developer.get_index())

	page_stack = TabContainer.new()
	page_stack.name = "SettingsPages"
	page_stack.tabs_visible = false
	page_stack.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	page_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(page_stack)

func _build_mobile_navigation(root: VBoxContainer) -> void:
	mobile_nav = OptionButton.new()
	mobile_nav.name = "SettingsMobileNavigation"
	mobile_nav.custom_minimum_size = Vector2(0, 48)
	mobile_nav.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mobile_nav.alignment = HORIZONTAL_ALIGNMENT_LEFT
	mobile_nav.tooltip_text = "Выбрать раздел настроек"
	mobile_nav.add_theme_font_size_override("font_size", 15)
	mobile_nav.add_theme_stylebox_override("normal", _style(Color(0.035, 0.041, 0.068, 0.98), Color(0.30, 0.42, 0.62, 0.70), 12))
	mobile_nav.add_theme_stylebox_override("hover", _style(SURFACE_HOVER, Color(CYAN.r, CYAN.g, CYAN.b, 0.72), 12))
	mobile_nav.add_theme_stylebox_override("focus", _style(Color(0.055, 0.048, 0.09, 0.99), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.88), 12))
	for item in [["general", "Основное"], ["voice", "Голос"], ["files", "Файлы и проекты"], ["autonomy", "Автономность"], ["tools", "Инструменты"], ["updates", "Обновления"], ["developer", "Для разработчика"]]:
		mobile_nav.add_item(str(item[1]))
		mobile_nav.set_item_metadata(mobile_nav.item_count - 1, str(item[0]))
	mobile_nav.item_selected.connect(_on_mobile_nav_selected)
	root.add_child(mobile_nav)

	page_stack = TabContainer.new()
	page_stack.name = "SettingsPages"
	page_stack.tabs_visible = false
	page_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(page_stack)

func _on_mobile_nav_selected(index: int) -> void:
	if mobile_nav == null or index < 0 or index >= mobile_nav.item_count:
		return
	_select_page(str(mobile_nav.get_item_metadata(index)))

func _build_nav_buttons(parent: Container) -> void:
	_add_nav_button(parent, "general", "Основное")
	_add_nav_button(parent, "voice", "Голос")
	_add_nav_button(parent, "files", "Файлы и проекты")
	_add_nav_button(parent, "autonomy", "Автономность")
	_add_nav_button(parent, "tools", "Инструменты")
	_add_nav_button(parent, "updates", "Обновления")
	_add_nav_button(parent, "developer", "Для разработчика")

func _add_nav_button(parent: Container, key: String, text: String) -> void:
	var button := Button.new()
	button.name = "SettingsNav_" + key
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size = Vector2(0, 31)
	button.icon = _desktop_nav_icon(key)
	button.expand_icon = true
	button.add_theme_constant_override(&"icon_max_width", 14)
	button.add_theme_constant_override(&"h_separation", 7)
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.tooltip_text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(func(): _select_page(key))
	parent.add_child(button)
	var developer := parent.get_node_or_null("SettingsNav_developer")
	if key != "developer" and developer != null:
		var spacer := parent.get_node_or_null("SettingsDeveloperSpacer")
		parent.move_child(button, spacer.get_index() if spacer != null else developer.get_index())
	nav_buttons.append(button)
	nav_keys.append(key)
	_style_nav_button(button, false)

func _style_nav_button(button: Button, selected: bool) -> void:
	var fill := Color("#a76af524") if selected else Color.TRANSPARENT
	button.add_theme_stylebox_override("normal", _desktop_nav_style(fill))
	button.add_theme_stylebox_override("hover", _desktop_nav_style(fill))
	button.add_theme_stylebox_override("pressed", _desktop_nav_style(Color("#a76af334")))
	var keyboard_focus := _desktop_nav_style(Color.TRANSPARENT)
	keyboard_focus.bg_color = Color("#a76af518")
	button.add_theme_stylebox_override("focus", keyboard_focus)
	var label_color := WHITE if selected else Color("#ded2ecdc")
	var icon_color := Color.WHITE if selected else Color(1.0, 1.0, 1.0, 0.74)
	button.add_theme_color_override("font_color", label_color)
	button.add_theme_color_override("font_hover_color", label_color)
	button.add_theme_color_override("icon_normal_color", icon_color)
	button.add_theme_color_override("icon_hover_color", icon_color)
	button.add_theme_color_override("icon_pressed_color", Color.WHITE)
	button.add_theme_font_size_override("font_size", 13)

func _desktop_nav_style(fill: Color) -> StyleBoxFlat:
	var style := _style(fill, Color.TRANSPARENT, 7)
	style.set_border_width_all(0)
	style.content_margin_left = 7
	style.content_margin_right = 4
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	return style

func _build_pages() -> void:
	if page_stack == null:
		return
	_build_general_page(_page("general", "Основное", "Состояние локального ИИ и модулей TRENVOQ AI."))
	_build_voice_page(_page("voice", "Голос", "Микрофон, озвучивание и параметры локального голоса."))
	_build_files_page(_page("files", "Файлы и проекты", "Локальный разбор файлов и доступ к выбранным рабочим папкам."))
	_build_autonomy_page(_page("autonomy", "Автономность", "Управление обучением, циклами анализа и проверенными улучшениями."))
	_build_tools_page(_page("tools", "Инструменты", "Отдельные рабочие поверхности %s без лишних кнопок в чате." % Brand.DISPLAY_NAME))
	_build_updates_page(_page("updates", "Обновления", "Проверенные stable-обновления и безопасное применение пакетов."))
	_build_developer_page(_page("developer", "Для разработчика", "Служебные параметры тестовой сборки. Для обычной работы менять их не нужно."))
	if not _is_mobile_layout():
		for node in page_stack.find_children("*", "Button", true, false):
			# Wrap full-width controls, not the compact buttons in Flow/HBox rows.
			# Godot's flow minimum size for a wrapping button can turn it into a
			# very tall, nearly zero-width strip even on a wide window.
			if node is CheckButton or (node.get_parent() is VBoxContainer and not node is OptionButton and not node is MenuButton):
				(node as Button).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

func _scroll_style(fill: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.set_corner_radius_all(radius)
	style.set_content_margin(SIDE_LEFT, 4)
	style.set_content_margin(SIDE_RIGHT, 4)
	return style

func _page(key: String, title_text: String, subtitle_text: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = "SettingsPage_" + key
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED if _is_mobile_layout() else ScrollContainer.SCROLL_MODE_AUTO
	if not _is_mobile_layout():
		var bar := scroll.get_v_scroll_bar()
		bar.add_theme_stylebox_override(&"scroll", _scroll_style(Color("#1a112b"), 2))
		bar.add_theme_stylebox_override(&"grabber", _scroll_style(Color("#734ba1"), 4))
		bar.add_theme_stylebox_override(&"grabber_highlight", _scroll_style(Color("#a471d9"), 4))
		bar.add_theme_stylebox_override(&"grabber_pressed", _scroll_style(Color("#c28bfa"), 4))
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_stack.add_child(scroll)
	var index := page_stack.get_child_count() - 1
	nav_indices[key] = index

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	scroll.add_child(margin)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 12 if _is_mobile_layout() else 8)
	margin.add_child(box)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 24 if _is_mobile_layout() else 20)
	title.add_theme_color_override("font_color", WHITE)
	box.add_child(title)
	var subtitle := Label.new()
	subtitle.text = subtitle_text
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.add_theme_font_override("font", _settings_readable_notes)
	subtitle.add_theme_font_size_override("font_size", 13)
	subtitle.add_theme_color_override("font_color", MUTED)
	box.add_child(subtitle)
	return box

static func _settings_search_normalize(value: String) -> String:
	return value.strip_edges().to_lower().replace("ё", "е").replace("оллама", "ollama")

func _refresh_settings_search(query_text: String) -> void:
	var query := _settings_search_normalize(query_text)
	_settings_search_epoch += 1
	for previous in _settings_search_results.get_children():
		_settings_search_results.remove_child(previous)
		previous.queue_free()
	_settings_search_results.visible = not query.is_empty()
	_settings_search_nav.visible = query.is_empty()
	if query.is_empty() or page_stack == null:
		return
	var hits := 0
	for key in nav_indices:
		var scroller := page_stack.get_child(int(nav_indices[key])) as ScrollContainer
		if scroller == null:
			continue
		for node in scroller.find_children("*", "Control", true, false):
			var control := node as Control
			if not _settings_search_indexable(control, scroller):
				continue
			var caption := str(control.get_meta(&"settings_search_caption", ""))
			if caption.is_empty() and control is Button and not control is OptionButton and not control is MenuButton:
				caption = (control as Button).text
			var title := _settings_search_normalize(caption)
			var old_caption := str(SETTINGS_SEARCH_ALIASES.get(title, ""))
			if title.is_empty() or (not query in title and not query in old_caption):
				continue
			hits += 1
			var result := Button.new()
			result.name = "SettingsSearchResult"
			result.text = caption
			result.tooltip_text = caption
			result.alignment = HORIZONTAL_ALIGNMENT_LEFT
			result.clip_text = true
			result.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			result.custom_minimum_size.y = 28
			_style_nav_button(result, false)
			result.pressed.connect(_open_settings_search_hit.bind(str(key), scroller, control))
			_settings_search_results.add_child(result)
	if hits == 0:
		var empty := Label.new()
		empty.text = "Ничего не найдено"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.add_theme_color_override(&"font_color", MUTED)
		_settings_search_results.add_child(empty)

func _settings_search_indexable(target: Control, scroller: ScrollContainer) -> bool:
	var ancestor: Node = target
	while ancestor != null and ancestor != scroller:
		if ancestor is Control and not (ancestor as Control).visible:
			if not ancestor.has_meta(&"settings_search_fold_toggle"):
				return false
			var toggle := ancestor.get_meta(&"settings_search_fold_toggle") as Button
			if not is_instance_valid(toggle) or not toggle.visible:
				return false
		ancestor = ancestor.get_parent()
	return ancestor == scroller

func _open_settings_search_hit(key: String, scroller: ScrollContainer, target: Control) -> void:
	_settings_search_epoch += 1
	var epoch := _settings_search_epoch
	_select_page(key)
	# Open only the intentionally folded ancestor containing the chosen search hit.
	var ancestor: Node = target
	while ancestor != null and ancestor != scroller:
		if ancestor.has_meta(&"settings_search_fold_toggle"):
			var toggle := ancestor.get_meta(&"settings_search_fold_toggle") as Button
			if is_instance_valid(toggle) and not toggle.button_pressed:
				toggle.button_pressed = true
		ancestor = ancestor.get_parent()
	await get_tree().process_frame
	await get_tree().process_frame
	if not popup.visible or epoch != _settings_search_epoch or not is_instance_valid(target) or not target.is_visible_in_tree():
		return
	var offset := roundi(target.get_global_rect().position.y - scroller.get_global_rect().position.y)
	scroller.scroll_vertical = maxi(0, scroller.scroll_vertical + offset - 12)
	await get_tree().process_frame
	if not popup.visible or epoch != _settings_search_epoch or not is_instance_valid(target) or not target.is_visible_in_tree():
		return
	_flash_settings_search_hit(target)

func _flash_settings_search_hit(target: Control) -> void:
	_clear_settings_search_flash()
	var marker := Panel.new()
	marker.name = "SettingsSearchHighlight"
	marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	marker.z_index = 5
	var outline := StyleBoxFlat.new()
	outline.draw_center = false
	outline.set_border_width_all(2)
	outline.set_corner_radius_all(9)
	outline.border_color = Color("#d59fff")
	marker.add_theme_stylebox_override(&"panel", outline)
	target.add_child(marker)
	marker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_search_flash = marker
	_settings_search_tween = create_tween()
	_settings_search_tween.tween_property(marker, "modulate:a", 0.0, 0.85)
	_settings_search_tween.tween_callback(_clear_settings_search_flash)

func _clear_settings_search_flash() -> void:
	if _settings_search_tween != null:
		_settings_search_tween.kill()
		_settings_search_tween = null
	if is_instance_valid(_settings_search_flash):
		_settings_search_flash.queue_free()
	_settings_search_flash = null

func _select_page(key: String) -> void:
	if page_stack == null or not nav_indices.has(key):
		return
	page_stack.current_tab = int(nav_indices[key])
	for i in range(nav_buttons.size()):
		_style_nav_button(nav_buttons[i], nav_keys[i] == key)
	if mobile_nav != null:
		for i in range(mobile_nav.item_count):
			if str(mobile_nav.get_item_metadata(i)) == key:
				mobile_nav.select(i)
				break

func _add_card(parent: VBoxContainer, title_text: String, subtitle_text := "") -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.set_meta(&"settings_search_caption", title_text)
	var card_style := _style(SURFACE, Color(0.25, 0.30, 0.43, 0.54), 16)
	if not _is_mobile_layout():
		card_style = _style(Color("#150e22"), Color("#3b294f"), 0)
		card_style.set_border_width_all(0)
		card_style.border_width_bottom = 1
		for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
			card_style.set_content_margin(side, 0)
	panel.add_theme_stylebox_override("panel", card_style)
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 14 if _is_mobile_layout() else 9)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 9 if _is_mobile_layout() else 5)
	margin.add_child(box)
	var title := Label.new()
	title.text = title_text
	title.add_theme_font_override("font", _settings_subheadings)
	title.add_theme_font_size_override("font_size", 17 if _is_mobile_layout() else 15)
	title.add_theme_color_override("font_color", WHITE)
	box.add_child(title)
	if not subtitle_text.is_empty():
		var subtitle := Label.new()
		subtitle.text = subtitle_text
		subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		subtitle.add_theme_font_override("font", _settings_readable_notes)
		subtitle.add_theme_font_size_override("font_size", 13)
		subtitle.add_theme_color_override("font_color", MUTED)
		box.add_child(subtitle)
	return box

func _fold_section(parent: VBoxContainer, title: String, subtitle: String, button_id: String) -> VBoxContainer:
	var card := _add_card(parent, title, subtitle)
	var details := VBoxContainer.new()
	details.name = button_id + "Details"
	details.visible = false
	details.add_theme_constant_override(&"separation", 9)
	var toggle := Button.new()
	toggle.name = button_id
	toggle.text = "Показать параметры"
	toggle.toggle_mode = true
	details.set_meta(&"settings_search_fold_toggle", toggle)
	toggle.toggled.connect(func(expanded: bool) -> void:
		details.visible = expanded
		toggle.text = "Скрыть параметры" if expanded else "Показать параметры"
	)
	card.add_child(toggle)
	card.add_child(details)
	return details

func _build_general_page(page: VBoxContainer) -> void:
	var core := _add_card(page, "Локальный ИИ TRENVOQ AI", "Встроенная модель отвечает на устройстве без внешнего API.")
	core_status = Label.new()
	core_status.name = "SettingsCoreStatus"
	core_status.text = "Обновляю состояние локального ИИ…"
	core_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	core.add_child(core_status)

	var local := _add_card(page, "Локальные модули", "Если дополнительный модуль недоступен, основной чат продолжает работать через локальный ИИ. Кнопка обновляет сведения о состоянии; новый ответ ИИ и звук не проверяются.")
	voice_status = Label.new()
	voice_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	local.add_child(voice_status)
	var refresh := Button.new()
	refresh.text = "Обновить состояние ИИ и голоса"
	refresh.pressed.connect(_refresh_local_status)
	local.add_child(refresh)

	if OS.get_name() == "Windows" and not OS.has_feature("editor"):
		var shortcut := _add_card(page, "Ярлык на рабочем столе", "Если найден подходящий старый ярлык, создаёт новый ярлык для этой установки. Старый не меняется.")
		var repair := Button.new()
		repair.name = "SettingsRepairDesktopShortcut"
		repair.text = "Создать ярлык TRENVOQ AI"
		var result := Label.new()
		result.name = "SettingsDesktopShortcutResult"
		result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		repair.pressed.connect(func(): _repair_desktop_shortcut(repair, result))
		shortcut.add_child(repair)
		shortcut.add_child(result)

func _repair_desktop_shortcut(button: Button, result: Label) -> void:
	if OS.get_name() != "Windows" or OS.has_feature("editor"):
		return
	var source := FileAccess.get_file_as_string("res://update/windows_desktop_shortcut_repair.ps1")
	var system_root := OS.get_environment("SystemRoot")
	var powershell := system_root.path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	if source.is_empty() or system_root.is_empty() or not FileAccess.file_exists(powershell):
		result.text = "Не удалось открыть средство настройки ярлыка."
		return
	var exe := "'" + OS.get_executable_path().replace("'", "''") + "'"
	var expression := "& {\n" + source + "\n} " + exe
	var encoded := Marshalls.raw_to_base64(expression.to_utf16_buffer())
	button.disabled = true
	result.text = "Проверяю ярлык…"
	var pid := OS.create_process(powershell, PackedStringArray(["-NoProfile", "-NonInteractive", "-EncodedCommand", encoded]))
	if pid != -1:
		var deadline := Time.get_ticks_msec() + 15000
		while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
			await get_tree().create_timer(0.15).timeout
			if not is_instance_valid(button) or not is_instance_valid(result):
				return
		if OS.is_process_running(pid):
			result.text = "Windows ещё обрабатывает запрос. Прежде чем повторить, проверь ярлык на рабочем столе."
			return
	var code := OS.get_process_exit_code(pid) if pid != -1 else -1
	button.disabled = false
	match code:
		0: result.text = "Ярлык TRENVOQ AI создан. Старый не менялся. После проверки нового можешь убрать старый вручную."
		10: result.text = "На рабочем столе нет подходящего старого ярлыка. Ничего не изменилось."
		11: result.text = "На рабочем столе уже есть объект TRENVOQ AI. Он не был изменён."
		_: result.text = "Не удалось создать ярлык. Старый ярлык не менялся."

func _build_voice_page(page: VBoxContainer) -> void:
	var voice := _voice_manager()
	var voice_supported := voice != null and OS.get_name() in ["Windows", "Android"]
	var basic := _add_card(page, "Основные параметры", "Все параметры применяются к локальному голосовому модулю %s." % Brand.DISPLAY_NAME)
	if not voice_supported:
		var unavailable := Label.new()
		unavailable.text = "Голосовой модуль ещё не входит в эту сборку Linux. Текстовый чат работает независимо." if OS.get_name() == "Linux" else "Голосовой модуль не подключён. Текстовый чат работает независимо."
		unavailable.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		unavailable.add_theme_color_override("font_color", WARNING)
		basic.add_child(unavailable)

	var voice_enabled := CheckButton.new()
	voice_enabled.text = "Включить голос %s" % Brand.DISPLAY_NAME
	voice_enabled.button_pressed = bool(_voice_value("enabled", true))
	voice_enabled.disabled = not voice_supported
	voice_enabled.toggled.connect(_set_voice_enabled)
	basic.add_child(voice_enabled)

	var speak := CheckButton.new()
	speak.text = "Озвучивать ответы"
	speak.button_pressed = bool(_voice_value("auto_speak", true))
	speak.disabled = not voice_supported
	speak.toggled.connect(_set_auto_speak)
	basic.add_child(speak)
	basic.add_child(_slider_row("Громкость", float(_voice_value("volume", 0.86)), 0.0, 1.0, 0.01, _set_voice_volume, not voice_supported))
	basic.add_child(_slider_row("Скорость речи", float(_voice_value("speed", 1.0)), 0.82, 1.20, 0.01, func(v): _set_voice_setting("speed", v), not voice_supported))
	basic.add_child(_slider_row("Механический оттенок", float(_voice_value("mechanical_amount", 0.035)), 0.0, 0.10, 0.005, func(v): _set_voice_setting("mechanical_amount", v), not voice_supported))

	var mic := _add_card(page, "Микрофон")
	var mic_row: Container = HBoxContainer.new() if _is_mobile_layout() else HFlowContainer.new()
	mic_row.add_theme_constant_override("separation", 10)
	mic.add_child(mic_row)
	var mic_label := Label.new()
	mic_label.text = "Режим"
	mic_label.set_meta(&"settings_search_caption", "Режим микрофона")
	mic_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mic_row.add_child(mic_label)
	var mic_mode := OptionButton.new()
	mic_mode.disabled = not voice_supported
	var modes := [["Выкл.", "off"], ["«Эй, помощник»", "wake_word"], ["Постоянный диалог", "continuous"], ["Удерживать для разговора", "push_to_talk"]]
	var current_mode := str(_voice_value("mic_mode", "wake_word"))
	for i in range(modes.size()):
		mic_mode.add_item(str(modes[i][0]))
		mic_mode.set_item_metadata(i, modes[i][1])
		if str(modes[i][1]) == current_mode:
			mic_mode.selected = i
	mic_mode.item_selected.connect(func(index): _set_mic_mode(str(mic_mode.get_item_metadata(index))))
	mic_row.add_child(mic_mode)

	var prepare := Button.new()
	prepare.text = "Подготовить или восстановить голосовой модуль"
	prepare.visible = _desktop_features()
	prepare.disabled = OS.get_name() != "Windows"
	if prepare.disabled:
		prepare.tooltip_text = "Установщик голосового модуля доступен в Windows."
	prepare.pressed.connect(func(): _show_setup_node("VoiceSetup"))
	mic.add_child(prepare)

func _build_files_page(page: VBoxContainer) -> void:
	var files := _add_card(page, "Разбор файлов", "Локальный разбор документов, таблиц, презентаций и других поддерживаемых файлов (File Intelligence).")
	file_status = Label.new()
	file_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	files.add_child(file_status)
	var file_buttons := HFlowContainer.new()
	file_buttons.add_theme_constant_override("h_separation", 8)
	file_buttons.add_theme_constant_override("v_separation", 8)
	files.add_child(file_buttons)
	var prepare_files := Button.new()
	prepare_files.text = "Подготовить модуль"
	prepare_files.visible = _desktop_features()
	prepare_files.disabled = OS.get_name() != "Windows"
	if prepare_files.disabled:
		prepare_files.tooltip_text = "Установщик модуля разбора файлов доступен в Windows."
	prepare_files.pressed.connect(func(): _show_setup_node("FileSetup"))
	file_buttons.add_child(prepare_files)
	var clear_files := Button.new()
	clear_files.text = "Очистить кэш"
	clear_files.disabled = OS.get_name() not in ["Windows", "Android"]
	if clear_files.disabled:
		clear_files.tooltip_text = "Кэш расширенного разбора файлов не используется в этой сборке Linux."
	var clear_confirm := ConfirmationDialog.new()
	clear_confirm.title = "Очистить кэш разбора файлов?"
	clear_confirm.dialog_text = "Будут удалены временные результаты разбора. Исходные файлы и база знаний останутся."
	clear_confirm.ok_button_text = "Очистить кэш"
	clear_confirm.cancel_button_text = "Отмена"
	clear_confirm.transient = true
	clear_confirm.exclusive = true
	popup.add_child(clear_confirm)
	clear_confirm.confirmed.connect(_clear_file_cache)
	clear_files.pressed.connect(func(): clear_confirm.popup_centered(Vector2i(430, 180)))
	file_buttons.add_child(clear_files)
	var refresh_files := Button.new()
	refresh_files.text = "Проверить состояние"
	refresh_files.pressed.connect(_refresh_file_status)
	file_buttons.add_child(refresh_files)
	var verify_file := Button.new()
	verify_file.name = "SettingsLocalFileCheck"
	verify_file.text = "Проверить начало файла…"
	file_buttons.add_child(verify_file)
	var result_label := Label.new()
	result_label.name = "SettingsLocalFileCheckResult"
	result_label.text = "Проверка читает только начало выбранного файла. Ничего не импортируется и не отправляется."
	result_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	files.add_child(result_label)
	var verify_picker := FileDialog.new()
	verify_picker.name = "SettingsLocalFilePicker"
	verify_picker.title = "Выбрать файл для локальной проверки"
	verify_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	verify_picker.access = FileDialog.ACCESS_FILESYSTEM
	verify_picker.transient = true
	verify_picker.exclusive = true
	popup.add_child(verify_picker)
	verify_file.pressed.connect(func(): verify_picker.popup_centered_ratio(0.82))
	verify_picker.file_selected.connect(func(path: String):
		var probe := preload("res://scripts/local_file_probe.gd")
		result_label.text = str(probe.inspect(path, OS.get_name()).get("message", "Проверка недоступна"))
	)

	var projects := _add_card(page, "Проекты и кодовая база", "%s получает доступ только к выбранным вами папкам. Индекс хранится локально." % Brand.DISPLAY_NAME)
	project_select = OptionButton.new()
	project_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	projects.add_child(project_select)
	project_status = Label.new()
	project_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	projects.add_child(project_status)
	var project_buttons := HFlowContainer.new()
	project_buttons.visible = _desktop_features()
	project_buttons.add_theme_constant_override("h_separation", 8)
	project_buttons.add_theme_constant_override("v_separation", 8)
	projects.add_child(project_buttons)
	var add_project := Button.new()
	add_project.text = "Добавить папку"
	add_project.pressed.connect(func(): project_picker.popup_centered_ratio(0.72))
	project_buttons.add_child(add_project)
	var reindex := Button.new()
	reindex.text = "Обновить индекс"
	reindex.disabled = OS.get_name() != "Windows"
	reindex.pressed.connect(_index_selected_project)
	project_buttons.add_child(reindex)
	var remove_project := Button.new()
	remove_project.text = "Убрать доступ"
	remove_project.pressed.connect(_remove_selected_project)
	project_buttons.add_child(remove_project)
	if OS.get_name() != "Windows":
		var platform_hint := Label.new()
		platform_hint.text = "Папку можно сохранить в локальном списке доверенных. Индексирование содержимого доступно только в Windows-клиенте."
		platform_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		platform_hint.add_theme_font_size_override("font_size", 12)
		platform_hint.add_theme_color_override("font_color", MUTED)
		projects.add_child(platform_hint)

func _build_file_intelligence_limits(page: VBoxContainer) -> void:
	var client := _file_intelligence_client()
	var limits: Dictionary = client.owner_limits() if client != null else {
		"max_file_bytes": 1024 * 1024 * 1024,
		"max_text_chars": 160000,
		"request_max_text_chars": 500000,
		"spreadsheet_max_cells": 50000,
		"xls_max_rows": 10000,
		"tree_max_items": 5000,
		"search_max_results": 100,
		"search_excerpt_chars": 1200,
		"archive_listing_max_chars": 40000,
		"archive_listing_percent": 25,
		"archive_max_entries": 5000,
		"archive_max_expanded": 512 * 1024 * 1024,
		"archive_text_member_max": 8 * 1024 * 1024,
		"archive_text_total_max": 32 * 1024 * 1024,
		"ocr_max_pdf_bytes": 256 * 1024 * 1024,
		"ocr_max_pdf_pages": 1000,
		"ocr_max_pages": 500,
		"analysis_timeout_seconds": 600,
		"android_pending_file_jobs": 8,
		"ocr_max_input_pixels": 64000000,
		"ocr_max_render_pixels": 8000000
	}
	var card := _fold_section(page, "Пределы File Intelligence", "Размеры документов и архивов, чтение PDF и распознавание текста.", "SettingsFileLimitsToggle")
	var file_mb := _owner_number_row(card, "Максимальный файл, МиБ", float(limits.get("max_file_bytes", 1024 * 1024 * 1024)) / 1048576.0, 1.0 / 1048576.0, 0.000001)
	var text_chars := _owner_number_row(card, "Текст по умолчанию, символов", float(limits.get("max_text_chars", 160000)), 1.0, 1000.0)
	var request_chars := _owner_number_row(card, "Текст одного запроса, символов", float(limits.get("request_max_text_chars", 500000)), 1.0, 1000.0)
	var spreadsheet_cells := _owner_number_row(card, "Ячеек XLS/XLSX на файл", float(limits.get("spreadsheet_max_cells", 50000)), 1.0, 1000.0)
	var xls_rows := _owner_number_row(card, "Строк XLS на лист", float(limits.get("xls_max_rows", 10000)), 1.0, 1000.0)
	var tree_items := _owner_number_row(card, "Элементов дерева файлов", float(limits.get("tree_max_items", 5000)), 1.0, 100.0)
	var search_results := _owner_number_row(card, "Результатов поиска в кеше", float(limits.get("search_max_results", 100)), 1.0, 10.0)
	var search_excerpt := _owner_number_row(card, "Символов фрагмента поиска", float(limits.get("search_excerpt_chars", 1200)), 1.0, 100.0)
	var archive_listing_chars := _owner_number_row(card, "Список файлов архива, символов (0 — скрыть)", float(limits.get("archive_listing_max_chars", 40000)), 0.0, 1000.0)
	var archive_listing_percent := _owner_number_row(card, "Доля текстового бюджета для списка архива, %", float(limits.get("archive_listing_percent", 25)), 0.0, 1.0)
	archive_listing_percent.max_value = 100.0
	archive_listing_percent.allow_greater = false
	var archive_entries := _owner_number_row(card, "Записей в архиве", float(limits.get("archive_max_entries", 5000)), 1.0, 100.0)
	var archive_expanded_mb := _owner_number_row(card, "Распакованный архив, МиБ", float(limits.get("archive_max_expanded", 512 * 1024 * 1024)) / 1048576.0, 1.0 / 1048576.0, 0.000001)
	var archive_member_mb := _owner_number_row(card, "Один текстовый файл архива, МиБ", float(limits.get("archive_text_member_max", 8 * 1024 * 1024)) / 1048576.0, 0.000001, 1.0)
	var archive_total_mb := _owner_number_row(card, "Текст из архива суммарно, МиБ", float(limits.get("archive_text_total_max", 32 * 1024 * 1024)) / 1048576.0, 0.000001, 1.0)
	var pdf_mb := _owner_number_row(card, "PDF для OCR, МиБ", float(limits.get("ocr_max_pdf_bytes", 256 * 1024 * 1024)) / 1048576.0, 1.0 / 1048576.0, 0.000001)
	var pdf_pages := _owner_number_row(card, "Страниц PDF", float(limits.get("ocr_max_pdf_pages", 1000)), 1.0, 10.0)
	var ocr_pages := _owner_number_row(card, "Страниц OCR", float(limits.get("ocr_max_pages", 500)), 1.0, 10.0)
	var analysis_timeout := _owner_number_row(card, "Время одного анализа, секунд", float(limits.get("analysis_timeout_seconds", 600)), 1.0, 30.0)
	var pending_jobs := _owner_number_row(card, "Ожидающих заданий Android", float(limits.get("android_pending_file_jobs", 8)), 1.0, 1.0)
	var input_mpx := _owner_number_row(card, "Исходное изображение OCR, мегапикселей", float(limits.get("ocr_max_input_pixels", 64000000)) / 1000000.0, 0.000001, 1.0)
	var render_mpx := _owner_number_row(card, "Рендер OCR, мегапикселей", float(limits.get("ocr_max_render_pixels", 8000000)) / 1000000.0, 0.000001, 0.000001)
	var advanced_fields := {}
	if OS.get_name() == "Windows":
		var advanced_labels := {
			"path_max_chars": "Windows: символов пути",
			"question_max_chars": "Windows: символов вопроса к файлу",
			"query_max_chars": "Windows: символов запроса к кешу",
			"cache_max_bytes": "Windows: байтов кеша файлов (0 — без лимита)",
			"epub_max_chapters": "Windows: разделов EPUB",
			"archive_text_entry_max": "Windows EPUB/RAR: байтов текстового элемента",
			"archive_text_entries": "Windows RAR: текстовых элементов",
			"vision_timeout_seconds": "Windows optional vision: ожидание, секунд (0 — без таймаута)",
			"ollama_health_timeout_ms": "Windows optional Ollama: проверка доступности, мс (0 — без таймаута)",
			"voice_health_timeout_ms": "Windows Voice: проверка доступности, мс (0 — без таймаута)",
			"client_health_timeout_seconds": "Windows File client: ожидание статуса, секунд (0 — без таймаута)",
			"client_tree_timeout_seconds": "Windows File client: ожидание дерева, секунд (0 — без таймаута)",
			"client_cache_timeout_seconds": "Windows File client: ожидание кеша, секунд (0 — без таймаута)",
			"ocr_max_render_scale_percent": "Windows PDF OCR: масштаб рендера, % (0 — предел только по пикселям)",
			"stt_timeout_seconds": "Windows STT: ожидание, секунд (0 — без таймаута)",
			"video_timeout_seconds": "Windows видео: ожидание ffmpeg, секунд (0 — без таймаута)",
			"video_max_frames": "Windows видео: извлекаемых кадров",
			"video_frame_interval_seconds": "Windows видео: интервал кадров, секунд",
			"video_frame_max_width": "Windows видео: ширина кадра, пикселей",
			"vision_image_max_width": "Windows optional vision: размер изображения, пикселей",
		}
		for key in advanced_labels:
			advanced_fields[key] = _owner_number_row(card, advanced_labels[key], float(limits.get(key, FileIntelligenceClient.OWNER_LIMIT_DEFAULTS[key])), float(FileIntelligenceClient.OWNER_LIMIT_MINIMUMS.get(key, 1)), 1.0)
	var state := Label.new()
	state.name = "SettingsFileLimitsStatus"
	state.text = "Сохранённые пределы Windows применит при следующем запуске модуля; текущую обработку не прерываем."
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	state.add_theme_font_size_override("font_size", 12)
	state.add_theme_color_override("font_color", MUTED)
	if not str(limits.get("persistence_error", "")).is_empty():
		state.text = "Ошибка чтения сохранённых пределов: " + str(limits.persistence_error)
		state.add_theme_color_override("font_color", WARNING)
	card.add_child(state)
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	card.add_child(actions)
	var apply := Button.new()
	apply.name = "SettingsFileLimitsApply"
	apply.text = "Сохранить пределы"
	apply.pressed.connect(func():
		var current := _file_intelligence_client()
		if current == null:
			state.text = "File Intelligence client не подключён."
			state.add_theme_color_override("font_color", WARNING)
			return
		var values := {
			"max_file_bytes": int(file_mb.value * 1048576.0),
			"max_text_chars": int(text_chars.value),
			"request_max_text_chars": int(request_chars.value),
			"spreadsheet_max_cells": int(spreadsheet_cells.value),
			"xls_max_rows": int(xls_rows.value),
			"tree_max_items": int(tree_items.value),
			"search_max_results": int(search_results.value),
			"search_excerpt_chars": int(search_excerpt.value),
			"archive_listing_max_chars": int(archive_listing_chars.value),
			"archive_listing_percent": int(archive_listing_percent.value),
			"archive_max_entries": int(archive_entries.value),
			"archive_max_expanded": int(archive_expanded_mb.value * 1048576.0),
			"archive_text_member_max": int(archive_member_mb.value * 1048576.0),
			"archive_text_total_max": int(archive_total_mb.value * 1048576.0),
			"ocr_max_pdf_bytes": int(pdf_mb.value * 1048576.0),
			"ocr_max_pdf_pages": int(pdf_pages.value),
			"ocr_max_pages": int(ocr_pages.value),
			"analysis_timeout_seconds": int(analysis_timeout.value),
			"android_pending_file_jobs": int(pending_jobs.value),
			"ocr_max_input_pixels": int(input_mpx.value * 1000000.0),
			"ocr_max_render_pixels": int(render_mpx.value * 1000000.0)
		}
		for key in advanced_fields: values[key] = int(advanced_fields[key].value)
		var result := current.apply_owner_limits(values, true, true)
		if not bool(result.get("ok", false)):
			state.text = str(result.get("error", "Пределы не сохранены."))
			state.add_theme_color_override("font_color", WARNING)
			return
		state.text = "Сохранено. На Windows действующий модуль применит пределы при следующем запуске."
		state.add_theme_color_override("font_color", GREEN)
	)
	actions.add_child(apply)
	var reset := Button.new()
	reset.name = "SettingsFileLimitsReset"
	reset.text = "Вернуть безопасные значения"
	reset.pressed.connect(func():
		file_mb.value = 1024
		text_chars.value = 160000
		request_chars.value = 500000
		spreadsheet_cells.value = 50000
		xls_rows.value = 10000
		tree_items.value = 5000
		search_results.value = 100
		search_excerpt.value = 1200
		archive_listing_chars.value = 40000
		archive_listing_percent.value = 25
		archive_entries.value = 5000
		archive_expanded_mb.value = 512
		archive_member_mb.value = 8
		archive_total_mb.value = 32
		pdf_mb.value = 256
		pdf_pages.value = 1000
		ocr_pages.value = 500
		analysis_timeout.value = 600
		pending_jobs.value = 8
		input_mpx.value = 64
		render_mpx.value = 8
		for key in advanced_fields: advanced_fields[key].value = FileIntelligenceClient.OWNER_LIMIT_DEFAULTS[key]
		apply.pressed.emit()
	)
	actions.add_child(reset)

func _file_intelligence_client() -> FileIntelligenceClient:
	var main := get_parent()
	if main == null:
		return null
	var manager = main.get("attachments")
	if manager is AttachmentManager:
		return manager.intelligence
	return null

func _build_autonomy_page(page: VBoxContainer) -> void:
	var autonomy_card := _add_card(page, "Автономное развитие", "Каждый кандидат проходит обязательные ограничения и проверки. Пользовательский master stop и откат сохраняются.")
	var autonomy := _autonomy_settings()
	var settings := autonomy.get_settings() if autonomy != null else {}
	var master := CheckButton.new()
	master.text = "Автономное обучение и развитие"
	master.button_pressed = bool(settings.get("master_enabled", false))
	master.disabled = autonomy == null
	master.toggled.connect(func(v): if autonomy != null: autonomy.set_master_enabled(v))
	autonomy_card.add_child(master)
	var learning := CheckButton.new()
	learning.text = "Пополнять Core Knowledge из проверенных исследований"
	learning.button_pressed = bool(settings.get("autonomous_learning", false))
	learning.disabled = autonomy == null
	learning.toggled.connect(func(v): if autonomy != null: autonomy.set_autonomous_learning(v))
	autonomy_card.add_child(learning)
	var cycles := CheckButton.new()
	cycles.text = "Запускать автономные циклы анализа"
	cycles.button_pressed = bool(settings.get("autonomous_cycles", false))
	cycles.disabled = autonomy == null
	cycles.toggled.connect(func(v): if autonomy != null: autonomy.set_autonomous_cycles(v))
	autonomy_card.add_child(cycles)
	var hot := CheckButton.new()
	hot.text = "Активировать только прошедшие проверки runtime-улучшения"
	hot.button_pressed = bool(settings.get("hot_improvements", false))
	hot.disabled = autonomy == null
	hot.toggled.connect(func(v): if autonomy != null: autonomy.set_hot_improvements(v))
	autonomy_card.add_child(hot)
	var core := CheckButton.new()
	core.text = "Создавать проверяемые кандидаты изменения ядра"
	core.button_pressed = bool(settings.get("core_candidates", false))
	core.disabled = autonomy == null
	core.toggled.connect(func(v): if autonomy != null: autonomy.set_core_candidates(v))
	autonomy_card.add_child(core)

	var status_card := _add_card(page, "Состояние")
	improvement_status = Label.new()
	improvement_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_card.add_child(improvement_status)
	var improvement_button := Button.new()
	improvement_button.text = "Открыть центр самоулучшения"
	improvement_button.pressed.connect(_open_self_improvement)
	status_card.add_child(improvement_button)

func _build_tools_page(page: VBoxContainer) -> void:
	var knowledge := _add_card(page, "База знаний", "Импорт документов, баз, шаблонов и алгоритмов в локальное Core Knowledge.")
	var knowledge_button := Button.new()
	knowledge_button.text = "Открыть базу знаний"
	knowledge_button.pressed.connect(func(): _open_surface("KnowledgeBase", "show_knowledge_base"))
	knowledge.add_child(knowledge_button)

	if _desktop_features():
		var computer := _add_card(page, "Компьютерный режим", "Отдельное явное разрешение на экран, мышь и клавиатуру. Без включения доступа действия запрещены.")
		var computer_button := Button.new()
		computer_button.text = "Настроить компьютерный режим"
		computer_button.disabled = OS.get_name() != "Windows" and not bool(ProjectSettings.get_setting("aurorafox/testing/desktop_preview", false))
		if computer_button.disabled:
			computer_button.tooltip_text = "Управление компьютером пока доступно только в Windows."
		computer_button.pressed.connect(func(): _open_surface("ComputerOverlay", "show_computer_panel"))
		computer.add_child(computer_button)

		var api := _add_card(page, "API и интеграции", "Локальные ключи и подключение приложений к тому же AgentCore и памяти %s." % Brand.DISPLAY_NAME)
		var api_button := Button.new()
		api_button.text = "Открыть API и интеграции"
		api_button.pressed.connect(func(): _open_surface("ApiSettings", "show_api_settings"))
		api.add_child(api_button)
	else:
		var mobile_note := _add_card(page, "Мобильная версия", "На Android здесь показываются только реально поддерживаемые локальные инструменты. Desktop-only функции не рисуются пустыми кнопками.")
		var note := Label.new()
		note.text = "«Работа» и локальный API доступны в настольной версии. Управление компьютером пока поддерживается в Windows."
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.add_theme_color_override("font_color", MUTED)
		mobile_note.add_child(note)

func _add_optional_ollama_card(page: VBoxContainer) -> void:
	var main := get_parent()
	var ai := main.get("ai") as AIClient if main != null else null
	var card := _add_card(page, "Помощник Ollama", "Необязательно. Обычный чат использует встроенный ИИ. Команда /ollama и вопрос передают локальной Ollama только этот вопрос, без истории и вложений.")
	if ai == null:
		var unavailable := Label.new()
		unavailable.text = "Помощник не подключён."
		card.add_child(unavailable)
		return
	var current_model := Label.new()
	current_model.text = "Модель для отдельных запросов: %s" % ai.compatibility_model
	card.add_child(current_model)
	var switch := CheckButton.new()
	switch.name = "SettingsOptionalOllama"
	switch.text = "Разрешить отдельные запросы Ollama"
	switch.button_pressed = ai.ollama_fallback_enabled()
	var light: bool = bool(DesktopLocalRuntime.current_memory_profile().light_memory)
	switch.disabled = light
	if light:
		switch.set_pressed_no_signal(false)
		switch.tooltip_text = "В режиме малой памяти используется только встроенный ИИ."
	card.add_child(switch)
	var state := Label.new()
	state.name = "SettingsOptionalOllamaStatus"
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	state.text = "Отдельные запросы выключены в режиме малой памяти. Проверка ничего не скачивает." if light else "Проверка покажет, запущена ли Ollama и есть ли нужная модель."
	card.add_child(state)
	var check := Button.new()
	check.name = "SettingsCheckOptionalOllama"
	check.text = "Проверить локальную модель"
	card.add_child(check)
	switch.toggled.connect(func(enabled: bool) -> void:
		ai.set_ollama_fallback(enabled)
	)
	check.pressed.connect(func() -> void:
		if check.disabled:
			return
		check.disabled = true
		state.text = "Проверяю локальную Ollama…"
		var result := await ai.ollama_status()
		if not is_instance_valid(check):
			return
		check.disabled = false
		state.text = _optional_ollama_status_text(result, ai.compatibility_model)
	)

static func _optional_ollama_status_text(result: Dictionary, model_name: String) -> String:
	if bool(result.get("ok", false)):
		return "Модель %s найдена и проверена." % model_name
	if bool(result.get("model_installed", false)):
		return "Модель %s найдена, но не прошла проверку размера или целостности." % model_name
	if bool(result.get("circuit_open", false)):
		return "Ollama временно недоступна после ошибки. Попробуйте чуть позже."
	if str(result.get("error", "")) == "optional_ollama_requires_loopback":
		return "Проверьте адрес Ollama: он должен указывать на этот компьютер."
	if bool(result.get("server", false)):
		if str(result.get("error", "")) != "Configured optional Ollama model is not installed":
			return "Не удалось прочитать список моделей Ollama."
		return "Ollama работает, но модель %s не установлена." % model_name
	if int(result.get("http", 0)) > 0:
		return "Ollama ответила ошибкой. Не удалось проверить модель."
	return "Не удалось подключиться к Ollama. Встроенный ИИ работает отдельно."

func _build_developer_page(page: VBoxContainer) -> void:
	# The test build intentionally shows this tab. A hidden tab or chat
	# keyword must not be used as authorization in a public release.
	_build_owner_resource_limits(page)
	_build_web_policy_card(page)
	if _desktop_features():
		_build_core_wait_limits(page)
		_build_file_intelligence_limits(page)
		_add_optional_ollama_card(page)
		if OS.has_feature("editor"):
			var autonomy := _autonomy_settings()
			var development := _add_card(page, "Локальная разработка", "Параметры рабочего дерева проекта. Не применяются в пользовательской сборке.")
			var dev_apply := CheckButton.new()
			dev_apply.text = "Применять проверенного кандидата к локальной копии"
			dev_apply.button_pressed = autonomy != null and bool(autonomy.get_settings().get("auto_apply_dev_checkout", false))
			dev_apply.disabled = autonomy == null
			dev_apply.toggled.connect(func(value): if autonomy != null: autonomy.set_auto_apply_dev_checkout(value))
			development.add_child(dev_apply)

func _build_web_policy_card(page: VBoxContainer) -> void:
	var reader := _public_web_manager()
	var limits: Dictionary = reader.owner_limits() if reader != null and reader.has_method("owner_limits") else {
		"max_urls_per_message": int(ProjectSettings.get_setting("aurorafox/web/max_urls_per_message", 3)),
		"max_redirects": int(ProjectSettings.get_setting("aurorafox/web/max_redirects", 5)),
		"max_extracted_chars": int(ProjectSettings.get_setting("aurorafox/web/max_extracted_chars", 240000)),
		"max_response_bytes": int(ProjectSettings.get_setting("aurorafox/web/max_response_bytes", 4 * 1024 * 1024)),
		"request_timeout_seconds": float(ProjectSettings.get_setting("aurorafox/web/request_timeout_seconds", 20.0))
	}
	var card := _fold_section(page, "Публичные ссылки", "Ограничения чтения страниц, которые вы попросили открыть.", "SettingsWebLimitsToggle")
	var url_count := _owner_number_row(card, "Ссылок в одном сообщении", float(limits.get("max_urls_per_message", 3)), 1.0, 1.0)
	var redirects := _owner_number_row(card, "Перенаправлений", float(limits.get("max_redirects", 5)), 0.0, 1.0)
	var response_mb := _owner_number_row(card, "Размер страницы или файла, МиБ", float(limits.get("max_response_bytes", 4 * 1024 * 1024)) / (1024.0 * 1024.0), 1.0 / 1048576.0, 0.000001)
	var extracted_chars := _owner_number_row(card, "Извлечённого текста, символов", float(limits.get("max_extracted_chars", 240000)), 1.0, 1000.0)
	var timeout := _owner_number_row(card, "Ожидание ответа, секунд (0 — без таймаута)", float(limits.get("request_timeout_seconds", 20.0)), 0.0, 1.0)
	var url_length := _owner_number_row(card, "Длина URL, символов", float(limits.get("max_url_length", 4096)), 1.0, 256.0)
	var title_chars := _owner_number_row(card, "Заголовок страницы, символов", float(limits.get("max_title_chars", 400)), 1.0, 50.0)
	var context_chars := _owner_number_row(card, "Контекст источника для ответа, символов", float(limits.get("context_chars", 24000)), 1.0, 1000.0)
	var state := Label.new()
	state.name = "SettingsWebPolicyStatus"
	state.text = "Пределы принадлежат владельцу. CAPTCHA, обязательный вход и чужой access control не обходятся."
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	state.add_theme_font_size_override("font_size", 12)
	state.add_theme_color_override("font_color", MUTED)
	if not str(limits.get("persistence_error", "")).is_empty():
		state.text = "Ошибка чтения сохранённых пределов: " + str(limits.persistence_error)
		state.add_theme_color_override("font_color", WARNING)
	card.add_child(state)
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	card.add_child(actions)
	var apply := Button.new()
	apply.name = "SettingsWebPolicyApply"
	apply.text = "Сохранить пределы"
	apply.pressed.connect(func():
		var current := _public_web_manager()
		var values := {
			"max_urls_per_message": int(url_count.value),
			"max_redirects": int(redirects.value),
			"max_extracted_chars": int(extracted_chars.value),
			"max_response_bytes": int(response_mb.value * 1024.0 * 1024.0),
			"request_timeout_seconds": timeout.value,
			"max_url_length": int(url_length.value),
			"max_title_chars": int(title_chars.value),
			"context_chars": int(context_chars.value)
		}
		var temporary := false
		if current == null:
			current = PublicWebManager.new()
			temporary = true
		var result: Dictionary = current.call("apply_owner_limits", values, true)
		if temporary: current.free()
		if not bool(result.get("ok", false)):
			state.text = str(result.get("error", "Пределы не сохранены."))
			state.add_theme_color_override("font_color", WARNING)
			return
		state.text = "Сохранено. Пределы веб-чтения применены."
		state.add_theme_color_override("font_color", GREEN)
	)
	actions.add_child(apply)
	var reset := Button.new()
	reset.name = "SettingsWebPolicyReset"
	reset.text = "Вернуть безопасные значения"
	reset.pressed.connect(func():
		url_count.value = 3
		redirects.value = 5
		extracted_chars.value = 240000
		response_mb.value = 4
		timeout.value = 20
		url_length.value = 4096
		title_chars.value = 400
		context_chars.value = 24000
		apply.pressed.emit()
	)
	actions.add_child(reset)

func _owner_number_row(parent: VBoxContainer, label_text: String, value: float, minimum: float, step: float) -> SpinBox:
	var row: Container = HBoxContainer.new() if _is_mobile_layout() else HFlowContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.add_theme_constant_override("h_separation", 10)
	parent.add_child(row)
	var label := Label.new()
	label.text = label_text
	label.set_meta(&"settings_search_caption", label_text)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)
	var field := SpinBox.new()
	field.custom_minimum_size.x = 150
	field.min_value = minimum
	field.max_value = 4096.0
	field.allow_greater = true
	# Keep exact integer values in the field; only the arrows use the
	# coarse step. A step of 1000 with a minimum of 1 rounded 160000 to 160001.
	field.step = 1.0 if is_equal_approx(step, roundf(step)) and is_equal_approx(minimum, roundf(minimum)) else step
	field.custom_arrow_step = step
	field.value = value
	row.add_child(field)
	return field

func _public_web_manager() -> Node:
	var main := get_parent()
	if main == null:
		return null
	var value = main.get("public_web")
	return value if value is Node else null

func _build_updates_page(page: VBoxContainer) -> void:
	var updater := _update_manager()
	var manual_component := updater != null and updater.has_method("uses_manual_component_updates") and bool(updater.call("uses_manual_component_updates"))
	var update_settings: Dictionary = {}
	if updater != null and updater.has_method("get_settings"):
		var raw = updater.call("get_settings")
		if raw is Dictionary:
			update_settings = raw
	var card := _add_card(page, "Стабильный канал", "Пакеты проходят проверку целостности и доверия. Ошибка сети не мешает работе текущей локальной версии.")
	if updater == null:
		var unavailable := Label.new()
		unavailable.text = "Модуль обновлений сейчас не подключён. Текущая локальная версия продолжает работать."
		unavailable.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		unavailable.add_theme_color_override("font_color", WARNING)
		card.add_child(unavailable)

	var auto_check := CheckButton.new()
	update_auto_check = auto_check
	auto_check.text = "Автоматически проверять обновления"
	auto_check.button_pressed = bool(update_settings.get("auto_check", true))
	auto_check.disabled = updater == null
	auto_check.toggled.connect(func(v): _set_update_option("set_auto_check", v))
	card.add_child(auto_check)
	var auto_download := CheckButton.new()
	update_auto_download = auto_download
	auto_download.text = "Автоматически скачивать проверенные обновления"
	auto_download.button_pressed = bool(update_settings.get("auto_download", true))
	auto_download.disabled = updater == null
	auto_download.toggled.connect(func(v): _set_update_option("set_auto_download", v))
	card.add_child(auto_download)
	auto_download.visible = not manual_component
	var auto_apply := CheckButton.new()
	update_auto_apply = auto_apply
	auto_apply.text = "Автоматически применять проверенные обновления"
	auto_apply.button_pressed = bool(update_settings.get("auto_apply", true))
	auto_apply.disabled = updater == null
	auto_apply.toggled.connect(func(v): _set_update_option("set_auto_apply", v))
	card.add_child(auto_apply)
	auto_apply.visible = not manual_component
	if OS.get_name() == "Windows":
		var install_hint := Label.new()
		install_hint.text = "Трен проверяет новые версии автоматически. Скачивание и установка начнутся после нажатия кнопки обновления." if manual_component else "При включённой автоустановке TRENVOQ AI скачает подписанное обновление и перезапустится, когда не занят и нет черновика. Значок также позволяет запустить установку вручную."
		install_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.add_child(install_hint)
	update_status = Label.new()
	update_status.text = "Канал: стабильный (stable)" if updater != null else "Модуль обновлений не подключён"
	update_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	update_status.add_theme_color_override("font_color", MUTED)
	card.add_child(update_status)
	var update_button := Button.new()
	update_button.text = "Проверить обновления сейчас"
	update_button.disabled = updater == null
	update_button.pressed.connect(_check_updates)
	card.add_child(update_button)

func _sync_update_switches(value: Dictionary) -> void:
	if is_instance_valid(update_auto_check):
		update_auto_check.set_pressed_no_signal(bool(value.get("auto_check", false)))
	if is_instance_valid(update_auto_download):
		update_auto_download.set_pressed_no_signal(bool(value.get("auto_download", false)))
	if is_instance_valid(update_auto_apply):
		update_auto_apply.set_pressed_no_signal(bool(value.get("auto_apply", false)))
	var warning := str(value.get("_storage_warning", ""))
	if is_instance_valid(update_status):
		if not warning.is_empty():
			update_status.text = warning
			update_status.add_theme_color_override("font_color", WARNING)
		elif not _last_update_settings_warning.is_empty() and update_status.text == _last_update_settings_warning:
			update_status.text = "Канал: стабильный (stable)"
			update_status.add_theme_color_override("font_color", MUTED)
	_last_update_settings_warning = warning

func _set_update_option(method_name: String, value: bool) -> void:
	var updater := _update_manager()
	if updater != null and updater.has_method(method_name):
		updater.call(method_name, value)

func _slider_row(label_text: String, initial: float, minimum: float, maximum: float, step: float, changed: Callable, disabled := false) -> VBoxContainer:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 4)
	var top := HBoxContainer.new()
	root.add_child(top)
	var label := Label.new()
	label.text = label_text
	label.set_meta(&"settings_search_caption", label_text)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(label)
	var value_label := Label.new()
	value_label.text = "%.2f" % initial
	value_label.custom_minimum_size.x = 52
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_color_override("font_color", MUTED)
	top.add_child(value_label)
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.value = initial
	slider.editable = not disabled
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.value_changed.connect(changed)
	slider.value_changed.connect(func(v): value_label.text = "%.2f" % v)
	root.add_child(slider)
	return root

func _show_setup_node(name: String) -> void:
	var main := get_parent()
	if main == null or OS.get_name() != "Windows":
		return
	var node := main.get_node_or_null(name)
	if node == null:
		return
	if node.has_method("show_setup"):
		_open_surface(name, "show_setup")
		return
	var child = node.get("popup")
	if child is Window:
		var dialog := preload("res://scripts/trenvoq_persistent_dialog.gd")
		dialog.open(child, get_window(), child.size)
		_return_from_surface(child)

func _open_surface(node_name: String, method_name: String) -> void:
	var main := get_parent()
	if main == null:
		return
	var node := main.get_node_or_null(node_name)
	if node == null or not node.has_method(method_name):
		return
	node.call(method_name)
	var child = node.get("popup")
	if child is Window and child.visible:
		_return_from_surface(child)

func _return_from_surface(child: Window) -> void:
	var key := "general"
	for candidate: String in nav_indices:
		if int(nav_indices[candidate]) == page_stack.current_tab:
			key = candidate
			break
	popup.hide()
	# Moving into a sub-window must not lose the parent's location. Show the
	# same page only after the child has explicitly closed.
	child.visibility_changed.connect(func() -> void:
		if not child.visible:
			show_settings.call_deferred(key)
	, CONNECT_ONE_SHOT)

func _sync_status() -> void:
	await _refresh_local_status()
	await _refresh_file_status()
	await _refresh_index_status()
	_sync_improvement_status()

func _refresh_local_status() -> void:
	var voice := _voice_manager()
	if voice_status != null:
		var ready := false
		if voice != null:
			ready = bool(voice.get("backend_is_ready"))
		voice_status.text = "Голосовой модуль: %s" % ("готов" if ready else "не подключён")
		voice_status.add_theme_color_override("font_color", GREEN if ready else MUTED)
	await _sync_core_status()

func _sync_core_status() -> void:
	if core_status == null:
		return
	var main := get_parent()
	if main == null:
		core_status.text = "Локальный ИИ: интерфейс не подключён"
		return
	var ai = main.get("ai")
	if not ai is AIClient:
		core_status.text = "Локальный ИИ: клиент не подключён"
		return
	var available: bool = bool(await ai.is_available())
	var readiness := _core_readiness_label(available, ai.runtime_info())
	core_status.text = readiness[0]
	core_status.add_theme_color_override("font_color", readiness[1])

static func _core_readiness_label(available: bool, info: Dictionary) -> Array:
	if not available:
		return ["Локальный ИИ недоступен. Проверьте наличие движка и модели.", WARNING]
	if not str(info.get("last_local_error", "")).is_empty():
		return ["Локальный ИИ установлен, но последний запрос завершился ошибкой.", WARNING]
	if not str(info.get("last_model_path", "")).is_empty():
		return ["Локальный ИИ ответил в этом сеансе.", GREEN]
	return ["Локальный ИИ установлен. В этом сеансе ещё не проверялся.", MUTED]

func _refresh_file_status() -> void:
	if file_status == null:
		return
	var main := get_parent()
	if main == null:
		return
	var manager = main.get("attachments")
	if not manager is AttachmentManager:
		file_status.text = "Разбор файлов: модуль не подключён"
		return
	var result: Dictionary = await manager.intelligence.health()
	if bool(result.get("standby", false)):
		file_status.text = "Разбор файлов установлен и запустится при работе с файлом."
		return
	if not result.get("ok", false):
		match OS.get_name():
			"Windows":
				file_status.text = "Разбор файлов: требуется подготовка модуля."
			"Android":
				file_status.text = "Разбор файлов: модуль Android недоступен."
			_:
				file_status.text = "В этой сборке Linux чат читает обычные текстовые вложения (например, TXT, Markdown и CSV). Расширенный разбор вложений недоступен. База знаний работает отдельно."
		return
	if not _desktop_features():
		file_status.text = "Разбор файлов: модуль Android • PDF/DOCX/XLSX/PPTX/ZIP • распознавание текста на изображениях пока ограничено"
	else:
		file_status.text = "Разбор файлов: готов • изображения — %s • распознавание речи — %s" % [
			"подключено" if result.get("vision_online", false) else "не подключено",
			"подключено" if result.get("voice_online", false) else "не подключено"
		]

func _clear_file_cache() -> void:
	if OS.get_name() not in ["Windows", "Android"]:
		return
	var main := get_parent()
	if main == null:
		return
	var manager = main.get("attachments")
	if manager is AttachmentManager:
		var result: Dictionary = await manager.clear_file_cache()
		if file_status != null:
			file_status.text = ("Кэш файлов очищен" if not _desktop_features() else "Кэш очищен: %s" % str(result.get("removed", 0))) if result.get("ok", false) else "Не удалось очистить кэш"

func _project_bridge() -> ProjectIndexToolBridge:
	var main := get_parent()
	if main == null:
		return null
	return main.get_node_or_null("ProjectIndexTools") as ProjectIndexToolBridge

func _refresh_project_list() -> void:
	if project_select == null:
		return
	project_select.clear()
	var bridge := _project_bridge()
	if bridge == null:
		if project_status != null:
			project_status.text = "Индекс проектов: модуль не подключён"
		return
	var roots := bridge.access.all_roots()
	for root in roots:
		project_select.add_item(str(root).get_file() if not str(root).get_file().is_empty() else str(root))
		project_select.set_item_metadata(project_select.item_count - 1, root)
	if roots.is_empty():
		project_select.add_item("Нет доверенных папок")
		project_select.set_item_disabled(0, true)
		if project_status != null:
			project_status.text = "Выбери локальную папку проекта для индексирования." if OS.get_name() == "Windows" else ("Можно добавить папку в локальный список доверенных." if _desktop_features() else "Управление доверенными папками доступно в настольном клиенте.")
	else:
		_refresh_index_status()

func _selected_project() -> String:
	if project_select == null or project_select.item_count == 0:
		return ""
	var value = project_select.get_item_metadata(project_select.selected)
	return str(value) if value != null else ""

func _on_project_selected(path: String) -> void:
	var bridge := _project_bridge()
	if bridge == null:
		return
	if not bridge.access.add_root(path):
		project_status.text = "Не удалось добавить папку проекта."
		return
	_refresh_project_list()
	for i in range(project_select.item_count):
		if str(project_select.get_item_metadata(i)) == bridge.access.normalize(path):
			project_select.selected = i
			break
	if OS.get_name() == "Windows":
		await _index_selected_project()
	else:
		project_status.text = "Папка добавлена в локальный список. Индексирование в этой сборке недоступно."

func _index_selected_project() -> void:
	if OS.get_name() != "Windows":
		return
	var root := _selected_project()
	var bridge := _project_bridge()
	if root.is_empty() or bridge == null:
		if project_status != null:
			project_status.text = "Сначала выбери папку проекта."
		return
	project_status.text = "Индексирую изменившиеся файлы…"
	var result: Dictionary = await bridge.index.index_project(root, 30000, false)
	if result.get("ok", false):
		project_status.text = "Индекс готов: %d файлов • обновлено %d • %d мс" % [int(result.get("total_files", 0)), int(result.get("updated_files", 0)), int(result.get("elapsed_ms", 0))]
	else:
		project_status.text = "Индекс проектов не подключён в этой сборке Linux." if OS.get_name() == "Linux" else "Ошибка индекса: %s" % str(result.get("error", "unknown"))

func _refresh_index_status() -> void:
	if project_status == null:
		return
	if OS.get_name() != "Windows":
		project_status.text = "Индекс проектов доступен в Windows-клиенте."
		return
	var root := _selected_project()
	var bridge := _project_bridge()
	if root.is_empty() or bridge == null:
		return
	var result: Dictionary = await bridge.index.status(root)
	if result.get("ok", false):
		project_status.text = "Индекс: %d файлов • %s" % [int(result.get("files", 0)), JSON.stringify(result.get("languages", {}))]

func _remove_selected_project() -> void:
	var root := _selected_project()
	var bridge := _project_bridge()
	if root.is_empty() or bridge == null:
		return
	if OS.get_name() == "Windows":
		await bridge.index.clear(root)
	bridge.access.remove_root(root)
	_refresh_project_list()

func _runtime_extensions() -> RuntimeExtensionManager:
	var main := get_parent()
	if main == null:
		return null
	return main.get_node_or_null("RuntimeExtensions") as RuntimeExtensionManager

func _autonomy_settings() -> AutonomySettingsManager:
	var main := get_parent()
	if main == null:
		return null
	return main.get_node_or_null("AutonomySettings") as AutonomySettingsManager

func _sync_improvement_status() -> void:
	if improvement_status == null:
		return
	var manager := _runtime_extensions()
	var autonomy := _autonomy_settings()
	if manager == null:
		improvement_status.text = "Runtime-расширения: менеджер не подключён"
		return
	var items := manager.list_extensions()
	var active := 0
	for item in items:
		if bool(item.get("active", false)):
			active += 1
	var mode := "управление автономностью ещё подключается"
	if autonomy != null:
		var state := autonomy.status()
		mode = "автономность включена" if bool(state.get("master_enabled", false)) else "автономность полностью остановлена пользователем"
	improvement_status.text = "%s • runtime-расширения %d/%d • sandbox-проверка: %s" % [mode, active, items.size(), "изолированная проверка кандидатов Windows" if OS.get_name() == "Windows" else "проверка кандидатов ядра доступна только в Windows"]

func _open_self_improvement() -> void:
	_open_surface("SelfImprovementCenter", "show_center")

func _check_updates() -> void:
	var updater := _update_manager()
	if updater == null or not updater.has_method("check_for_updates"):
		if update_status != null:
			update_status.text = "Модуль обновлений не подключён"
			update_status.add_theme_color_override("font_color", WARNING)
		return
	if update_status != null:
		update_status.text = "Проверяю подписанный stable-релиз…"
		update_status.add_theme_color_override("font_color", MUTED)
	await updater.call("check_for_updates", true)


func _build_core_wait_limits(page: VBoxContainer) -> void:
	var card := _fold_section(page, "Ожидание ответа локального ИИ", "Тайм-ауты и объём ответа на Windows и Linux. Ноль отключает предел; запрос можно отменить.", "SettingsCoreWaitToggle")
	var limits := CoreWaitPolicy.limits()
	var stall := _owner_number_row(card, "Без прогресса, секунд", float(limits.stall_timeout_seconds), 0, 1)
	var total := _owner_number_row(card, "Всего на запрос, секунд (0 — без предела)", float(limits.total_timeout_seconds), 0, 1)
	var bytes := _owner_number_row(card, "Объём потокового ответа, МиБ (0 — без предела)", float(limits.response_max_bytes) / 1048576.0, 0, 0.000001)
	var state := Label.new()
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(state)
	var apply := Button.new()
	apply.name = "SettingsCoreWaitApply"
	apply.text = "Сохранить пределы Core"
	apply.pressed.connect(func():
		var err := CoreWaitPolicy.save({"stall_timeout_seconds": stall.value, "total_timeout_seconds": total.value, "response_max_bytes": int(bytes.value * 1048576.0)})
		state.text = "Сохранено. Пределы применяются к новым запросам." if err == OK else "Не удалось сохранить: %s" % error_string(err)
	)
	card.add_child(apply)

	var cancel := Button.new()
	cancel.name = "SettingsCoreRequestCancel"
	cancel.text = "Отменить текущие запросы Core"
	cancel.pressed.connect(func():
		var main := get_parent()
		var ai = main.get("ai") if main != null else null
		if ai is AIClient:
			ai.core_runtime.desktop_runtime.cancel_active_requests()
			state.text = "Отмена отправлена. Core остаётся запущенным."
		else:
			state.text = "Клиент Core не подключён."
	)
	card.add_child(cancel)


# 1.6 local diagnostic: group the existing resource controls by purpose.
# No limits, defaults, persistence keys or policy logic change.
const OWNER_RESOURCE_GROUPS := {
	"chat": "Ответы, контекст и личная память",
	"knowledge": "Данные, база знаний и файлы",
	"voice": "Голос",
	"work": "Работа и программирование",
	"computer": "Компьютер и песочница",
	"projects": "Проекты и индексация кода",
	"research": "Исследования",
	"evolution": "Автономное развитие и обучение",
	"other": "Другие технические пределы",
}

static func _owner_resource_group(key: String) -> String:
	if key.begins_with("tool_computer_"):
		return "computer"
	if key.begins_with("project_index_"):
		return "projects"
	if key.begins_with("agent_history_") or key.begins_with("agent_recent_") or key == "agent_retrieval_items":
		return "chat"
	var prefix := key.get_slice("_", 0)
	if prefix in ["chat", "terse", "direct", "memory", "context", "core", "feedback"]:
		return "chat"
	if prefix in ["knowledge", "attachment", "android", "json", "index", "vector", "dedupe"]:
		return "knowledge"
	if prefix in ["voice", "speech"]:
		return "voice"
	if prefix in ["agent", "tool", "work", "experience", "code", "task", "reflection", "verification", "skill"]:
		return "work"
	if prefix in ["computer", "sandbox", "workspace"]:
		return "computer"
	if prefix == "research":
		return "research"
	if prefix in ["candidate", "hot", "learning", "evolution", "coordinator", "improvement"]:
		return "evolution"
	return "other"

func _resource_group_fold(parent: VBoxContainer, group: String) -> VBoxContainer:
	var toggle := Button.new()
	toggle.name = "SettingsOwnerGroup_" + group
	toggle.text = str(OWNER_RESOURCE_GROUPS[group])
	toggle.toggle_mode = true
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	parent.add_child(toggle)
	var details := VBoxContainer.new()
	details.name = "SettingsOwnerGroupDetails_" + group
	details.visible = false
	details.add_theme_constant_override("separation", 9)
	details.set_meta(&"settings_search_fold_toggle", toggle)
	toggle.toggled.connect(func(expanded: bool) -> void: details.visible = expanded)
	parent.add_child(details)
	return details

func _build_owner_resource_limits(page: VBoxContainer) -> void:
	var card := _add_card(page, "Ресурсные пределы", "Ноль отключает предел там, где он доступен. Пакет индексации и защитные пределы Android XLS — положительные значения. Большие значения увеличивают расход памяти и контекста модели. Уменьшение лимита записей может удалить старые записи при следующем добавлении; уже удалённое не восстанавливается. Настройки применяются к последующим операциям.")
	var details := VBoxContainer.new()
	details.name = "SettingsOwnerResourceDetails"
	details.visible = false
	var toggle := Button.new()
	toggle.name = "SettingsOwnerResourceToggle"
	toggle.text = "Показать ресурсные пределы"
	toggle.toggle_mode = true
	details.set_meta(&"settings_search_fold_toggle", toggle)
	toggle.toggled.connect(func(expanded: bool) -> void:
		details.visible = expanded
		toggle.text = "Скрыть ресурсные пределы" if expanded else "Показать ресурсные пределы"
	)
	card.add_child(toggle)
	card.add_child(details)
	var values := OwnerResourcePolicy.limits()
	var fields := {}
	var group_fields := {}
	for key in OwnerResourcePolicy.DEFAULTS:
		if key in ["chat_max_tokens", "terse_max_tokens"] and not _desktop_features(): continue
		var group := _owner_resource_group(str(key))
		if not group_fields.has(group): group_fields[group] = []
		group_fields[group].append(key)
	for group in OWNER_RESOURCE_GROUPS:
		if not group_fields.has(group): continue
		var group_box := _resource_group_fold(details, str(group))
		for key in group_fields[group]:
			var field := _owner_number_row(group_box, str(OwnerResourcePolicy.LABELS[key]), float(values[key]), OwnerResourcePolicy.minimum(str(key)), 1)
			field.name = "SettingsOwnerResource_" + str(key)
			field.set_meta(&"owner_resource_key", key)
			fields[key] = field
	var state := Label.new()
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(state)
	var apply := Button.new()
	apply.name = "SettingsOwnerResourceApply"
	apply.text = "Сохранить ресурсные пределы"
	apply.pressed.connect(func():
		var selected := {}
		for key in fields: selected[key] = fields[key].value
		var err := OwnerResourcePolicy.save(selected)
		state.text = "Сохранено для последующих операций." if err == OK else "Не удалось сохранить: %s" % error_string(err)
	)
	details.add_child(apply)
