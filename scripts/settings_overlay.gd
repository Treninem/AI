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
	"обработка файлов": "разбор файлов file intelligence",
	"автоозвучивать ответы": "озвучивать ответы",
	"добавить ярлык": "создать ярлык trenvoq ai исправить старый ярлык",
	"обновления": "стабильный канал stable-канал",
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
var _settings_content: VBoxContainer
var _confirmation_host: VBoxContainer
var _confirmation_epoch := 0
var _confirmation_cancel: Callable
var _confirmation_underlay: Control
var _inline_surface_host: VBoxContainer
var _inline_surface_node: Node
var _help_return_to_app := false
var page_stack: TabContainer
var nav_buttons: Array[Button] = []
var nav_keys: Array[String] = []
var nav_indices: Dictionary = {}
var mobile_nav: OptionButton

var core_status: Label
var core_request_status: Label
var update_status: Label
var update_interval: SpinBox
var _manual_update_check_pending := false
var _update_check_button: Button
var _update_button_poll := 0.0
var general_file_status: Label
var _project_reindex: Button
var _project_remove: Button
var _project_clear: Button
var _project_epoch := 0
var _project_busy := false
var _project_add: Button
var update_auto_check: CheckButton
var update_auto_download: CheckButton
var update_auto_apply: CheckButton
var _last_update_settings_warning := ""
var file_status: Label
var file_cache_button: Button
var file_cache_result: Label
var _file_cache_inflight := false
var voice_status: Label
var project_status: Label
var improvement_status: Label
var _improvement_host: VBoxContainer
var _improvement_fold: Button
var _auto_improvement_status: Label
var _auto_improvement_button: Button
var project_picker: FileDialog
var project_select: OptionButton

func _ready() -> void:
	_build_ui()
	_bind_runtime_signals()
	call_deferred("_label_mobile_account")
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
	if update_status != null:
		update_status.text = "Обновление сейчас недоступно • %s" % message
		update_status.add_theme_color_override("font_color", WARNING)

func _on_voice_backend_status(ready: bool, _info: Dictionary) -> void:
	if voice_status != null:
		voice_status.text = "Голосовой модуль: %s" % ("подключён, звук не проверен" if ready else "не подключён")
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
	if get_parent().has_method("_cancel_chat_edit"):
		get_parent().call("_cancel_chat_edit")
	_label_mobile_account()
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
	_sync_update_check_button()
	_sync_improvement_status()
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


func _label_mobile_account() -> void:
	if mobile_nav == null: return
	var account := -1
	var developer := -1
	for i in range(mobile_nav.item_count):
		var key := str(mobile_nav.get_item_metadata(i))
		if key == "account": account = i
		if key == "developer": developer = i
	if account < 0: return
	mobile_nav.set_item_text(account, "Аккаунт и память • В разработке")
	# The personal page is injected after the original settings constructor.
	# Keep Developer last without changing any page identifiers or session logic.
	if developer >= 0 and account > developer:
		mobile_nav.set_item_text(developer, "Аккаунт и память • В разработке")
		mobile_nav.set_item_metadata(developer, "account")
		mobile_nav.set_item_text(account, "Для разработчика")
		mobile_nav.set_item_metadata(account, "developer")

func _desktop_visibility_changed() -> void:
	if popup.visible:
		return
	_cancel_inline_confirmation()
	_cancel_improvement_removal()
	_close_inline_surface()
	_settings_search_epoch += 1
	_clear_settings_search_flash()

func _close_settings() -> void:
	if _cancel_improvement_removal():
		return
	if is_instance_valid(_confirmation_host):
		_cancel_inline_confirmation()
		return
	if is_instance_valid(_inline_surface_host):
		if is_instance_valid(_inline_surface_node) and _inline_surface_node.has_method("back_inline_page") and _inline_surface_node.call("back_inline_page"):
			return
		var return_to_app := _help_return_to_app
		_close_inline_surface()
		if return_to_app:
			popup.hide()
		return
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
		_style_compact_action(done)
		# The icon-only Back action retains its current accessible caption.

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

	_settings_content = VBoxContainer.new()
	_settings_content.name = "SettingsContent"
	_settings_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_settings_content)
	if _is_mobile_layout():
		_build_mobile_navigation(_settings_content)
	else:
		_build_desktop_navigation(_settings_content)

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
	if is_instance_valid(_inline_surface_node) and _inline_surface_node.has_method("inline_picker_visible") and _inline_surface_node.call("inline_picker_visible"):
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
	for item in [["general", "Основное"], ["voice", "Голос"], ["files", "Файлы и проекты"], ["autonomy", "Автономность"], ["tools", "Инструменты и подключения"], ["developer", "Для разработчика"]]:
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
	_add_nav_button(parent, "tools", "Инструменты и подключения")
	_add_nav_button(parent, "developer", "Для разработчика")

func _add_nav_button(parent: Container, key: String, text: String) -> void:
	var button := Button.new()
	button.name = "SettingsNav_" + key
	button.text = text + " • В разработке" if key == "account" else text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size = Vector2(0, 36)
	button.icon = _desktop_nav_icon(key)
	button.expand_icon = true
	button.add_theme_constant_override(&"icon_max_width", 25)
	button.add_theme_constant_override(&"h_separation", 7)
	button.clip_text = false
	button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.tooltip_text = button.text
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
	var general := _page("general", "Основное", "")
	_build_general_page(general)
	_build_updates_page(general)
	nav_indices["updates"] = nav_indices["general"]
	_build_voice_page(_page("voice", "Голос", ""))
	_build_files_page(_page("files", "Файлы и проекты", ""))
	_build_autonomy_page(_page("autonomy", "Автономность", ""))
	_build_tools_page(_page("tools", "Инструменты и подключения", ""))
	_build_developer_page(_page("developer", "Для разработчика", "Дополнительные пределы. Меняйте только при необходимости."))
	if not _is_mobile_layout():
		_compact_controls(page_stack)
		for node in page_stack.find_children("*", "Button", true, false):
			# Wrap full-width controls, not the compact buttons in Flow/HBox rows.
			# Godot's flow minimum size for a wrapping button can turn it into a
			# very tall, nearly zero-width strip even on a wide window.
			if node is CheckButton:
				(node as Button).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

func _scroll_style(fill: Color, radius: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.set_corner_radius_all(radius)
	style.set_content_margin(SIDE_LEFT, 4)
	style.set_content_margin(SIDE_RIGHT, 4)
	return style

func _page(key: String, title_text: String, subtitle_text: String) -> VBoxContainer:
	if key == "account": _label_mobile_account()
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
	title.text = title_text + " • В разработке" if key == "account" else title_text
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_font_size_override("font_size", 24 if _is_mobile_layout() else 20)
	title.add_theme_color_override("font_color", WHITE)
	box.add_child(title)
	var subtitle := Label.new()
	subtitle.text = "Вход и синхронизация пока не подтверждены." if key == "account" else subtitle_text
	subtitle.visible = not subtitle.text.is_empty()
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
		if key == "updates": continue
		var scroller := page_stack.get_child(int(nav_indices[key])) as ScrollContainer
		if scroller == null:
			continue
		for node in scroller.find_children("*", "Control", true, false):
			var control := node as Control
			if not _settings_search_indexable(control, scroller):
				continue
			var caption := str(control.get_meta(&"settings_search_caption", ""))
			if caption.is_empty() and control is Button:
				caption = (control as Button).text
			var terms := str(control.get_meta(&"settings_search_terms", ""))
			if control is OptionButton:
				for i in range(control.item_count): terms += " " + control.get_item_text(i)
			var title := _settings_search_normalize(caption + " " + terms)
			var old_caption := str(SETTINGS_SEARCH_ALIASES.get(_settings_search_normalize(caption), ""))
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
	if key == "updates": key = "general"
	if page_stack == null or not nav_indices.has(key):
		return
	_cancel_inline_confirmation()
	_cancel_improvement_removal()
	_close_inline_surface()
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
	var core := _add_card(page, "Локальный ИИ TRENVOQ AI")
	core_status = Label.new()
	core_status.name = "SettingsCoreStatus"
	core_status.text = "Проверяю наличие компонентов локального ИИ…"
	core_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	core_status.tooltip_text = "Состояние установки, без пробного запроса к модели."
	core.add_child(core_status)
	core_request_status = Label.new()
	core_request_status.name = "SettingsCoreRequestStatus"
	core_request_status.text = "Последний запрос ядра: пока нет данных."
	core_request_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	core_request_status.tooltip_text = "История последнего завершённого запроса к ядру, в том числе внутренних запросов. Это не проверка пользовательского ответа."
	core.add_child(core_request_status)

	var local := _add_card(page, "Локальные модули")
	voice_status = Label.new()
	voice_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	local.add_child(voice_status)
	general_file_status = Label.new()
	general_file_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	local.add_child(general_file_status)
	var refresh := Button.new()
	refresh.text = "Обновить состояние ИИ и голоса"
	refresh.tooltip_text = "Только состояние, без запуска проверки ответа или звука."
	refresh.pressed.connect(_sync_status)
	local.add_child(refresh)

	if OS.get_name() == "Windows" and not OS.has_feature("editor"):
		var shortcut := _add_card(page, "Ярлык на рабочем столе")
		var repair := Button.new()
		repair.name = "SettingsRepairDesktopShortcut"
		repair.text = "Добавить ярлык"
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
			result.text = "Windows ещё обрабатывает запрос. Дождитесь завершения."
			while OS.is_process_running(pid):
				await get_tree().create_timer(1).timeout
				if not is_instance_valid(button) or not is_instance_valid(result): return
	var code := OS.get_process_exit_code(pid) if pid != -1 else -1
	button.disabled = false
	match code:
		0: result.text = "Ярлык TRENVOQ AI готов."
		13: result.text = "Правильный ярлык уже есть."
		14: result.text = "Ярлык готов. Чужой старый ярлык сохранён."
		15: result.text = "Не удалось подтвердить восстановление ярлыка. Проверьте рабочий стол."
		12: result.text = "Не удалось создать или проверить ярлык."
		10: result.text = "Подходящий старый ярлык не найден."
		11: result.text = "На рабочем столе уже есть объект TRENVOQ AI. Он не был изменён."
		_: result.text = "Не удалось создать ярлык. Старый ярлык не менялся."

func _build_voice_page(page: VBoxContainer) -> void:
	var voice := _voice_manager()
	var voice_supported := voice != null and OS.get_name() in ["Windows", "Android"]
	var explicit_voice := voice != null and voice.has_method("say_explicit") and voice.has_method("start_listening") and voice.has_method("stop_listening")
	var basic := _add_card(page, "Параметры голоса")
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
	voice_enabled.visible = not explicit_voice
	voice_enabled.toggled.connect(_set_voice_enabled)
	basic.add_child(voice_enabled)

	var speak := CheckButton.new()
	speak.text = "Автоозвучивать ответы"
	speak.button_pressed = bool(_voice_value("auto_speak", false if explicit_voice else true)) and bool(_voice_value("enabled", true))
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
	mic_row.visible = not explicit_voice
	var mic_label := Label.new()
	mic_label.text = "Режим"
	mic_label.set_meta(&"settings_search_caption", "Режим микрофона")
	mic_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mic_row.add_child(mic_label)
	var mic_mode := OptionButton.new()
	mic_mode.disabled = not voice_supported
	mic_mode.set_meta(&"settings_search_caption", "Режим микрофона")
	mic_label.remove_meta(&"settings_search_caption")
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
	prepare.name = "SettingsVoiceSetupToggle"
	prepare.text = "Установка голосового модуля ▾"
	if explicit_voice:
		# Keep the privacy behavior discoverable without a permanent filler row.
		(mic.get_child(0) as Label).tooltip_text = "Микрофон включается только по вашему действию в чате."
	prepare.visible = _desktop_features()
	prepare.disabled = OS.get_name() != "Windows"
	if prepare.disabled:
		prepare.tooltip_text = "Установщик голосового модуля доступен в Windows."
	prepare.pressed.connect(func(): _show_setup_node("VoiceSetup"))
	mic.add_child(prepare)
	_add_inline_setup(mic, prepare, "VoiceSetup", "SettingsVoiceSetupInline")

func _build_files_page(page: VBoxContainer) -> void:
	var files := _add_card(page, "Обработка файлов")
	file_status = Label.new()
	file_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	files.add_child(file_status)
	var file_buttons := HFlowContainer.new()
	file_buttons.add_theme_constant_override("h_separation", 8)
	file_buttons.add_theme_constant_override("v_separation", 8)
	files.add_child(file_buttons)
	var prepare_files := Button.new()
	prepare_files.name = "SettingsFileSetupToggle"
	prepare_files.text = "Установка модуля разбора файлов ▾"
	prepare_files.visible = _desktop_features()
	prepare_files.disabled = OS.get_name() != "Windows"
	if prepare_files.disabled:
		prepare_files.tooltip_text = "Установщик модуля разбора файлов доступен в Windows."
	prepare_files.pressed.connect(func(): _show_setup_node("FileSetup"))
	file_buttons.add_child(prepare_files)
	_add_inline_setup(files, prepare_files, "FileSetup", "SettingsFileSetupInline")
	var clear_files := Button.new()
	file_cache_button = clear_files
	clear_files.name = "SettingsFileCacheClear"
	clear_files.text = "Очистить кэш"
	clear_files.disabled = not _file_cache_supported() or _file_cache_inflight
	if clear_files.disabled:
		clear_files.tooltip_text = "Кэш расширенного разбора файлов не используется в этой сборке Linux."
	clear_files.pressed.connect(func():
		if _file_cache_supported() and not _file_cache_inflight:
			_confirm_action("Очистить кэш разбора файлов?", "Будут удалены временные результаты разбора. Исходные файлы и база знаний останутся.", _clear_file_cache, Callable(), "Очистить кэш")
	)
	var maintenance := _add_card(page, "Обслуживание файлов")
	var maintenance_row := HBoxContainer.new()
	maintenance_row.name = "SettingsFileMaintenanceRow"
	maintenance_row.add_theme_constant_override("separation", 8)
	var maintenance_title := maintenance.get_child(0) as Label
	# Move the real card heading into the same row as its action.
	maintenance.add_child(maintenance_row)
	maintenance_title.reparent(maintenance_row, false)
	maintenance_row.add_child(clear_files)
	maintenance_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	file_cache_result = Label.new()
	file_cache_result.name = "SettingsFileCacheResult"
	file_cache_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	file_cache_result.text = "Очистка временных результатов…" if _file_cache_inflight else ""
	maintenance.add_child(file_cache_result)
	var refresh_files := Button.new()
	refresh_files.text = "Проверить состояние"
	refresh_files.pressed.connect(_refresh_file_status)
	file_buttons.add_child(refresh_files)
	var verify_file := Button.new()
	verify_file.name = "SettingsLocalFileCheck"
	verify_file.text = "Проверить начало файла…"
	var diagnostics := _fold_section(page, "Диагностика файла", "", "SettingsFileDiagnosticsToggle")
	diagnostics.add_child(verify_file)
	var result_label := Label.new()
	result_label.name = "SettingsLocalFileCheckResult"
	result_label.text = "Проверка читает только начало выбранного файла. Ничего не импортируется и не отправляется."
	result_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	diagnostics.add_child(result_label)
	var verify_picker := FileDialog.new()
	verify_picker.name = "SettingsLocalFilePicker"
	verify_picker.title = "Выбрать файл для локальной проверки"
	verify_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	verify_picker.access = FileDialog.ACCESS_FILESYSTEM
	verify_picker.use_native_dialog = true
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
	project_select.set_meta(&"settings_search_caption", "Доверенная папка проекта")
	project_select.item_selected.connect(func(_index): _refresh_index_status())
	project_status = Label.new()
	project_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	projects.add_child(project_status)
	var project_buttons := HFlowContainer.new()
	project_buttons.visible = _desktop_features()
	project_buttons.add_theme_constant_override("h_separation", 8)
	project_buttons.add_theme_constant_override("v_separation", 8)
	projects.add_child(project_buttons)
	var add_project := Button.new()
	_project_add = add_project
	add_project.text = "Добавить папку"
	add_project.pressed.connect(func():
		if not _project_busy: project_picker.popup_centered_ratio(0.72))
	project_buttons.add_child(add_project)
	var reindex := Button.new()
	reindex.text = "Обновить индекс"
	_project_reindex = reindex
	reindex.disabled = true
	reindex.pressed.connect(_index_selected_project)
	project_buttons.add_child(reindex)
	var remove_project := Button.new()
	remove_project.text = "Убрать доступ"
	_project_remove = remove_project
	remove_project.disabled = true
	remove_project.pressed.connect(func():
		var root := _selected_project()
		if not root.is_empty(): _confirm_action("Убрать доступ к папке?", "Исходники и индекс не удаляются. Папка перестанет быть доверенной: " + root, _remove_selected_project.bind(root))
	)
	project_buttons.add_child(remove_project)
	_project_clear = Button.new()
	_project_clear.text = "Очистить индекс"
	_project_clear.disabled = true
	_project_clear.pressed.connect(func():
		var root := _selected_project()
		if not root.is_empty(): _confirm_action("Очистить индекс?", "Только индекс выбранной папки, без удаления исходников.", _clear_project_index.bind(root))
	)
	project_buttons.add_child(_project_clear)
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
	var card := _fold_section(page, "Пределы обработки файлов", "Размеры документов и архивов, чтение PDF и распознавание текста.", "SettingsFileLimitsToggle")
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
	var render_mpx := _owner_number_row(card, "Изображение для OCR, мегапикселей", float(limits.get("ocr_max_render_pixels", 8000000)) / 1000000.0, 0.000001, 0.000001)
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
			"vision_timeout_seconds": "Windows: анализ изображений: ожидание, секунд (0 — без таймаута)",
			"ollama_health_timeout_ms": "Windows: дополнительная Ollama: проверка доступности, мс (0 — без таймаута)",
			"voice_health_timeout_ms": "Голос Windows: проверка доступности, мс (0 — без таймаута)",
			"client_health_timeout_seconds": "Обработка файлов Windows: ожидание статуса, секунд (0 — без таймаута)",
			"client_tree_timeout_seconds": "Обработка файлов Windows: ожидание дерева, секунд (0 — без таймаута)",
			"client_cache_timeout_seconds": "Обработка файлов Windows: ожидание кеша, секунд (0 — без таймаута)",
			"ocr_max_render_scale_percent": "Windows PDF OCR: масштаб рендера, % (0 — предел только по пикселям)",
			"stt_timeout_seconds": "Windows: распознавание речи: ожидание, секунд (0 — без таймаута)",
			"video_timeout_seconds": "Windows видео: ожидание ffmpeg, секунд (0 — без таймаута)",
			"video_max_frames": "Windows видео: извлекаемых кадров",
			"video_frame_interval_seconds": "Windows видео: интервал кадров, секунд",
			"video_frame_max_width": "Windows видео: ширина кадра, пикселей",
			"vision_image_max_width": "Windows: анализ изображений: размер изображения, пикселей",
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
			state.text = "Модуль обработки файлов не подключён."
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
		_confirm_action("Вернуть безопасные значения?", "Текущие значения будут заменены стандартными. Данные не очищаются этой кнопкой.", func():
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
	var autonomy_card := _add_card(page, "Автоматическое развитие", "Проверки, остановка и откат обязательны.")
	var autonomy := _autonomy_settings()
	var settings := autonomy.get_settings() if autonomy != null else {}
	var master := CheckButton.new()
	master.text = "Разрешить автоматическое развитие"
	master.button_pressed = bool(settings.get("master_enabled", false))
	master.disabled = autonomy == null
	master.toggled.connect(func(v): if autonomy != null: autonomy.set_master_enabled(v))
	autonomy_card.add_child(master)
	var learning := CheckButton.new()
	learning.text = "Пополнять базу проверенными знаниями"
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
	hot.text = "Применять только проверенные улучшения"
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

	improvement_status = Label.new()
	improvement_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	autonomy_card.add_child(improvement_status)
	var auto_run := Button.new()
	auto_run.name = "SettingsAutonomyRunNow"
	_auto_improvement_button = auto_run
	var auto_row: Container = VBoxContainer.new() if _is_mobile_layout() else HBoxContainer.new()
	auto_row.name = "SettingsAutomaticImprovementRow"
	auto_row.add_theme_constant_override("separation", 8)
	autonomy_card.add_child(auto_row)
	if _is_mobile_layout():
		auto_run.text = "Запустить автоматическую проверку"
		auto_run.custom_minimum_size.y = 44
	else:
		SelfImprovementOverlay.style_player_control(auto_run, preload("res://assets/ui/trenvoq_kit/icon_mutation_play.svg"), "", "Запустить автоматическую проверку")
	auto_run.set_meta(&"settings_search_caption", "Запустить автоматическую проверку")
	auto_run.pressed.connect(_run_automatic_improvement)
	auto_row.add_child(auto_run)
	_auto_improvement_status = Label.new()
	_auto_improvement_status.name = "SettingsAutomaticImprovementStatus"
	_auto_improvement_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_auto_improvement_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_auto_improvement_status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_auto_improvement_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	auto_row.add_child(_auto_improvement_status)

	var status_card := _add_card(page, "Ручное улучшение")
	_improvement_fold = Button.new()
	_improvement_fold.name = "SettingsManualImprovementToggle"
	_improvement_fold.text = "Задать цель"
	_improvement_fold.toggle_mode = true
	_improvement_fold.toggled.connect(func(expanded): _set_improvement_fold(expanded))
	status_card.add_child(_improvement_fold)
	_improvement_host = VBoxContainer.new()
	_improvement_host.name = "SettingsManualImprovementDetails"
	_improvement_host.visible = false
	_improvement_host.set_meta(&"settings_search_fold_toggle", _improvement_fold)
	status_card.add_child(_improvement_host)

func _build_tools_page(page: VBoxContainer) -> void:
	var knowledge := _add_card(page, "База знаний")
	var knowledge_button := Button.new()
	knowledge_button.name = "SettingsOpenKnowledge"
	knowledge_button.text = "Открыть базу знаний"
	knowledge_button.pressed.connect(func(): _open_surface("KnowledgeBase", "show_knowledge_base"))
	knowledge.add_child(knowledge_button)

	if _desktop_features():
		var computer := _add_card(page, "Компьютерный режим", "Отдельное явное разрешение на экран, мышь и клавиатуру. Без включения доступа действия запрещены.")
		var computer_button := Button.new()
		computer_button.name = "SettingsOpenComputer"
		computer_button.text = "Настроить компьютерный режим"
		computer_button.disabled = OS.get_name() != "Windows" and not bool(ProjectSettings.get_setting("aurorafox/testing/desktop_preview", false))
		if computer_button.disabled:
			computer_button.tooltip_text = "Управление компьютером пока доступно только в Windows."
		computer_button.pressed.connect(func(): _open_surface("ComputerOverlay", "show_computer_panel"))
		computer.add_child(computer_button)

		var api := _add_card(page, "API и интеграции", "Локальные ключи и разрешения приложений.")
		var api_button := Button.new()
		api_button.name = "SettingsOpenApi"
		api_button.text = "Открыть API и интеграции"
		api_button.pressed.connect(func(): _open_surface("ApiSettings", "show_api_settings"))
		api.add_child(api_button)
		_add_optional_ollama_card(page)
	else:
		var mobile_note := _add_card(page, "Мобильная версия", "На Android доступны не все настольные инструменты.")
		var note := Label.new()
		note.text = "«Работа» и локальный API доступны в настольной версии. Управление компьютером пока поддерживается в Windows."
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.add_theme_color_override("font_color", MUTED)
		mobile_note.add_child(note)

func _add_optional_ollama_card(page: VBoxContainer) -> void:
	var main := get_parent()
	var ai := main.get("ai") as AIClient if main != null else null
	var card := _add_card(page, "Помощник Ollama", "Команда /ollama передаёт только текущий вопрос, без истории и вложений.")
	if ai == null:
		var unavailable := Label.new()
		unavailable.text = "Помощник не подключён."
		card.add_child(unavailable)
		return
	var current_model := Label.new()
	current_model.text = "Модель: %s\nАдрес: %s" % [ai.compatibility_model, ai.compatibility_url]
	current_model.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card.add_child(current_model)
	var switch := CheckButton.new()
	switch.name = "SettingsOptionalOllama"
	switch.text = "Использовать Ollama для отдельных запросов"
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
	state.text = "Отдельные запросы выключены в режиме малой памяти. Проверка ничего не скачивает." if light else "Подключение ещё не проверено."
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
		current_model.text = "Модель: %s\nАдрес: %s" % [ai.compatibility_model, ai.compatibility_url]
		state.text = _optional_ollama_status_text(result, ai.compatibility_model)
	)

static func _optional_ollama_status_text(result: Dictionary, model_name: String) -> String:
	if str(result.get("error", "")) == "optional_ollama_configuration_changed":
		return "Параметры Ollama изменились во время проверки. Проверьте снова."
	if bool(result.get("ok", false)):
		return "Модель %s найдена. Ответ ещё не проверялся." % model_name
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
	state.text = "Пределы принадлежат владельцу. CAPTCHA, обязательный вход и чужие ограничения доступа не обходятся."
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
		_confirm_action("Вернуть безопасные значения?", "Текущие значения будут заменены стандартными. Данные не очищаются этой кнопкой.", func():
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
	)
	actions.add_child(reset)

func _owner_number_row(parent: VBoxContainer, label_text: String, value: float, minimum: float, step: float) -> SpinBox:
	var row: Container = HBoxContainer.new()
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
	field.custom_minimum_size.x = 112
	field.min_value = minimum
	field.max_value = 4096.0
	field.allow_greater = true
	# Keep exact integer values in the field; only the arrows use the
	# coarse step. A step of 1000 with a minimum of 1 rounded 160000 to 160001.
	field.step = 1.0 if is_equal_approx(step, roundf(step)) and is_equal_approx(minimum, roundf(minimum)) else step
	field.custom_arrow_step = step
	field.value = value
	field.get_line_edit().add_theme_font_size_override("font_size", 13)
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
	if manual_component and updater.has_method("supports_component_auto_updates"):
		manual_component = not bool(updater.call("supports_component_auto_updates"))
	var update_settings: Dictionary = {}
	if updater != null and updater.has_method("get_settings"):
		var raw = updater.call("get_settings")
		if raw is Dictionary:
			update_settings = raw
	var card := _add_card(page, "Обновления", "Текущая версия: " + str(ProjectSettings.get_setting("application/config/version", "0.0.0")))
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
	update_interval = _owner_number_row(card, "Интервал проверки, минут", float(update_settings.get("check_interval_minutes", 60)), 1, 1)
	update_interval.max_value = 10080
	update_interval.allow_greater = false
	update_interval.editable = updater != null
	update_interval.value_changed.connect(func(v):
		if updater != null and updater.has_method("set_check_interval_minutes"): updater.call("set_check_interval_minutes", int(v))
	)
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
		install_hint.text = "TRENVOQ AI проверяет новые версии автоматически. Скачивание и установка начнутся после нажатия кнопки обновления." if manual_component else "При включённой автоустановке TRENVOQ AI скачает подписанное обновление и перезапустится, когда не занят и нет черновика. Значок также позволяет запустить установку вручную."
		install_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		card.add_child(install_hint)
	update_status = Label.new()
	update_status.text = "Стабильный канал • не проверено" if updater != null else "Модуль обновлений не подключён"
	update_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	update_status.add_theme_color_override("font_color", MUTED)
	card.add_child(update_status)
	var update_button := Button.new()
	update_button.name = "SettingsCheckUpdate"
	_update_check_button = update_button
	update_button.text = "Проверить обновления сейчас"
	update_button.disabled = updater == null
	update_button.pressed.connect(_check_updates)
	card.add_child(update_button)

func _sync_update_switches(value: Dictionary) -> void:
	if is_instance_valid(update_interval):
		update_interval.set_value_no_signal(float(value.get("check_interval_minutes", 60)))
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
			update_status.text = "Стабильный канал • не проверено"
			update_status.add_theme_color_override("font_color", MUTED)
	_last_update_settings_warning = warning

func _set_update_option(method_name: String, value: bool) -> void:
	var updater := _update_manager()
	if updater != null and updater.has_method(method_name):
		updater.call(method_name, value)

# These rows display human units only; the engine callbacks retain the
# original normalized values, ranges and precise steps.
func _voice_slider_display(value: float, multiplier: bool) -> String:
	if multiplier:
		return "×" + ("%.2f" % value).replace(".", ",")
	var percent := ("%.1f" % (value * 100.0)).trim_suffix(".0")
	return percent.replace(".", ",") + " %"

func _voice_slider_track(fill: Color) -> StyleBoxFlat:
	var track := StyleBoxFlat.new()
	track.bg_color = fill
	track.set_corner_radius_all(3)
	track.content_margin_top = 3
	track.content_margin_bottom = 3
	track.content_margin_left = 0
	track.content_margin_right = 0
	return track

func _voice_slider_handle(fill: Color, outline: Color) -> Texture2D:
	# A small native UI glyph in the existing violet palette.
	var image := Image.new()
	image.load_svg_from_string('<svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 18 18"><circle cx="9" cy="9" r="7" fill="#%s" stroke="#%s" stroke-width="2"/></svg>' % [fill.to_html(false), outline.to_html(false)])
	return ImageTexture.create_from_image(image)

func _slider_row(label_text: String, initial: float, minimum: float, maximum: float, step: float, changed: Callable, disabled := false) -> VBoxContainer:
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 4)
	var multiplier := label_text == "Скорость речи"
	var hint := "Громкость относительно максимальной (0–100 %)."
	if multiplier:
		hint = "×1,00 — обычная скорость речи. Меньше — медленнее, больше — быстрее."
	elif label_text == "Механический оттенок":
		hint = "Интенсивность механического оттенка голоса (0–10 %)."
	if disabled:
		hint += " Настройка недоступна на этой платформе."
	var top := HBoxContainer.new()
	root.add_child(top)
	var label := Label.new()
	label.text = label_text
	label.set_meta(&"settings_search_caption", label_text)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(label)
	var value_label := Label.new()
	value_label.text = _voice_slider_display(initial, multiplier)
	value_label.tooltip_text = hint
	value_label.mouse_filter = Control.MOUSE_FILTER_PASS
	value_label.custom_minimum_size.x = 72
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_color_override("font_color", MUTED if disabled else WHITE)
	top.add_child(value_label)
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.step = step
	slider.value = initial
	slider.editable = not disabled
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size.y = 24
	slider.tooltip_text = hint
	slider.add_theme_stylebox_override("slider", _voice_slider_track(Color("#2a2037")))
	slider.add_theme_stylebox_override("grabber_area", _voice_slider_track(Color("#604d74") if disabled else Color("#8961b4")))
	slider.add_theme_stylebox_override("grabber_area_highlight", _voice_slider_track(Color("#604d74") if disabled else ACCENT))
	slider.add_theme_icon_override("grabber", _voice_slider_handle(ACCENT, Color("#6a479b")))
	slider.add_theme_icon_override("grabber_highlight", _voice_slider_handle(Color("#d8c6ff"), WHITE))
	slider.add_theme_icon_override("grabber_disabled", _voice_slider_handle(Color("#695a7c"), Color("#43374f")))
	slider.value_changed.connect(changed)
	slider.value_changed.connect(func(v): value_label.text = _voice_slider_display(v, multiplier))
	root.add_child(slider)
	return root

func _show_setup_node(name: String) -> void:
	var main := get_parent()
	if main == null or OS.get_name() != "Windows":
		return
	var node := main.get_node_or_null(name)
	if node == null:
		return
	if _toggle_inline_module(name):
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
	if not _is_mobile_layout() and node.has_method("mount_settings_page") and _mount_inline_surface(node):
		return
	node.call(method_name)
	var child = node.get("popup")
	if child is Window and child.visible:
		_return_from_surface(child)

# Help uses the already-mounted, full-size Settings window rather than a
# separate AcceptDialog. A direct menu entry returns to the application;
# an entry while Settings is open returns to the previous settings group.
func show_help_page(key: String) -> void:
	if get_parent().has_method("_cancel_chat_edit"):
		get_parent().call("_cancel_chat_edit")
	if _is_mobile_layout() or key not in ["shortcuts", "about"]:
		return
	var return_to_app := not popup.visible or _help_return_to_app
	if not popup.visible:
		# Read-only Help must not probe the Core, refresh projects or change
		# the user's current settings group just to display keyboard shortcuts.
		if not get_window().gui_embed_subwindows:
			return
		_fit_popup()
		popup.show()
		popup.grab_focus()
	_cancel_inline_confirmation()
	_cancel_improvement_removal()
	_close_inline_surface()
	var host := VBoxContainer.new()
	host.name = "SettingsInlineSurface"
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_settings_content.get_parent().add_child(host)
	var scroll := ScrollContainer.new()
	scroll.name = "ShortcutHelpScroll" if key == "shortcuts" else "AboutHelpScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var bar := scroll.get_v_scroll_bar()
	bar.add_theme_stylebox_override("scroll", _scroll_style(Color("#1a112b"), 2))
	bar.add_theme_stylebox_override("grabber", _scroll_style(Color("#734ba1"), 4))
	bar.add_theme_stylebox_override("grabber_highlight", _scroll_style(Color("#a471d9"), 4))
	bar.add_theme_stylebox_override("grabber_pressed", _scroll_style(Color("#c28bfa"), 4))
	host.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	var title := "Сочетания клавиш" if key == "shortcuts" else "О программе"
	var card := _add_card(box, title)
	var body := Label.new()
	body.name = "ShortcutHelpText" if key == "shortcuts" else "AboutHelpText"
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_font_override("font", _settings_readable_notes)
	body.add_theme_font_size_override("font_size", 16)
	body.add_theme_color_override("font_color", WHITE)
	body.add_theme_constant_override("line_spacing", 8)
	if key == "shortcuts":
		body.text = "\n".join(PackedStringArray([
			"Ctrl+N  Новый чат",
			"Enter  Отправить • Shift+Enter  Новая строка",
			"Ctrl+Z / Ctrl+Y  Отменить / повторить",
			"Ctrl+X / C / V / A  Вырезать / скопировать / вставить / выделить всё",
			"Ctrl+,  Настройки • Ctrl+Shift+S  Боковая панель",
			"Ctrl+Shift+= / Ctrl+- / Ctrl+0  Масштаб",
			"F11  Полноэкранный режим • Ctrl+/  Эта справка",
		]))
	else:
		body.text = "%s\nВерсия %s" % [Brand.DISPLAY_NAME, ProjectSettings.get_setting("application/config/version", "")]
	card.add_child(body)
	_inline_surface_host = host
	_help_return_to_app = return_to_app
	_settings_content.hide()
	var back := popup.find_child("SettingsDoneButton", true, false) as Button
	if back != null:
		_set_settings_action_label(back, "← Вернуться в приложение" if return_to_app else "← Назад к настройкам")
		back.grab_focus()

# Preserve the existing settings location and header. The surface owns its
# controls, consent and asynchronous operations; Settings owns navigation.
func _mount_inline_surface(node: Node) -> bool:
	if not popup.visible or not is_instance_valid(_settings_content):
		return false
	_cancel_inline_confirmation()
	_close_inline_surface()
	var host := VBoxContainer.new()
	host.name = "SettingsInlineSurface"
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_settings_content.get_parent().add_child(host)
	if not bool(node.call("mount_settings_page", host, popup, _confirm_action)):
		host.queue_free()
		return false
	if node.name == &"ComputerOverlay":
		_compact_controls(host)
	_inline_surface_host = host
	_inline_surface_node = node
	_settings_content.hide()
	var back := popup.find_child("SettingsDoneButton", true, false) as Button
	if back != null:
		_set_settings_action_label(back, "← Назад к настройкам")
		back.grab_focus()
	return true

func _close_inline_surface() -> void:
	if not is_instance_valid(_inline_surface_host):
		return
	var host := _inline_surface_host
	var node := _inline_surface_node
	_inline_surface_host = null
	_inline_surface_node = null
	_help_return_to_app = false
	if is_instance_valid(node) and node.has_method("unmount_settings_page"):
		node.call("unmount_settings_page")
	host.hide()
	host.get_parent().remove_child(host)
	host.queue_free()
	_settings_content.show()
	var back := popup.find_child("SettingsDoneButton", true, false) as Button
	if back != null:
		_set_settings_action_label(back, "Готово" if _is_mobile_layout() else "← Вернуться в приложение")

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
		voice_status.text = "Голосовой модуль: %s" % ("подключён, звук не проверен" if ready else "не подключён")
		voice_status.add_theme_color_override("font_color", GREEN if ready else MUTED)
	await _sync_core_status()

func _sync_core_status() -> void:
	if core_status == null or core_request_status == null:
		return
	var main := get_parent()
	var ai = main.get("ai") if main != null else null
	if not ai is AIClient:
		core_status.text = "Локальный ИИ: клиент не подключён."
		core_status.add_theme_color_override("font_color", WARNING)
		core_request_status.text = "Последний запрос ядра: нет данных."
		core_request_status.add_theme_color_override("font_color", MUTED)
		return
	# Both sources are synchronous inventory/metadata reads, not inference.
	# Keep health and last completion as separate facts.
	var available: bool = ai.is_available()
	var info: Dictionary = ai.runtime_info()
	var readiness := _core_readiness_label(available, info)
	core_status.text = readiness[0]
	core_status.add_theme_color_override("font_color", readiness[1])
	var request_state := _core_request_label(available, info)
	core_request_status.text = request_state[0]
	core_request_status.add_theme_color_override("font_color", request_state[1])

static func _core_readiness_label(available: bool, _info: Dictionary) -> Array:
	if not available:
		return ["Локальный ИИ: модель или движок недоступны.", WARNING]
	return ["Локальный ИИ: модель и движок найдены. Ответ сейчас не проверялся.", MUTED]

static func _core_request_label(available: bool, info: Dictionary) -> Array:
	# A previous model path or transient health error is not proof of a
	# completed request. Unknown legacy metadata fails neutral, never green.
	if not info.has("last_local_request_sequence") or not info.has("last_local_request_outcome"):
		return ["Последний запрос ядра: результат неизвестен.", MUTED]
	if int(info.get("last_local_request_sequence", 0)) <= 0:
		return ["Запрос к локальному ядру в этом сеансе ещё не выполнялся.", MUTED]
	match str(info.get("last_local_request_outcome", "")):
		"answered":
			return ["Последний завершённый запрос ядра: получен непустой ответ.", GREEN if available else MUTED]
		"failed":
			return ["Последний запрос ядра завершился ошибкой.", WARNING]
		"empty_response":
			return ["Последний завершённый запрос ядра: ответ без текста.", WARNING]
	return ["Последний запрос ядра: результат неизвестен.", MUTED]

func _refresh_file_status() -> void:
	await _refresh_file_status_impl()
	if is_instance_valid(general_file_status) and is_instance_valid(file_status):
		general_file_status.text = file_status.text

func _refresh_file_status_impl() -> void:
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
		file_status.text = "Компоненты обработки найдены. Контрольный документ ещё не проверен."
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
		file_status.text = "Служба обработки запущена; контрольный документ не проверен • изображения — %s • речь — %s" % [
			"подключено" if result.get("vision_online", false) else "не подключено",
			"подключено" if result.get("voice_online", false) else "не подключено"
		]

func _file_cache_supported() -> bool:
	return OS.get_name() in ["Windows", "Android"]

func _file_cache_result_text(result: Dictionary) -> String:
	if not result.get("ok") is bool:
		return "Не удалось очистить кэш. Результат не подтверждён."
	if result.get("busy") is bool and result.get("busy") == true:
		return "Дождитесь завершения обработки файлов."
	var value = result.get("removed")
	var count_valid: bool = (value is int or value is float) and is_finite(float(value)) and float(value) >= 0.0 and float(value) <= 2147483647.0 and float(value) == floor(float(value))
	if result.get("ok") == true:
		if count_valid: return "Кэш очищен. Удалено: %d." % int(value)
		if not _desktop_features(): return "Кэш файлов очищен."
		return "Результат очистки не подтверждён."
	if count_valid and int(value) > 0:
		return "Кэш очищен не полностью. Удалено: %d. Повторите очистку." % int(value)
	return "Не удалось очистить кэш. Повторите позже."

func _clear_file_cache() -> void:
	if not _file_cache_supported() or _file_cache_inflight:
		return
	var main := get_parent()
	if main == null:
		return
	var manager = main.get("attachments")
	if manager is AttachmentManager:
		_file_cache_inflight = true
		if is_instance_valid(file_cache_button): file_cache_button.disabled = true
		if is_instance_valid(file_cache_result): file_cache_result.text = "Очистка временных результатов…"
		var result: Dictionary = await manager.clear_file_cache()
		_file_cache_inflight = false
		if is_instance_valid(file_cache_button): file_cache_button.disabled = not _file_cache_supported()
		if is_instance_valid(file_cache_result): file_cache_result.text = _file_cache_result_text(result)

func _project_bridge() -> ProjectIndexToolBridge:
	var main := get_parent()
	if main == null:
		return null
	return main.get_node_or_null("ProjectIndexTools") as ProjectIndexToolBridge

func _refresh_project_list() -> void:
	if _project_busy:
		_sync_project_buttons()
		return
	if project_select == null:
		return
	var previous := _selected_project()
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
		if str(root) == previous: project_select.select(project_select.item_count - 1)
	if roots.is_empty():
		project_select.add_item("Нет доверенных папок")
		project_select.set_item_disabled(0, true)
		if project_status != null:
			project_status.text = "Выбери локальную папку проекта для индексирования." if OS.get_name() == "Windows" else ("Можно добавить папку в локальный список доверенных." if _desktop_features() else "Управление доверенными папками доступно в настольном клиенте.")
	else:
		_refresh_index_status()
	_sync_project_buttons()

func _selected_project() -> String:
	if project_select == null or project_select.item_count == 0:
		return ""
	if project_select.selected < 0: return ""
	var value = project_select.get_item_metadata(project_select.selected)
	return str(value) if value != null else ""

func _on_project_selected(path: String) -> void:
	if _project_busy: return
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
	_sync_project_buttons()
	project_status.text = "Папка добавлена. Для чтения содержимого нажмите «Обновить индекс»." if OS.get_name() == "Windows" else "Папка добавлена. Индексирование в этой сборке недоступно."

func _project_index_supported() -> bool:
	return OS.get_name() == "Windows"

func _valid_project_count(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= 0 and float(value) <= 9007199254740991.0 and floor(float(value)) == float(value)

func _index_selected_project() -> void:
	if _project_busy or not _project_index_supported():
		return
	var root := _selected_project()
	var bridge := _project_bridge()
	if root.is_empty() or bridge == null:
		if project_status != null:
			project_status.text = "Сначала выбери папку проекта."
		return
	_project_busy = true
	_sync_project_buttons()
	_project_epoch += 1
	var epoch := _project_epoch
	project_status.text = "Индексирую изменившиеся файлы…"
	var result: Dictionary = await bridge.index.index_project(root, 30000, false)
	_project_busy = false
	_sync_project_buttons()
	if epoch != _project_epoch or root != _selected_project():
		_refresh_index_status()
		return
	if result.get("ok") is bool and result.get("ok") == true and result.get("partial") is bool:
		var files: Variant = result.get("total_files")
		if not _valid_project_count(files):
			project_status.text = "Не удалось подтвердить результат индексации."
		elif result.get("partial") == true:
			project_status.text = "Индекс обновлён частично: %d файлов. Не все файлы обработаны." % int(files)
		else:
			project_status.text = "Индекс готов: %d файлов." % int(files)
	else:
		project_status.text = "Не удалось подтвердить результат индексации."

func _sync_project_buttons() -> void:
	var has_root := not _selected_project().is_empty()
	if is_instance_valid(project_select): project_select.disabled = _project_busy
	if is_instance_valid(_project_add): _project_add.disabled = _project_busy
	if is_instance_valid(_project_reindex): _project_reindex.disabled = _project_busy or not has_root or not _project_index_supported()
	if is_instance_valid(_project_remove): _project_remove.disabled = _project_busy or not has_root
	if is_instance_valid(_project_clear): _project_clear.disabled = _project_busy or not has_root or not _project_index_supported()

func _refresh_index_status() -> void:
	if _project_busy:
		_sync_project_buttons()
		return
	_project_epoch += 1
	var epoch := _project_epoch
	_sync_project_buttons()
	if project_status == null: return
	var root := _selected_project()
	var bridge := _project_bridge()
	if root.is_empty() or bridge == null: return
	if not _project_index_supported():
		project_status.text = "Выбрано: %s • индексирование доступно в Windows." % root
		return
	project_status.text = "Проверяю индекс: " + root
	var result: Dictionary = await bridge.index.status(root)
	if epoch != _project_epoch or root != _selected_project(): return
	if result.get("ok") is bool and result.get("ok") == true and _valid_project_count(result.get("files")):
		project_status.text = "Индекс: %d файлов" % int(result.get("files"))
	else:
		project_status.text = "Не удалось получить состояние индекса."

func _remove_selected_project(root: String) -> void:
	var bridge := _project_bridge()
	if _project_busy or root.is_empty() or bridge == null or root != _selected_project(): return
	if not bridge.access.remove_root(root):
		project_status.text = "Не удалось сохранить отмену доступа. Ничего не изменилось."
		return
	_refresh_project_list()
	project_status.text = "Доступ убран и сохранён. Исходники не удалены."

func _clear_project_index(root: String) -> void:
	var bridge := _project_bridge()
	if _project_busy or not _project_index_supported() or root.is_empty() or bridge == null or root != _selected_project(): return
	_project_busy = true
	_sync_project_buttons()
	project_status.text = "Очищаю индекс… Источники не удаляются."
	_project_epoch += 1
	var epoch := _project_epoch
	var result: Dictionary = await bridge.index.clear(root)
	_project_busy = false
	_sync_project_buttons()
	if epoch != _project_epoch or root != _selected_project():
		_refresh_index_status()
		return
	project_status.text = "Индекс очищен. Исходники не удалены." if result.get("ok") is bool and result.get("ok") == true else "Результат очистки не подтверждён. Исходники не удаляются."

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
		improvement_status.text = "Состояние улучшений недоступно."
		_sync_automatic_check_status()
		return
	# Count the in-memory manifest directly; no copies, sort or runtime probes
	# during the visible Settings refresh.
	var total := manager.entries.size()
	var active := 0
	for id in manager.entries:
		if manager.active_instances.has(id):
			active += 1
	var mode := "Автономность: проверяется"
	if autonomy != null:
		var state := autonomy.status()
		mode = "Автономность включена" if bool(state.get("master_enabled", false)) else "Автономность выключена"
	improvement_status.text = mode + " • " + ("Нет установленных улучшений" if total == 0 else "Установленные улучшения: %d активно из %d" % [active, total])
	_sync_automatic_check_status()
	improvement_status.tooltip_text = "Изолированная проверка кандидатов доступна в Windows." if OS.get_name() != "Windows" else "Изменения ядра проходят изолированную проверку."

func _improvement_surface() -> SelfImprovementOverlay:
	var main := get_parent()
	return main.get_node_or_null("SelfImprovementCenter") as SelfImprovementOverlay if main != null else null

func _cancel_improvement_removal() -> bool:
	var center := _improvement_surface()
	return center != null and center.cancel_extension_removal()

func show_mutations() -> void:
	show_settings("autonomy")
	_open_self_improvement()

func _open_self_improvement() -> void:
	if not is_instance_valid(_improvement_fold): return
	# A standalone visit may have reparented the live content while the
	# disclosure retained its pressed state. Re-open must mount it again.
	if _improvement_fold.button_pressed:
		_set_improvement_fold(true)
	else:
		_improvement_fold.button_pressed = true

func _set_improvement_fold(expanded: bool) -> void:
	if not is_instance_valid(_improvement_host): return
	if not expanded: _cancel_improvement_removal()
	_improvement_host.visible = expanded
	_improvement_fold.text = "Скрыть ручное улучшение" if expanded else "Задать цель"
	if expanded:
		var center := _improvement_surface()
		if center != null:
			center.show_inline(_improvement_host)
			if not _is_mobile_layout(): _compact_controls(_improvement_host)

func _sync_automatic_check_status() -> void:
	if not is_instance_valid(_auto_improvement_status) or not is_instance_valid(_auto_improvement_button): return
	var center := _improvement_surface()
	var caption := center.automatic_check_text() if center != null else "Модуль развития пока недоступен."
	if _auto_improvement_status.text != caption:
		_auto_improvement_status.text = caption
	_auto_improvement_button.disabled = center == null or center.automatic_check_busy()

func _run_automatic_improvement() -> void:
	var center := _improvement_surface()
	if center == null:
		_auto_improvement_status.text = "Модуль развития пока недоступен."
		return
	await center.run_automatic_now(_auto_improvement_status)
	_sync_automatic_check_status()

func _process(delta: float) -> void:
	if not is_instance_valid(popup) or not popup.visible: return
	_update_button_poll += delta
	if _update_button_poll >= 0.2:
		_update_button_poll = 0.0
		_sync_update_check_button()
		if is_instance_valid(improvement_status) and improvement_status.is_visible_in_tree():
			_sync_improvement_status()

func _update_backend_busy(updater: Node) -> bool:
	return updater != null and (bool(updater.get("checking")) or bool(updater.get("downloading")) or (updater.has_method("is_sidebar_update_busy") and bool(updater.call("is_sidebar_update_busy"))))

func _sync_update_check_button(source: Node = null) -> void:
	if not is_instance_valid(_update_check_button): return
	var updater := source if source != null else _update_manager()
	_update_check_button.disabled = updater == null or _manual_update_check_pending or _update_backend_busy(updater)

func _check_updates() -> void:
	await _check_updates_with(_update_manager())

func _check_updates_with(updater: Node) -> void:
	if _manual_update_check_pending: return
	if updater == null or not updater.has_method("check_for_updates"):
		_on_update_error("Модуль обновлений не подключён")
		return
	if _update_backend_busy(updater):
		if update_status != null: update_status.text = "Проверка или загрузка уже выполняется."
		_sync_update_check_button(updater)
		return
	_manual_update_check_pending = true
	_sync_update_check_button(updater)
	if update_status != null:
		update_status.text = "Проверяю подписанное обновление…"
		update_status.add_theme_color_override("font_color", MUTED)
	var result: Dictionary = await updater.call("check_for_updates", true)
	_manual_update_check_pending = false
	_sync_update_check_button(updater)
	if not bool(result.get("ok", false)):
		_on_update_error(str(result.get("error", "Проверка не завершена")))
	elif not bool(result.get("available", false)):
		if str(result.get("reason", "")) == "different_channel":
			update_status.text = "В выбранном канале обновлений нет."
		else:
			_on_no_update(str(ProjectSettings.get_setting("application/config/version", "")))
	elif not bool(result.get("download_allowed", true)):
		update_status.text = "Новая версия обнаружена, загрузка недоступна."
		update_status.add_theme_color_override("font_color", WARNING)
	else:
		var info = result.get("info", {})
		_on_update_available(info if info is Dictionary else result)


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
	apply.text = "Сохранить пределы ядра"
	apply.pressed.connect(func():
		var err := CoreWaitPolicy.save({"stall_timeout_seconds": stall.value, "total_timeout_seconds": total.value, "response_max_bytes": int(bytes.value * 1048576.0)})
		state.text = "Сохранено. Пределы применяются к новым запросам." if err == OK else "Не удалось сохранить: %s" % error_string(err)
	)
	var actions := HFlowContainer.new()
	actions.name = "SettingsCoreWaitActions"
	actions.add_theme_constant_override("h_separation", 8)
	card.add_child(actions)
	actions.add_child(apply)

	var cancel := Button.new()
	cancel.name = "SettingsCoreRequestCancel"
	cancel.text = "Отменить текущие запросы ядра"
	cancel.pressed.connect(func():
		var main := get_parent()
		var ai = main.get("ai") if main != null else null
		if ai is AIClient:
			ai.core_runtime.desktop_runtime.cancel_active_requests()
			state.text = "Отмена отправлена. Ядро остаётся запущенным."
		else:
			state.text = "Клиент ядра не подключён."
	)
	actions.add_child(cancel)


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

# Display only; preserve the raw integer in the existing editor and receipt.
static func _resource_byte_hint(number: float) -> String:
	if not is_finite(number) or number < 1024.0:
		return ""
	var units := ["КиБ", "МиБ", "ГиБ", "ТиБ", "ПиБ", "ЭиБ"]
	var quantity := number / 1024.0
	var index := 0
	while quantity >= 1024.0 and index < units.size() - 1:
		quantity /= 1024.0
		index += 1
	var formatted := ("%.2f" % quantity).rstrip("0").rstrip(".").replace(".", ",")
	return " (≈ %s %s)" % [formatted, units[index]]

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
	var card := _add_card(page, "Ресурсные пределы", "0 — без ограничения, если разрешено. Большие значения расходуют больше памяти. Уменьшение лимита записей может удалить старые данные.")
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
			var field := _owner_number_row(group_box, str(preload("res://scripts/settings_resource_labels.gd").LABELS[key]), float(values[key]), OwnerResourcePolicy.minimum(str(key)), 1)
			field.name = "SettingsOwnerResource_" + str(key)
			field.set_meta(&"owner_resource_key", key)
			field.tooltip_text = str(preload("res://scripts/settings_resource_labels.gd").LABELS[key])
			field.set_meta(&"settings_search_terms", str(key) + " " + str(OwnerResourcePolicy.LABELS[key]))
			field.set_meta(&"settings_search_caption", str(preload("res://scripts/settings_resource_labels.gd").LABELS[key]))
			field.get_parent().get_child(0).set_meta(&"settings_search_caption", "")
			fields[key] = field
			# Keep the original byte editor exact. The adjacent caption is only
			# a human-readable estimate, never a converted storage value.
			var caption := str(field.get_meta(&"settings_search_caption"))
			if caption.contains("байт"):
				var label := field.get_parent().get_child(0) as Label
				var update_hint := func(number: float) -> void:
					label.text = caption + _resource_byte_hint(number)
				field.value_changed.connect(update_hint)
				update_hint.call(field.value)
	# Retain the exact read receipt and the actual rendered values separately.
	# SpinBox uses doubles, so re-saving all 210 fields can round untouched ints.
	var snapshot := {"exact": values.duplicate(), "display": {}, "pending": false}
	var refresh := func(latest: Dictionary) -> void:
		snapshot.exact = latest.duplicate()
		for key in fields:
			var field: SpinBox = fields[key]
			field.value = float(latest[key])
			snapshot.display[key] = field.value
			var caption := str(field.get_meta(&"settings_search_caption", ""))
			field.tooltip_text = caption if int(latest[key]) < 9007199254740992 else caption + "\nТочное сохранённое значение: " + str(latest[key])
	refresh.call(values)
	var state := Label.new()
	state.name = "SettingsOwnerResourceState"
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(state)
	var apply := Button.new()
	apply.name = "SettingsOwnerResourceApply"
	apply.text = "Сохранить ресурсные пределы"
	apply.pressed.connect(func():
		if snapshot.pending: return
		var selected := {}
		for key in fields:
			var number: float = fields[key].value
			if number == snapshot.display[key]: continue
			if not is_finite(number) or number >= 9007199254740992.0 or number != floor(number):
				state.text = "Это число нельзя точно изменить в текущем поле. Значения не сохранены."
				return
			selected[key] = int(number)
		var previous := OwnerResourcePolicy.limits()
		if selected.is_empty():
			refresh.call(previous)
			state.text = "Нет изменений."
			return
		for key in selected:
			if previous[key] != snapshot.exact[key]:
				refresh.call(previous)
				state.text = "Пределы изменились. Проверьте обновлённые значения и повторите."
				return
		var lowers := false
		for key in selected:
			if selected[key] > 0 and (previous[key] == 0 or selected[key] < previous[key]): lowers = true
		var revision := OwnerResourcePolicy.revision
		var ticket := {"active": true}
		var finish := func() -> void:
			ticket.active = false
			snapshot.pending = false
			apply.disabled = false
		var save_values := func():
			if not ticket.active: return
			finish.call()
			if not popup.visible: return
			# No stale confirmation may apply after another write or input edit.
			var latest := OwnerResourcePolicy.limits()
			if OwnerResourcePolicy.revision != revision or latest != previous:
				refresh.call(latest)
				state.text = "Пределы изменились. Проверьте обновлённые значения и повторите."
				return
			for key in fields:
				var expected: float = float(selected[key]) if selected.has(key) else float(snapshot.display[key])
				if fields[key].value != expected:
					state.text = "Значения изменились. Повторите сохранение."
					return
			var err := OwnerResourcePolicy.save(selected)
			if err != OK:
				state.text = "Не удалось подтвердить сохранение. Проверьте состояние перед повтором."
				return
			var readback := OwnerResourcePolicy.limits()
			var expected_values := previous.duplicate()
			for key in selected: expected_values[key] = selected[key]
			refresh.call(readback)
			state.text = "Сохранено для последующих операций." if readback == expected_values else "Не удалось подтвердить сохранение. Проверьте состояние перед повтором."
		if lowers:
			snapshot.pending = true
			apply.disabled = true
			_confirm_action("Уменьшить пределы?", "Старые записи могут удалиться при следующей операции. Уже удалённое не восстанавливается.", save_values, finish)
		else: save_values.call()
	)
	details.add_child(apply)
	# One save action, directly accessible after expanding the section,
	# rather than below potentially hundreds of resource controls.
	details.move_child(apply, 0)
	details.move_child(state, 1)


# Use the shipped kit instead of downloading or inventing unrelated symbols.
# Keep the original label, explicit permission state, and connected actions.
func _settings_action_icon(button: Button) -> Texture2D:
	var title := button.text.to_lower()
	if title.begins_with("очистить") or title.begins_with("удалить"):
		return preload("res://assets/ui/icon_delete.svg")
	if title.begins_with("отменить") or title.begins_with("убрать доступ"):
		return preload("res://assets/ui/trenvoq_kit/icon_composer_stop.png")
	if title.begins_with("сохранить"):
		return preload("res://assets/ui/trenvoq_kit/menu_checked.svg")
	if title.begins_with("вернуть"):
		return preload("res://assets/ui/trenvoq_kit/icon_reply.svg")
	if title.begins_with("запустить"):
		return preload("res://assets/ui/trenvoq_kit/icon_mutation_play.svg")
	if title.begins_with("проверить") and not title.contains("обновлен"):
		return preload("res://assets/ui/icon_search.svg")
	if title.begins_with("установка") or title.contains("обновлен"):
		return _desktop_nav_icon("updates")
	if title.contains("папку"):
		return preload("res://assets/ui/trenvoq_kit/icon_folder_closed_clean.svg")
	if title.begins_with("добавить"):
		return preload("res://assets/ui/trenvoq_kit/icon_plus.png")
	if title.contains("компьютерный режим"):
		return _desktop_nav_icon("tools")
	if title.contains("базу знаний") or title.contains("индекс"):
		return _desktop_nav_icon("files")
	if title.contains("api"):
		return _desktop_nav_icon("developer")
	return _desktop_nav_icon("general")

var _settings_action_icon_cache: Dictionary = {}

func _settings_action_icon_size(source: Texture2D) -> Texture2D:
	if source == null or source.get_width() >= 24:
		return source
	if _settings_action_icon_cache.has(source):
		return _settings_action_icon_cache[source] as Texture2D
	# Two original compact kit glyphs are 16px. Normalize their display
	# texture only; don't alter the shared SVG resources or other consumers.
	var original := source.get_image()
	if original == null or original.is_empty():
		return source
	var image := original.duplicate() as Image
	var height := maxi(1, roundi(float(image.get_height()) * 24.0 / float(image.get_width())))
	image.resize(24, height, Image.INTERPOLATE_LANCZOS)
	var normalized := ImageTexture.create_from_image(image)
	_settings_action_icon_cache[source] = normalized
	return normalized

# Explicit desktop action map: ordinary labels and navigation remain text.
const PREMIUM_ACTIONS := {
	"Войти": "account_login",
	"Продолжить как гость": "account_guest",
	"Обновить личную память": "knowledge_refresh",
	"Перенести гостевые данные": "account_migrate",
	"Выйти на этом устройстве": "account_logout",
	"Удалить запись личной памяти": "delete",
	"Добавить файлы…": "file_import",
	"Добавить папку…": "folder_add",
	"Сохранить проверенную заметку (.txt)": "note_save",
	"Сохранить только заметку (.txt)": "note_save",
	"Очистить дубликаты": "dedupe",
	"Обновить список": "refresh",
	"Остановить после текущего файла": "stop",
	"Обновить знания": "knowledge_refresh",
	"Удалить источник из базы знаний": "delete",
	"Проверить состояние API": "refresh",
	"Создать ключ": "key_create",
	"Копировать": "copy",
	"Показать": "reveal",
	"Скрыть": "hide",
	"Отозвать": "key_revoke",
	"Подготовить компьютерный режим": "install",
	"Подготовка…": "install",
	"Повторить подготовку": "install",
	"Проверить установку": "check",
	"Проверяем службу…": "check",
	"Подготовить базовый голос": "install",
	"Подготовить модуль": "install",
	"Восстановить": "reset",
	"XTTS-v2 по WAV": "file_import",
	"Проверить синтез": "check",
	"Прослушать фразу": "speaker",
	"Проверить микрофон": "microphone",
	"Завершить проверку": "stop",
	"Проверить обработку": "file_check",
	"Отменить подготовку": "cancel",

	"Обновить состояние ИИ и голоса": "core_health",
	"Проверить обновления сейчас": "refresh",
	"Добавить ярлык": "shortcut",
	"Проверить состояние": "check",
	"Проверить начало файла…": "file_check",
	"Очистить кэш": "clear_cache",
	"Добавить папку": "folder_add",
	"Обновить индекс": "reindex",
	"Убрать доступ": "folder_revoke",
	"Очистить индекс": "delete",
	"Запустить автоматическую проверку": "play",
	"Открыть базу знаний": "knowledge",
	"Настроить компьютерный режим": "computer",
	"Открыть API и интеграции": "api",
	"Проверить локальную модель": "core",
	"Сохранить ресурсные пределы": "save",
	"Сохранить пределы": "save",
	"Сохранить пределы ядра": "save",
	"Вернуть безопасные значения": "reset",
	"Отменить текущие запросы ядра": "stop",
	"← Вернуться в приложение": "back",
	"← Назад к настройкам": "back",
	"← Назад к базе знаний": "back",
	"Установка голосового модуля ▾": "install",
	"Установка модуля разбора файлов ▾": "install",
	"Установка голосового модуля ▴": "install",
	"Установка модуля разбора файлов ▴": "install",
}
func apply_premium_action(button: Button, caption: String) -> void:
	if _is_mobile_layout() or not PREMIUM_ACTIONS.has(caption):
		return
	if button.has_meta(&"settings_action_label"):
		_set_settings_action_label(button, caption)
		return
	button.text = caption
	_style_compact_action(button)

func _set_settings_action_label(button: Button, caption: String) -> void:
	if _is_mobile_layout() or not PREMIUM_ACTIONS.has(caption):
		button.text = caption
		return
	# A missing packaged icon must never recreate the owner's blank buttons.
	var path := "res://assets/ui/trenvoq_kit/settings_actions/" + str(PREMIUM_ACTIONS[caption]) + ".png"
	var glyph := load(path) as Texture2D if ResourceLoader.exists(path) else null
	if glyph == null:
		button.text = caption
		button.icon = null
		button.accessibility_name = caption.trim_prefix("← ")
		button.tooltip_text = button.accessibility_name
		if button.has_meta(&"settings_action_label"): button.remove_meta(&"settings_action_label")
		if button.has_meta(&"settings_search_caption"): button.remove_meta(&"settings_search_caption")
		if button.has_meta(&"settings_action_icon_source"): button.remove_meta(&"settings_action_icon_source")
		return
	if not button.has_meta(&"settings_action_help"):
		button.set_meta(&"settings_action_help", button.tooltip_text if button.tooltip_text != button.text else "")
	button.set_meta(&"settings_action_label", caption)
	button.set_meta(&"settings_action_icon_source", path)
	button.set_meta(&"settings_search_caption", caption)
	button.accessibility_name = caption.trim_prefix("← ")
	var help := str(button.get_meta(&"settings_action_help", ""))
	button.tooltip_text = button.accessibility_name + ("\n" + help if not help.is_empty() else "")
	# Internal navigation retains its established target; reduce analogous
	# desktop icon-only action buttons, not the back or window controls.
	var navigation := button.name == &"SettingsDoneButton"
	var glyph_size := 18 if navigation else 16
	var button_size := 28 if navigation else 24
	button.icon = SelfImprovementOverlay.player_icon(glyph, glyph_size)
	button.text = ""
	button.expand_icon = false
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_theme_constant_override("icon_max_width", glyph_size)
	button.custom_minimum_size = Vector2(button_size, button_size)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# Single icon actions under card headings stay close to the left-hand content.
	# Explicit rows/headers retain their established placement.
	if button.get_parent() is VBoxContainer:
		button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	# Compact the icon-only skin, not text fields/selectors/navigation/confirmations.
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var original := button.get_theme_stylebox(state)
		if original is StyleBoxFlat:
			var frame := original.duplicate() as StyleBoxFlat
			frame.content_margin_left = 4 if navigation else 3
			frame.content_margin_right = 4 if navigation else 3
			frame.content_margin_top = 3
			frame.content_margin_bottom = 3
			button.add_theme_stylebox_override(state, frame)
	button.add_theme_color_override("icon_normal_color", Color.WHITE)
	button.add_theme_color_override("icon_hover_color", Color.WHITE)
	button.add_theme_color_override("icon_pressed_color", Color.WHITE)
	button.add_theme_color_override("icon_hover_pressed_color", Color.WHITE)
	button.add_theme_color_override("icon_disabled_color", Color(0.65, 0.62, 0.69, 0.65))

func _style_compact_action(button: Button) -> void:
	var caption := button.text
	var title := caption.to_lower()
	var destructive := title.begins_with("очистить") or title.begins_with("удалить") or title.begins_with("убрать доступ") or title.begins_with("отменить текущие")
	var save := title.begins_with("сохранить")
	var fills := {"normal": Color("#281a3a"), "hover": Color("#3d2656"),
		"pressed": Color("#50306e"), "hover_pressed": Color("#58367a"),
		"disabled": Color("#1c1725")}
	var border := Color("#72529b")
	if destructive:
		fills["normal"] = Color("#342032")
		fills["hover"] = Color("#4c293d")
		fills["pressed"] = Color("#63334a")
		fills["hover_pressed"] = Color("#713951")
		border = Color("#a86e83")
	elif save:
		fills["normal"] = Color("#392451")
		border = ACCENT
	for state in fills:
		var state_border := Color("#4b405e") if state == "disabled" else border
		if not _is_mobile_layout():
			state_border = SelfImprovementOverlay.compact_action_border(state_border, state)
		var frame := _style(fills[state], state_border, 7)
		frame.content_margin_left = 8
		frame.content_margin_right = 8
		frame.content_margin_top = 4
		frame.content_margin_bottom = 4
		button.add_theme_stylebox_override(state, frame)
	var focus := _style(Color.TRANSPARENT, ACCENT, 7)
	focus.content_margin_left = 8
	focus.content_margin_right = 8
	focus.content_margin_top = 4
	focus.content_margin_bottom = 4
	button.add_theme_stylebox_override("focus", focus)
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_color_override("font_color", WHITE)
	button.add_theme_color_override("font_hover_color", WHITE)
	button.add_theme_color_override("font_pressed_color", WHITE)
	button.add_theme_color_override("font_hover_pressed_color", WHITE)
	button.add_theme_color_override("font_disabled_color", Color("#ac9dbd"))
	button.custom_minimum_size.y = maxf(32.0, button.custom_minimum_size.y)
	button.clip_text = false
	button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	if button.name != &"SettingsDoneButton" and not button.text.is_empty():
		if button.icon == null:
			button.icon = _settings_action_icon_size(_settings_action_icon(button))
		# expand_icon excludes the icon from the minimum width in Godot;
		# the icon then collapses to zero when a Flow row shrinks to its text.
		# Reserve the glyph's actual size in the normal minimum calculation.
		button.expand_icon = false
		button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_constant_override("icon_max_width", 24)
		button.add_theme_constant_override("h_separation", 6)
	_set_settings_action_label(button, caption)

# Settings action styles are local; no generic late style may overwrite them.
func _compact_controls(root: Node) -> void:
	for node in root.find_children("*", "Button", true, false):
		var button := node as Button
		if button is OptionButton or button is MenuButton: continue
		if button.has_meta(&"settings_compact") or button.has_meta(&"settings_action_label"): continue
		button.set_meta(&"settings_compact", true)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL if button is CheckButton else Control.SIZE_SHRINK_END
		button.custom_minimum_size.y = 25
		button.add_theme_font_size_override("font_size", 13)
		button.tooltip_text = button.text if button.tooltip_text.is_empty() else button.tooltip_text
		if not button is CheckButton and not button.toggle_mode and not button.text.is_empty():
			_style_compact_action(button)
			continue
		if button.toggle_mode and not button is CheckButton:
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			var down := preload("res://assets/ui/trenvoq_kit/icon_chevron_down.svg")
			var up_image := down.get_image().duplicate() as Image
			up_image.flip_y()
			var up := ImageTexture.create_from_image(up_image)
			var explicit_tooltip := button.tooltip_text if button.tooltip_text != button.text else ""
			var update_disclosure := func(expanded: bool) -> void:
				button.icon = up if expanded else down
				button.tooltip_text = (explicit_tooltip if not explicit_tooltip.is_empty() else button.text) + (" (раскрыто)" if expanded else " (свёрнуто)")
			button.toggled.connect(update_disclosure)
			update_disclosure.call(button.button_pressed)
			button.expand_icon = true
			button.add_theme_constant_override("icon_max_width", 25)
			button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var fills := {"normal": Color.TRANSPARENT, "hover": Color.TRANSPARENT,
			"pressed": Color.TRANSPARENT, "disabled": Color.TRANSPARENT}
		if button is CheckButton or button.toggle_mode:
			# Keep compact rows quiet at rest, but distinguish selected and
			# hovered states from keyboard focus. Godot uses hover_pressed separately.
			fills["hover"] = Color("#a76af518")
			fills["pressed"] = Color("#a76af524")
			fills["hover_pressed"] = Color("#a76af534")
		for state in fills:
			var style := _desktop_nav_style(fills[state])
			style.content_margin_top = 2
			style.content_margin_bottom = 2
			button.add_theme_stylebox_override(state, style)
		var focus := _desktop_nav_style(Color("#a76af518"))
		focus.border_color = ACCENT
		focus.set_border_width_all(1)
		button.add_theme_stylebox_override("focus", focus)

# This confirmation replaces only the content of Settings, never opens a Window.
# The hidden page cannot receive pointer/keyboard input; the epoch rejects late callbacks.
func _confirm_action(title: String, message: String, action: Callable, on_cancel := Callable(), confirm_text := "Подтвердить") -> void:
	if not is_instance_valid(_settings_content) or not popup.visible:
		if on_cancel.is_valid(): on_cancel.call()
		return
	_cancel_inline_confirmation()
	_confirmation_epoch += 1
	var ticket := _confirmation_epoch
	_confirmation_cancel = on_cancel
	var host := VBoxContainer.new()
	host.name = "SettingsInlineConfirmation"
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	host.add_theme_constant_override("separation", 14)
	_confirmation_host = host
	_confirmation_underlay = _inline_surface_host if is_instance_valid(_inline_surface_host) else _settings_content
	_confirmation_underlay.hide()
	_settings_content.get_parent().add_child(host)
	var card := _add_card(host, title, message)
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 12)
	card.add_child(actions)
	var cancel := Button.new()
	cancel.name = "SettingsConfirmationCancel"
	cancel.text = "Отмена"
	var accept := Button.new()
	accept.name = "SettingsConfirmationAccept"
	accept.text = confirm_text
	for button in [cancel, accept]:
		button.custom_minimum_size = Vector2(108, 36)
		button.add_theme_font_size_override("font_size", 15)
		button.add_theme_stylebox_override("normal", _style(Color("#241437"), ACCENT, 8))
		button.add_theme_stylebox_override("hover", _style(Color("#392050"), ACCENT, 8))
		button.add_theme_stylebox_override("pressed", _style(Color("#492a63"), ACCENT, 8))
		var focus := _style(Color.TRANSPARENT, WHITE, 8)
		button.add_theme_stylebox_override("focus", focus)
		actions.add_child(button)
	cancel.pressed.connect(func():
		if ticket == _confirmation_epoch: _cancel_inline_confirmation()
	)
	accept.pressed.connect(func():
		if ticket != _confirmation_epoch or not popup.visible or not is_instance_valid(_confirmation_host): return
		_confirmation_cancel = Callable()
		_cancel_inline_confirmation()
		if action.is_valid(): action.call()
	)
	cancel.grab_focus()

func _cancel_inline_confirmation() -> void:
	if not is_instance_valid(_confirmation_host): return
	_confirmation_epoch += 1
	var dismissed := _confirmation_host
	_confirmation_host = null
	var callback := _confirmation_cancel
	_confirmation_cancel = Callable()
	dismissed.hide()
	dismissed.get_parent().remove_child(dismissed)
	dismissed.queue_free()
	var underlay := _confirmation_underlay
	_confirmation_underlay = null
	if is_instance_valid(underlay): underlay.show()
	if callback.is_valid(): callback.call()

func _add_inline_setup(parent: VBoxContainer, fallback: Button, node_name: String, host_name: String) -> void:
	var host := VBoxContainer.new()
	host.name = host_name
	host.hide()
	parent.add_child(host)
	# Lane B owns wizard contents, process lifecycle and consent.
	call_deferred("_bind_inline_setup", host, fallback, node_name)

func _bind_inline_setup(host: VBoxContainer, fallback: Button, node_name: String) -> void:
	if OS.get_name() != "Windows": return
	if host.get_child_count() > 0: return
	var node := get_parent().get_node_or_null(node_name)
	if node == null or not node.has_method("build_inline"): return
	node.call("build_inline", host)
	if host.get_child_count() == 0: return
	_compact_controls(host)
	fallback.show()
	host.hide()

func _toggle_inline_module(node_name: String, force_open := false) -> bool:
	var prefix := "SettingsVoiceSetup" if node_name == "VoiceSetup" else "SettingsFileSetup"
	var host := popup.find_child(prefix + "Inline", true, false) as VBoxContainer
	var toggle := popup.find_child(prefix + "Toggle", true, false) as Button
	if host == null or toggle == null: return false
	if host.get_child_count() == 0: _bind_inline_setup(host, toggle, node_name)
	if host.get_child_count() == 0: return false
	_compact_controls(host)
	host.visible = force_open or not host.visible
	var caption := "Установка голосового модуля" if node_name == "VoiceSetup" else "Установка модуля разбора файлов"
	_set_settings_action_label(toggle, caption + (" ▴" if host.visible else " ▾"))
	return true

func show_module_setup(node_name: String) -> bool:
	if OS.get_name() != "Windows" or node_name not in ["VoiceSetup", "FileSetup"]: return false
	show_settings("voice" if node_name == "VoiceSetup" else "files")
	return _toggle_inline_module(node_name, true)
