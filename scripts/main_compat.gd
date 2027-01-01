extends "res://scripts/main.gd"

const OWNER_BACKGROUND_MASTER: Texture2D = preload("res://assets/ui/aurorafox_background_master.png")
const DesktopMenu = preload("res://scripts/trenvoq_desktop_menu.gd")
const DesktopLayout = preload("res://scripts/trenvoq_desktop_layout.gd")
const DesktopChrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")
const VIOLET_THEME: Theme = preload("res://ui/themes/TrenvoqDesktop.tres")
const DESKTOP_BACKGROUND: Texture2D = preload("res://assets/ui/trenvoq_desktop_background.png")
const DESKTOP_SIDEBAR: Texture2D = preload("res://assets/ui/trenvoq_desktop_sidebar.png")
const VIOLET_SURFACE := &"ChatSurface"
const DESKTOP_STYLE_STATES := [&"normal", &"hover", &"pressed", &"focus", &"disabled"]
const DESKTOP_COLOR_STATES := [&"font_color", &"font_hover_color"]
const QUIET_UPDATE_IDLE_MSEC := 30000
var _last_desktop_activity_msec := Time.get_ticks_msec()
const PRODUCT_HEADER_ICON: Texture2D = preload("res://assets/ui/trenvoq_app_icon.png")

func _uses_violet_desktop() -> bool:
	return OS.get_name() != "Android" and not bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))

func _apply_button(button: Button, accent := false, danger := false, compact := false) -> void:
	var normal := SURFACE_2 if not accent else Color(0.15, 0.09, 0.25, 0.98)
	var hover := Color(0.105, 0.12, 0.18, 0.99)
	var pressed := Color(0.15, 0.10, 0.23, 1.0)
	var border := BORDER
	if accent:
		border = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.82)
		hover = Color(0.20, 0.13, 0.32, 1.0)
	if danger:
		border = Color(DANGER.r, DANGER.g, DANGER.b, 0.58)
		hover = Color(0.25, 0.08, 0.12, 0.98)
	button.add_theme_stylebox_override("normal", _style(normal, border, 13, 1))
	button.add_theme_stylebox_override("hover", _style(hover, Color(CYAN.r, CYAN.g, CYAN.b, 0.76) if not danger else border, 13, 1))
	button.add_theme_stylebox_override("pressed", _style(pressed, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.95), 13, 1))
	button.add_theme_stylebox_override("focus", _style(hover, Color(CYAN.r, CYAN.g, CYAN.b, 0.90), 13, 1))
	button.add_theme_stylebox_override("disabled", _style(Color(0.06, 0.07, 0.09, 0.72), Color(0.18, 0.20, 0.25, 0.55), 13, 1))
	button.add_theme_color_override("font_color", WHITE)
	button.add_theme_color_override("font_hover_color", WHITE)
	button.add_theme_color_override("font_pressed_color", WHITE)
	button.add_theme_color_override("font_disabled_color", Color(0.45, 0.48, 0.55, 0.75))
	button.add_theme_font_size_override("font_size", 14 if compact else 15)
	button.expand_icon = false
	button.clip_text = true
	if _uses_violet_desktop():
		_apply_violet_button(button, accent, danger)

func _set_status(text: String, good := false, error := false) -> void:
	if not chats.storage_error.is_empty():
		text = chats.storage_error
		good = false
		error = true
	super._set_status(text, good, error)
	if not _uses_violet_desktop() or status == null:
		return
	status.tooltip_text = text
	if text.begins_with("Встроенный AI недоступен"):
		status.text = "ИИ недоступен"
	elif text.begins_with("Локальное ядро готово") or text.begins_with("Локальное ядро установлено"):
		status.text = "ИИ установлен • не проверен"
	DesktopLayout.sync_compact_status(self)

func _apply_violet_button(button: Button, accent: bool, danger: bool) -> void:
	var kind := &"Button"
	match button.name:
		&"SendButton":
			kind = &"PrimaryButton"
		&"NewChatButton":
			kind = &"AccentButton"
		&"ChatSelectButton":
			kind = &"AccentButton" if accent else &"QuietButton"
		&"ChatRenameButton", &"ChatDeleteButton", &"SettingsButton", &"EvolutionLauncher":
			kind = &"QuietButton"
		&"AttachButton", &"WorkButton":
			pass
		_:
			return  # Do not restyle popup, Settings categories or destructive actions.
	for state in DESKTOP_STYLE_STATES:
		# Keep the original dark/red treatment of destructive actions on hover/focus.
		if danger and state in [&"hover", &"pressed", &"focus"]:
			continue
		button.add_theme_stylebox_override(state, VIOLET_THEME.get_stylebox(state, kind))
	for state in DESKTOP_COLOR_STATES:
		button.add_theme_color_override(state, VIOLET_THEME.get_color(state, kind))

func _build_ui() -> void:
	super._build_ui()
	_apply_owner_background()
	_apply_owner_brand_art()
	_ensure_work_entry()
	if _uses_violet_desktop():
		DesktopLayout.style_text_input_context_menu(feedback_owner_correction)
		_apply_violet_desktop()
		_install_desktop_thinking()
		if message_scroll != null:
			message_scroll.get_v_scroll_bar().value_changed.connect(func(_value: float):
				_hide_desktop_selection_action()
				_queue_desktop_message_hover()
			)
			message_scroll.mouse_exited.connect(_queue_desktop_message_hover)
		var title_row := DesktopLayout.install(self)
		if title_row == null and get_window() == get_tree().root and DesktopChrome.uses_native_client_layout(OS.get_name()):
			get_window().borderless = false
		if title_row != null:
			DesktopMenu.install(title_row, self)
			DesktopLayout.put_status_last(title_row)
			if get_window() == get_tree().root and DesktopChrome.uses_native_client_layout(OS.get_name()):
				if DesktopChrome.install(self):
					# Refit after the custom row is installed, without toggling window style.
					_on_viewport_resized.call_deferred()
				else:
					get_window().borderless = false
			for launcher_name in ["WorkButton", "EvolutionLauncher"]:
				var launcher := find_child(launcher_name, true, false) as Button
				if launcher != null:
					launcher.hide()
	elif get_window() == get_tree().root and DesktopChrome.uses_native_client_layout(OS.get_name()):
		# A Windows mobile-preview/no-desktop path still needs its OS frame.
		get_window().borderless = false
	var avatar_slot := find_child("AvatarSlot", true, false) as Control
	if avatar_slot != null:
		avatar_slot.visible = false
		avatar_slot.custom_minimum_size = Vector2.ZERO

func _apply_violet_desktop() -> void:
	var canvas := get_node_or_null("ChatCanvas") as ColorRect
	if canvas != null:
		canvas.color = VIOLET_THEME.get_color(&"canvas", VIOLET_SURFACE)
		_add_violet_texture(canvas, &"TrenvoqDesktopBackground", DESKTOP_BACKGROUND)
	var veil := get_node_or_null("ChatBackgroundVeil") as ColorRect
	if veil != null:
		veil.hide()
	var sidebar := find_child("Sidebar", true, false) as ColorRect
	if sidebar != null:
		sidebar.color = VIOLET_THEME.get_color(&"sidebar", VIOLET_SURFACE)
		_add_violet_texture(sidebar, &"TrenvoqDesktopSidebar", DESKTOP_SIDEBAR)
	for panel_name in [&"HeaderPanel", &"ComposerPanel"]:
		var panel := find_child(panel_name, true, false) as PanelContainer
		if panel != null:
			var key := &"header" if panel_name == &"HeaderPanel" else &"composer"
			panel.add_theme_stylebox_override(&"panel", VIOLET_THEME.get_stylebox(key, VIOLET_SURFACE))
	for field_name in [&"MessageInput", &"ChatSearch"]:
		var field := find_child(field_name, true, false) as Control
		if field != null:
			field.add_theme_stylebox_override(&"normal", VIOLET_THEME.get_stylebox(&"input", VIOLET_SURFACE))
			field.add_theme_stylebox_override(&"focus", VIOLET_THEME.get_stylebox(&"input_focus", VIOLET_SURFACE))
	var settings_button := find_child("SettingsButton", true, false) as Button
	if settings_button != null:
		settings_button.text = ""
		settings_button.tooltip_text = "Настройки"
		settings_button.accessibility_name = "Настройки"
		settings_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		settings_button.custom_minimum_size = Vector2(44, 44)
		var surface := get_node_or_null("EvolutionRuntime/UserControlSurface") as AuroraEvolutionUserControlSurface
		var sidebar_content := settings_button.get_parent() as VBoxContainer
		if surface != null and sidebar_content != null:
			var launcher := surface.move_launcher_to(sidebar_content)
			if launcher != null:
				sidebar_content.move_child(launcher, settings_button.get_index())
				_apply_button(launcher, false, false, true)

func _add_violet_texture(surface: Control, decoration_name: StringName, texture: Texture2D) -> void:
	var decoration := TextureRect.new()
	decoration.name = decoration_name
	decoration.texture = texture
	decoration.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	decoration.stretch_mode = TextureRect.STRETCH_SCALE
	decoration.mouse_filter = Control.MOUSE_FILTER_IGNORE
	surface.add_child(decoration)
	surface.move_child(decoration, 0)
	decoration.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _ensure_work_entry() -> void:
	if OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false)):
		return
	if find_child("WorkButton", true, false) != null:
		return
	var sidebar := find_child("SidebarContent", true, false) as VBoxContainer
	var work_overlay := get_node_or_null("WorkOverlay")
	if sidebar == null or work_overlay == null or not work_overlay.has_method("show_work"):
		return
	var button := Button.new()
	button.name = "WorkButton"
	button.text = "Работа"
	button.tooltip_text = "Проекты и длинные задачи %s" % Brand.DISPLAY_NAME
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y = 44
	button.pressed.connect(Callable(work_overlay, "show_work"))
	sidebar.add_child(button)
	var settings_button := sidebar.get_node_or_null("SettingsButton") as Button
	if settings_button != null:
		sidebar.move_child(button, settings_button.get_index())
	_apply_button(button, false, false, false)

func _logical_background_viewport_size() -> Vector2:
	var window := get_tree().root
	if window != null:
		var logical := window.content_scale_size
		if logical.x > 0 and logical.y > 0:
			return Vector2(logical)
	return get_viewport_rect().size

func _owner_background_texture() -> Texture2D:
	var source_size := OWNER_BACKGROUND_MASTER.get_size()
	var viewport := _logical_background_viewport_size()
	if source_size.x <= 0.0 or source_size.y <= 0.0 or viewport.x <= 0.0 or viewport.y <= 0.0:
		return OWNER_BACKGROUND_MASTER
	var region := Rect2(Vector2.ZERO, source_size)
	var viewport_ratio := viewport.x / viewport.y
	var source_ratio := source_size.x / source_size.y
	if viewport.y > viewport.x:
		# Portrait is intentionally right-focal. Keep at least a one-pixel crop
		# even when the source and target ratios are effectively equal so the
		# character/right frame never falls back to centered/full-width framing.
		var max_portrait_width := maxf(1.0, source_size.x - 1.0)
		var target_width := minf(max_portrait_width, source_size.y * viewport_ratio)
		region.position.x = maxf(0.0, source_size.x - target_width)
		region.size.x = target_width
	elif viewport_ratio > source_ratio:
		var target_height := source_size.x / viewport_ratio
		region.position.y = maxf(0.0, source_size.y - target_height)
		region.size.y = minf(source_size.y, target_height)
	elif viewport_ratio < source_ratio:
		var target_width := source_size.y * viewport_ratio
		region.position.x = maxf(0.0, source_size.x - target_width)
		region.size.x = minf(source_size.x, target_width)
	var cropped := AtlasTexture.new()
	cropped.atlas = OWNER_BACKGROUND_MASTER
	cropped.region = region
	return cropped

func _apply_owner_background() -> void:
	for node in find_children("*", "TextureRect", true, false):
		var rect := node as TextureRect
		if rect.texture == null:
			continue
		var path := rect.texture.resource_path
		if rect.name == "OwnerBackground" or path.ends_with("aurora_background.svg") or path.ends_with("aurora_background_final.svg"):
			rect.name = "OwnerBackground"
			rect.texture = _owner_background_texture()
			rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			rect.modulate = Color(1, 1, 1, 1)
			rect.visible = not _uses_violet_desktop()

func _refresh_attachment_bar() -> void:
	super._refresh_attachment_bar()
	DesktopLayout.refresh_composer_action(self)


func _on_viewport_resized() -> void:
	_hide_desktop_selection_action()
	if _uses_violet_desktop() and find_child("TrenvoqTitleRow", true, false) != null:
		DesktopLayout.fit(self, get_viewport_rect().size)
	super._on_viewport_resized()
	call_deferred("_apply_owner_background")

func _apply_owner_brand_art() -> void:
	var brand_row := find_child("BrandRow", true, false) as HBoxContainer
	if brand_row == null:
		return
	for child in brand_row.get_children():
		if child is TextureRect:
			var image := child as TextureRect
			if image.texture != null and image.texture.resource_path.ends_with("fox_logo.svg"):
				image.visible = false
				image.custom_minimum_size = Vector2.ZERO
				image.queue_free()
	var owner := TextureRect.new()
	owner.name = "OwnerAvatar"
	owner.texture = PRODUCT_HEADER_ICON
	owner.custom_minimum_size = Vector2(52, 52)
	owner.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	owner.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	owner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand_row.add_child(owner)
	var brand_text := brand_row.get_node_or_null("BrandText")
	if brand_text == null:
		for child in brand_row.get_children():
			if child is VBoxContainer:
				brand_text = child
				break
	if brand_text != null:
		brand_row.move_child(owner, brand_text.get_index())

var _desktop_empty_welcome: VBoxContainer
const WELCOME_MODE_PREF := "user://trenvoq_welcome_mode.cfg"

func _load_welcome_work_mode() -> bool:
	var settings := ConfigFile.new()
	return settings.load(WELCOME_MODE_PREF) == OK and settings.get_value("welcome", "last_mode", "chat") == "work"

func _remember_welcome_work_mode(is_work: bool) -> void:
	var settings := ConfigFile.new()
	settings.set_value("welcome", "last_mode", "work" if is_work else "chat")
	if settings.save(WELCOME_MODE_PREF) != OK:
		push_warning("Не удалось сохранить последний режим нового чата.")


func _add_welcome_state() -> void:
	var desktop := _uses_violet_desktop()
	if desktop and is_instance_valid(_desktop_empty_welcome):
		return
	var center := VBoxContainer.new()
	center.name = "WelcomeState"
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.custom_minimum_size.y = 0.0 if desktop else maxf(280.0, get_viewport_rect().size.y * 0.46)
	center.add_theme_constant_override("separation", 10)
	var panel := find_child("MainPanel", true, false) as Control if desktop else null
	if panel != null:
		_desktop_empty_welcome = center
		panel.add_child(center)
	else:
		message_list.add_child(center)

	var eyebrow := Label.new()
	eyebrow.name = "WelcomeProductLabel"
	eyebrow.text = Brand.DISPLAY_NAME
	eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	eyebrow.add_theme_font_size_override("font_size", 12)
	eyebrow.add_theme_color_override("font_color", ACCENT)
	center.add_child(eyebrow)

	var title := Label.new()
	title.name = "WelcomePrompt"
	title.text = "Чем займёмся?"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", WHITE)
	center.add_child(title)

	var subtitle := Label.new()
	subtitle.name = "WelcomeSubtitle"
	subtitle.text = "Чат, код, файлы и локальные инструменты — без лишних панелей."
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.custom_minimum_size.x = DesktopLayout.welcome_subtitle_width(self, get_viewport_rect().size) if _uses_violet_desktop() else 280.0
	subtitle.add_theme_font_size_override("font_size", 15)
	subtitle.add_theme_color_override("font_color", MUTED)
	center.add_child(subtitle)
	if panel != null:
		_add_desktop_welcome_modes(panel)

func _add_desktop_welcome_modes(center: VBoxContainer) -> void:
	var work := get_node_or_null("WorkOverlay")
	if work == null or not work.has_method("show_work"):
		return
	var capsule := PanelContainer.new()
	capsule.name = "WelcomeModeCapsule"
	capsule.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	capsule.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	center.add_child(capsule)
	center.move_child(capsule, 0)
	var mode_offset := MarginContainer.new()
	mode_offset.name = "CurrentModeBadge"
	mode_offset.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	mode_offset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_offset.z_index = 1  # Fixed chat header, above its scrolling messages.
	var badge_raise := 19 if has_meta(&"preview_raised_mode") else 7
	mode_offset.add_theme_constant_override(&"margin_top", -badge_raise)
	mode_offset.add_theme_constant_override(&"margin_bottom", badge_raise)
	mode_offset.hide()
	center.add_child(mode_offset)
	center.move_child(mode_offset, 1)
	var mode_symbol := TextureRect.new()
	mode_symbol.name = "CurrentModeSymbol"
	mode_symbol.custom_minimum_size = Vector2(70, 24)
	mode_symbol.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mode_symbol.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mode_symbol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mode_offset.add_child(mode_symbol)
	var chooser := HBoxContainer.new()
	chooser.name = "WelcomeModeChooser"
	chooser.add_theme_constant_override(&"separation", 0)
	var offset := MarginContainer.new()
	offset.name = "WelcomeModeOffset"
	var capsule_raise := 14 if has_meta(&"preview_raised_mode") else 0
	offset.add_theme_constant_override(&"margin_top", -capsule_raise)
	offset.add_theme_constant_override(&"margin_bottom", capsule_raise)
	capsule.add_child(offset)
	offset.add_child(chooser)
	var chat_mode := Button.new()
	chat_mode.name = "WelcomeChatButton"
	chat_mode.accessibility_name = "Чат"
	chat_mode.tooltip_text = "Обычный вопрос"
	var work_mode := Button.new()
	work_mode.name = "WelcomeWorkButton"
	work_mode.accessibility_name = "Работа"
	work_mode.tooltip_text = "Длительные задачи, проекты и результаты"
	_style_welcome_mode_half(chat_mode)
	_style_welcome_mode_half(work_mode)
	var select := func(is_work: bool):
		chat_mode.icon = preload("res://assets/ui/capsule/chat-off.png") if is_work else preload("res://assets/ui/capsule/chat-on.png")
		work_mode.icon = preload("res://assets/ui/capsule/work-on.png") if is_work else preload("res://assets/ui/capsule/work-off.png")
	select.call(_load_welcome_work_mode())
	chooser.add_child(chat_mode)
	chooser.add_child(work_mode)
	chat_mode.pressed.connect(func():
		_remember_welcome_work_mode(false)
		_set_empty_chat_mode(false)
		select.call(false)
		_sync_inline_folder_button()
		if is_instance_valid(input):
			input.grab_focus()
	)
	work_mode.pressed.connect(func():
		_remember_welcome_work_mode(true)
		_set_empty_chat_mode(true)
		select.call(true)
		_sync_inline_folder_button()
		if is_instance_valid(input):
			input.grab_focus()
	)
	_sync_inline_folder_button()

const WORK_FOLDER_MENU_ID := 117
var _inline_folder_dialog: FileDialog
var _inline_folder_target := ""

func _inline_work_selected(chat: Dictionary) -> bool:
	var rows: Array = chat.get("messages", [])
	return bool(chat.get("inline_work_mode", _load_welcome_work_mode())) if rows.is_empty() else bool(rows[0].get("metadata", {}).get("inline_work", false))

func _set_empty_chat_mode(is_work: bool) -> void:
	var chat := chats.get_active_chat()
	if not chat.is_empty() and chat.get("messages", []).is_empty():
		chat["inline_work_mode"] = is_work
		chats.queue_save()

func _sync_empty_chat_modes(chat: Dictionary, is_work: bool) -> void:
	if chat.is_empty() or not chat.get("messages", []).is_empty():
		return
	if not chat.has("inline_work_mode"):
		chat["inline_work_mode"] = is_work
		chats.queue_save()
	var chat_mode := find_child("WelcomeChatButton", true, false) as Button
	var work_mode := find_child("WelcomeWorkButton", true, false) as Button
	if chat_mode != null and work_mode != null:
		chat_mode.icon = preload("res://assets/ui/capsule/chat-off.png") if is_work else preload("res://assets/ui/capsule/chat-on.png")
		work_mode.icon = preload("res://assets/ui/capsule/work-on.png") if is_work else preload("res://assets/ui/capsule/work-off.png")

func _inline_folder(chat: Dictionary) -> String:
	if chat.has("inline_work_folder"):
		return str(chat["inline_work_folder"])
	var rows: Array = chat.get("messages", [])
	return "" if rows.is_empty() else str(rows[0].get("metadata", {}).get("work_folder", ""))

func _sync_inline_folder_button() -> void:
	if chats == null or not _uses_violet_desktop():
		return
	var input_row := find_child("InputRow", true, false) as HBoxContainer
	var more := find_child("ComposerMore", true, false) as MenuButton
	if input_row == null or more == null:
		return
	var composer := input_row.get_parent() as VBoxContainer
	if composer == null:
		return
	var chat := chats.get_active_chat()
	var is_work := _inline_work_selected(chat)
	var catalog := composer.get_node_or_null("ComposerToolsCatalog") as Control
	if catalog != null and (str(catalog.get_meta(&"tool_chat_id", "")) != str(chat.get("id", "")) or bool(catalog.get_meta(&"tool_work_mode", false)) != is_work):
		catalog.hide()
	_sync_empty_chat_modes(chat, is_work)
	if is_instance_valid(input):
		DesktopLayout.sync_composer_hint_mode(input, is_work)
		input.accessibility_name = "Описание задачи" if is_work else "Текст сообщения"
		input.tooltip_text = "Опишите задачу. Enter — отправить, Shift+Enter — новая строка. Рабочая папка выбирается в меню +." if is_work else "Enter — отправить • Shift+Enter — новая строка • файлы можно перетащить в окно"
	if is_instance_valid(_desktop_empty_welcome):
		var title := _desktop_empty_welcome.get_node_or_null("WelcomePrompt") as Label
		var subtitle := _desktop_empty_welcome.get_node_or_null("WelcomeSubtitle") as Label
		if title != null:
			title.text = "Что нужно сделать?" if is_work else "Чем займёмся?"
		if subtitle != null:
			subtitle.text = "Выберите рабочую папку в меню + и опишите нужный результат." if is_work else "Чат, код, файлы и локальные инструменты — без лишних панелей."
	var folder := _inline_folder(chat)
	var popup := more.get_popup()
	if not popup.has_meta(&"inline_folder_action"):
		popup.set_meta(&"inline_folder_action", true)
		popup.id_pressed.connect(func(id: int):
			if id == WORK_FOLDER_MENU_ID and _inline_work_selected(chats.get_active_chat()):
				_pick_inline_work_folder()
		)
	var item := popup.get_item_index(WORK_FOLDER_MENU_ID)
	if is_work and item < 0:
		popup.add_icon_item(OPEN_FOLDER_ICON, "Выбрать рабочую папку…", WORK_FOLDER_MENU_ID)
		popup.set_item_icon_max_width(popup.get_item_index(WORK_FOLDER_MENU_ID), 17)
	elif not is_work and item >= 0:
		popup.remove_item(item)
	var offset := composer.get_node_or_null("WorkFolderOffset") as MarginContainer
	var chip := offset.get_node_or_null("WorkFolderChip") as PanelContainer if offset != null else null
	if chip == null:
		offset = MarginContainer.new()
		offset.name = "WorkFolderOffset"
		offset.mouse_filter = Control.MOUSE_FILTER_IGNORE
		offset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		offset.add_theme_constant_override(&"margin_top", -3)
		composer.add_child(offset)
		composer.move_child(offset, input_row.get_index() + 1)
		chip = PanelContainer.new()
		chip.name = "WorkFolderChip"
		chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var inset := StyleBoxEmpty.new()
		inset.content_margin_left = 8.0
		chip.add_theme_stylebox_override(&"panel", inset)
		offset.add_child(chip)
		var row := HBoxContainer.new()
		row.name = "Parts"
		row.add_theme_constant_override(&"separation", 1)
		chip.add_child(row)
		var pick := Button.new()
		pick.name = "WorkFolderPicker"
		pick.clip_text = true
		pick.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_style_inline_work_folder_action(pick)
		pick.pressed.connect(_pick_inline_work_folder)
		row.add_child(pick)
		var remove := Button.new()
		remove.name = "UnlinkFolder"
		remove.custom_minimum_size = Vector2(22, 24)
		_style_inline_work_folder_action(remove)
		remove.alignment = HORIZONTAL_ALIGNMENT_CENTER
		remove.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		remove.add_theme_constant_override(&"icon_max_width", 14)
		var folder_icon := preload("res://assets/ui/trenvoq_kit/icon_work_folder_bright.svg")
		remove.icon = folder_icon
		var refresh_glyph := func():
			var hovered := row.is_visible_in_tree() and row.get_global_rect().has_point(row.get_global_mouse_position())
			var show_unlink := hovered or remove.has_focus()
			remove.text = "×" if show_unlink else ""
			remove.icon = null if show_unlink else folder_icon
		var reveal_unlink := func():
			remove.text = "×"
			remove.icon = null
		for hover_target: Control in [remove, pick]:
			hover_target.mouse_entered.connect(reveal_unlink)
			hover_target.mouse_exited.connect(refresh_glyph, CONNECT_DEFERRED)
		remove.focus_entered.connect(reveal_unlink)
		remove.focus_exited.connect(refresh_glyph, CONNECT_DEFERRED)
		chip.visibility_changed.connect(refresh_glyph, CONNECT_DEFERRED)
		remove.tooltip_text = "Отвязать папку от чата. Файлы останутся на диске."
		remove.accessibility_name = "Отвязать папку"
		remove.pressed.connect(func():
			if not request_busy:
				chats.set_inline_work_folder(chats.active_chat_id, "")
				_sync_inline_folder_button()
				input.grab_focus()
		)
		row.add_child(remove)
		row.move_child(remove, 0)
	var pick := chip.get_node("Parts/WorkFolderPicker") as Button
	pick.text = folder.get_file()
	var label_width := pick.get_theme_font(&"font").get_string_size(pick.text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, pick.get_theme_font_size(&"font_size")).x
	pick.custom_minimum_size = Vector2(clampf(ceilf(label_width) + 2.0, 24.0, 144.0), 24.0)
	pick.accessibility_name = "Рабочая папка: " + pick.text
	pick.tooltip_text = "Сменить рабочую папку\n" + folder
	offset.visible = is_work and not folder.is_empty()
	DesktopLayout.fit_composer_margins(self, get_viewport_rect().size)

func _style_inline_work_folder_action(button: Button) -> void:
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override(&"font_size", 12)
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("#d0a6fb")
	focus.border_width_bottom = 1
	focus.set_content_margin_all(0.0)
	button.add_theme_stylebox_override(&"focus", focus)
	button.add_theme_color_override(&"font_color", Color("#e8d9f6"))
	button.add_theme_color_override(&"font_hover_color", Color.WHITE)
	button.add_theme_color_override(&"font_focus_color", Color.WHITE)
	button.add_theme_color_override(&"font_pressed_color", Color("#d7b4ff"))

func _pick_inline_work_folder() -> void:
	if request_busy or file_processing_busy or not _inline_work_selected(chats.get_active_chat()):
		return
	if is_instance_valid(_inline_folder_dialog) and _inline_folder_dialog.visible:
		return
	if _inline_folder_dialog == null:
		_inline_folder_dialog = FileDialog.new()
		_inline_folder_dialog.mode_overrides_title = false
		_inline_folder_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_inline_folder_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_inline_folder_dialog.title = "Выбрать рабочую папку"
		_inline_folder_dialog.ok_button_text = "Выбрать"
		_inline_folder_dialog.cancel_button_text = "Отмена"
		_inline_folder_dialog.use_native_dialog = true
		_inline_folder_dialog.dir_selected.connect(func(path: String):
			var target := _inline_folder_target
			_inline_folder_target = ""
			if target == chats.active_chat_id and _inline_work_selected(chats.get_active_chat()) and not request_busy:
				_set_inline_work_folder(target, path)
		)
		_inline_folder_dialog.canceled.connect(func(): _inline_folder_target = "")
		add_child(_inline_folder_dialog)
	_inline_folder_target = chats.active_chat_id
	var start := _inline_folder(chats.get_active_chat())
	if start.is_empty() or not DirAccess.dir_exists_absolute(start):
		start = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if start.is_empty() or not DirAccess.dir_exists_absolute(start):
		var home := OS.get_environment("USERPROFILE") if OS.get_name() == "Windows" else OS.get_environment("HOME")
		start = home.path_join("Documents")
		if not DirAccess.dir_exists_absolute(start):
			start = home
	if not start.is_empty() and DirAccess.dir_exists_absolute(start):
		_inline_folder_dialog.current_dir = start
	_inline_folder_dialog.popup_centered_ratio(0.65)

func _set_inline_work_folder(chat_id: String, path: String) -> void:
	if not chats.get_chat(chat_id).is_empty() and DirAccess.dir_exists_absolute(path):
		chats.set_inline_work_folder(chat_id, path.simplify_path().trim_suffix("/"))
		_sync_inline_folder_button()

func submit_voice_text(text: String) -> void:
	if not _desktop_reply_quote.is_empty():
		_set_chat_status("Голосовая реплика не отправлена. Цитата в черновике сохранена.")
		return
	super.submit_voice_text(text)

func _submit_current(authorized_voice_text := "", voice_origin := "") -> void:
	if not _uses_violet_desktop() or chats == null or not _inline_work_selected(chats.get_active_chat()):
		await super._submit_current(authorized_voice_text, voice_origin)
		return
	if request_busy or file_processing_busy:
		_set_status("Дождитесь окончания текущей обработки.")
		return
	if not pending_attachments.is_empty():
		_set_chat_status("В этом варианте «Работы» отправляется только текст. Черновик сохранён.")
		return
	var prompt := authorized_voice_text.strip_edges() if not authorized_voice_text.is_empty() else input.text.strip_edges()
	if prompt.is_empty():
		return
	var chat := chats.get_active_chat()
	var folder := _inline_folder(chat)
	if folder.is_empty() or not DirAccess.dir_exists_absolute(folder):
		_set_chat_status("Сначала выберите рабочую папку. Черновик сохранён.")
		return
	var manager := get_node_or_null("WorkManager") as AuroraWorkManager
	if not ComputerClient.master_enabled_from(self) or manager == null or manager.running:
		_set_chat_status("«Работа» остановлена или занята. Черновик сохранён.")
		return
	var origin := str(chat.get("id", ""))
	var project := manager.store.create_project("Задачи чата", "", "inline-" + origin, false)
	if project.is_empty() or not manager.store.project_persistence_confirmed(str(project.get("id", ""))):
		_set_chat_status("Запись проекта не подтверждена. Черновик сохранён.")
		return
	_begin_composer_request(true)
	var stop_check := Callable(self, "_composer_cancel_check").bind(_composer_request_cancel)
	AuroraVoice.stop()
	var reply_context := _take_desktop_reply_context()
	var work_metadata := {"inline_work": true, "work_folder": folder}
	if not reply_context.is_empty():
		work_metadata["reply_quote"] = reply_context
	chats.add_message("user", prompt, [], work_metadata, origin)
	var status_id := chats.add_message("assistant", "Выполняю задачу локально…", [], {"work_pending": true}, origin)
	if authorized_voice_text.is_empty():
		input.clear()
	_refresh_chat_list()
	_render_active_chat()
	_scroll_messages_to_bottom.call_deferred()
	ai_working_started.emit("AI_WORKING")
	var result: Dictionary = await manager.run_inline_text(str(project.get("id", "")), prompt, stop_check, reply_context)
	var body := str(result.get("result", "")) if result.get("ok", false) else str(result.get("error", "Не удалось выполнить задачу."))
	var exported := ""
	if result.get("ok", false) and not chats.get_chat(origin).is_empty():
		_record_composer_activity("Сохраняю результат: " + folder.get_file())
		exported = _copy_inline_result(folder, str(result.get("artifact_path", "")))
		body += "\n\nРезультат сохранён: " + exported.get_file() if not exported.is_empty() else "\n\nКопию в рабочую папку сохранить не удалось. Результат остался в чате."
	chats.finish_work_status(origin, status_id, body, {"response_origin": "inline_work", "work_file": exported, "composer_activity": _composer_activity_steps.duplicate()})
	ai_working_finished.emit()
	request_busy = false
	if chats.active_chat_id == origin:
		# This updates an existing bubble, so invalidate the append-only renderer.
		_rendered_chat_id = ""
		_render_active_chat()
		if result.get("state", "") == AuroraWorkStore.STATE_CANCELLED:
			_set_status("Задача отменена.")
		else:
			_set_status("Работа завершена." if result.get("ok", false) else "Задача не выполнена.")
	_refresh_chat_list()

func _copy_inline_result(folder: String, artifact: String) -> String:
	if artifact.is_empty() or not DirAccess.dir_exists_absolute(folder):
		return ""
	var name := "TRENVOQ-" + Crypto.new().generate_random_bytes(12).hex_encode() + ".md"
	var target := folder.path_join(name)
	if FileAccess.file_exists(target):
		return ""
	return target if DirAccess.copy_absolute(ProjectSettings.globalize_path(artifact), target) == OK else ""

func _style_welcome_mode_half(item: Button) -> void:
	item.custom_minimum_size = Vector2(112, 36)
	item.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		item.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("#f7d8ff")
	focus.border_width_bottom = 2
	focus.expand_margin_left = -16
	focus.expand_margin_right = -16
	focus.expand_margin_bottom = -3
	item.add_theme_stylebox_override(&"focus", focus)

var _closed_desktop_folders: Dictionary = {}

func _refresh_chat_list(query: String = "") -> void:
	query = _effective_chat_query(query)
	super._refresh_chat_list(query)
	if not _uses_violet_desktop() or chat_list == null:
		return
	var groups: Dictionary = {}
	var recent: Array[Control] = []
	for node in chat_list.get_children():
		var row := node as HBoxContainer
		if row == null or row.is_queued_for_deletion() or row.get_node_or_null("ChatRowMenu") != null:
			continue
		var choice := row.get_node_or_null("ChatSelectButton") as Button
		var rename := row.get_node_or_null("ChatRenameButton") as Button
		var remove := row.get_node_or_null("ChatDeleteButton") as Button
		if choice == null or rename == null or remove == null:
			continue
		row.add_theme_constant_override(&"separation", 1)
		choice.custom_minimum_size.y = 19
		choice.add_theme_font_size_override(&"font_size", 13)
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		DesktopLayout.style_compact_label(choice, str(row.get_meta(&"chat_id", "")) == chats.active_chat_id)
		for state in DESKTOP_STYLE_STATES:
			choice.get_theme_stylebox(state).set_content_margin(SIDE_RIGHT, 2.0)
			choice.get_theme_stylebox(state).set_content_margin(SIDE_LEFT, 4.0)
		rename.hide()
		remove.hide()
		var menu := MenuButton.new()
		menu.name = "ChatRowMenu"
		menu.text = "…"
		menu.accessibility_name = "Действия с чатом: " + choice.text
		menu.tooltip_text = "Действия с чатом"
		menu.custom_minimum_size = Vector2(24, 19)
		menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		menu.add_theme_font_size_override(&"font_size", 13)
		DesktopLayout.style_compact_label(menu)
		for state in DESKTOP_STYLE_STATES:
			menu.get_theme_stylebox(state).set_content_margin(SIDE_LEFT, 3.0)
			menu.get_theme_stylebox(state).set_content_margin(SIDE_RIGHT, 3.0)
		menu.flat = true
		menu.get_popup().theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
		menu.get_popup().add_item("Переименовать", 1)
		var chat_id := str(row.get_meta(&"chat_id", ""))
		var folder := str(chats.get_chat(chat_id).get("folder", "")).strip_edges()
		menu.get_popup().add_item("Папка чата…", 3)
		menu.get_popup().add_separator()
		menu.get_popup().add_item("Удалить", 2)
		menu.get_popup().id_pressed.connect(func(id: int):
			if not _chat_row_current(row):
				return
			if id == 1:
				rename.pressed.emit()
			elif id == 2:
				remove.pressed.emit()
			elif id == 3:
				_open_desktop_folder_dialog(chat_id, folder, query)
		)
		row.add_child(menu)
		if folder.is_empty():
			recent.append(row)
		else:
			if not groups.has(folder):
				groups[folder] = []
			groups[folder].append(row)
	_group_desktop_chat_rows(groups, recent, query)

func _group_desktop_chat_rows(groups: Dictionary, recent: Array[Control], query: String) -> void:
	var names := groups.keys()
	names.sort_custom(func(a, b): return str(a).naturalnocasecmp_to(str(b)) < 0)
	for name in names:
		var folder_name := str(name)
		var heading := Button.new()
		heading.name = "ChatFolderHeading"
		heading.accessibility_name = "Папка: " + folder_name
		heading.tooltip_text = folder_name
		heading.alignment = HORIZONTAL_ALIGNMENT_LEFT
		heading.focus_mode = Control.FOCUS_ALL
		heading.custom_minimum_size.y = 31
		heading.add_theme_font_size_override(&"font_size", 14)
		heading.clip_text = true
		heading.flat = true
		var folder_stack := VBoxContainer.new()
		folder_stack.name = "ChatFolderRows"
		folder_stack.add_theme_constant_override(&"separation", 3)
		chat_list.add_child(heading)
		chat_list.add_child(folder_stack)
		folder_stack.visible = not bool(_closed_desktop_folders.get(folder_name, false)) or not query.is_empty()
		heading.text = folder_name
		heading.icon = OPEN_FOLDER_ICON if folder_stack.visible else CLOSED_FOLDER_ICON
		heading.add_theme_constant_override(&"icon_max_width", 23)
		heading.pressed.connect(func():
			folder_stack.visible = not folder_stack.visible
			_closed_desktop_folders[folder_name] = not folder_stack.visible
			heading.icon = OPEN_FOLDER_ICON if folder_stack.visible else CLOSED_FOLDER_ICON
		)
		for row in groups[folder_name]:
			row.reparent(folder_stack, false)
	if not recent.is_empty():
		var heading := Label.new()
		heading.name = "DesktopRecentHeading"
		heading.text = "Недавние"
		heading.add_theme_font_size_override(&"font_size", 14)
		heading.add_theme_color_override(&"font_color", Color("#e071ff"))
		chat_list.add_child(heading)
		for row in recent:
			chat_list.move_child(row, -1)

func _open_desktop_folder_dialog(chat_id: String, old_folder: String, _query: String) -> void:
	_open_chat_edit(chat_id, "folder", old_folder)

func _bubble_width() -> float:
	if _uses_violet_desktop():
		# Use the viewport target. Reading the existing ScrollContainer width here
		# makes wide bubbles keep the compact layout at its previous minimum size.
		var target := DesktopLayout.message_bubble_budget(self, get_viewport_rect().size)
		return maxf(160.0, target)
	var available := get_viewport_rect().size.x
	if message_scroll != null and message_scroll.size.x > 0.0:
		available = message_scroll.size.x
	available = maxf(240.0, available - 10.0)
	if available < 760.0:
		return maxf(240.0, available * 0.90)
	return minf(780.0, maxf(320.0, available * 0.72))

const CLOSED_FOLDER_ICON: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_folder_closed_clean.svg")
const OPEN_FOLDER_ICON: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_work_folder_bright.svg")
const MESSAGE_ACTION_LIKE: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_like.svg")
const MESSAGE_ACTION_DISLIKE: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_dislike.svg")
const MESSAGE_ACTION_REPLY: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_reply.svg")
const MESSAGE_ACTION_FORWARD: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_forward.svg")
const MAX_REPLY_QUOTE := 4000
var _desktop_thinking: Label
var _desktop_thinking_timer: Timer
var _desktop_thinking_phase := 0
var _desktop_keyboard_navigation := false
var _desktop_reply_quote := ""
var _desktop_reply_chat_id := ""
var _desktop_reply_preview: HBoxContainer
var _desktop_reply_label: Label
var _desktop_selection_action: Button
var _desktop_selection_source: WeakRef
var _desktop_selection_chat_id := ""
var _desktop_selection_text := ""
var _desktop_selection_start := Vector2.INF
var _desktop_selection_epoch := 0

func _remember_chat_draft() -> void:
	super._remember_chat_draft()
	if not _desktop_reply_quote.is_empty() and _desktop_reply_chat_id == chats.active_chat_id:
		var draft: Dictionary = _chat_drafts.get(chats.active_chat_id, {})
		draft["reply_quote"] = _desktop_reply_quote
		_chat_drafts[chats.active_chat_id] = draft

func _restore_chat_draft() -> void:
	var draft: Dictionary = _chat_drafts.get(chats.active_chat_id, {})
	var quote := str(draft.get("reply_quote", ""))
	super._restore_chat_draft()
	_clear_desktop_reply()
	if not quote.is_empty():
		_set_desktop_reply(quote)

func _render_active_chat() -> void:
	_hide_desktop_selection_action()
	var overlay := get_node_or_null("VoiceOverlay")
	if overlay != null and chats != null:
		overlay.call("stop_live_voice_on_chat_change", chats.active_chat_id)
	if not _desktop_reply_chat_id.is_empty() and _desktop_reply_chat_id != chats.active_chat_id:
		_clear_desktop_reply()
	if is_instance_valid(_desktop_thinking_block) and _desktop_thinking_block.get_parent() == message_list:
		_desktop_thinking_block.reparent(self, false)
	super._render_active_chat()
	_place_desktop_thinking()
	_sync_empty_desktop_composer()
	_sync_inline_folder_button()

func _sync_empty_desktop_composer() -> void:
	if not _uses_violet_desktop() or chats == null:
		return
	var panel := find_child("MainPanel", true, false) as Control
	var composer := find_child("ComposerMargin", true, false) as Control
	var messages := find_child("MessagesMargin", true, false) as Control
	if panel == null or composer == null or messages == null:
		return
	var rows: Array = chats.get_active_chat().get("messages", [])
	var empty := rows.is_empty()
	if empty and not is_instance_valid(_desktop_empty_welcome):
		_add_welcome_state()
	if not is_instance_valid(_desktop_empty_welcome):
		return
	var target: Control = _desktop_empty_welcome if empty else panel
	var move_composer := composer.get_parent() != target
	var restore_focus := move_composer and input != null and input.has_focus()
	if empty:
		_desktop_empty_welcome.show()
	if move_composer:
		composer.reparent(target, false)
	_desktop_empty_welcome.visible = empty
	var modes := panel.get_node_or_null("WelcomeModeCapsule") as Control
	if modes != null:
		modes.visible = empty
	var mode_badge := panel.get_node_or_null("CurrentModeBadge") as MarginContainer
	if mode_badge != null:
		mode_badge.visible = not empty
		if not empty:
			var is_work := _inline_work_selected(chats.get_active_chat())
			var mode_symbol := mode_badge.get_node("CurrentModeSymbol") as TextureRect
			mode_symbol.texture = preload("res://assets/ui/capsule/work-mode-label.png") if is_work else preload("res://assets/ui/capsule/chat-mode-label.png")
			mode_symbol.custom_minimum_size.x = 82.0 if is_work else 60.0
			mode_symbol.accessibility_name = "Работа" if is_work else "Чат"
	var surface := composer.find_child("ComposerPanel", true, false) as PanelContainer
	if surface != null:
		if not surface.has_meta(&"dock_panel_style"):
			surface.set_meta(&"dock_panel_style", surface.get_theme_stylebox(&"panel"))
		if empty:
			surface.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
		else:
			surface.add_theme_stylebox_override(&"panel", surface.get_meta(&"dock_panel_style"))
	if move_composer:
		DesktopLayout.fit_composer_margins(self, get_viewport_rect().size)
	if empty:
		var balance := _desktop_empty_welcome.get_node_or_null("WelcomeCenterBalance") as Control
		if balance == null:
			balance = Control.new()
			balance.name = "WelcomeCenterBalance"
			balance.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_desktop_empty_welcome.add_child(balance)
			input.minimum_size_changed.connect(_refresh_empty_composer_balance, CONNECT_DEFERRED)
		_desktop_empty_welcome.move_child(balance, _desktop_empty_welcome.get_child_count() - 1)
		_refresh_empty_composer_balance()
	messages.visible = not empty
	if restore_focus:
		input.grab_focus.call_deferred()

func _refresh_empty_composer_balance() -> void:
	if not is_instance_valid(_desktop_empty_welcome) or input == null:
		return
	var balance := _desktop_empty_welcome.get_node_or_null("WelcomeCenterBalance") as Control
	if balance == null:
		return
	var separation := _desktop_empty_welcome.get_theme_constant(&"separation")
	var height := 36.0 - separation
	for heading: Control in [_desktop_empty_welcome.get_node("WelcomeProductLabel"),
		_desktop_empty_welcome.get_node("WelcomePrompt"), _desktop_empty_welcome.get_node("WelcomeSubtitle")]:
		height += heading.get_combined_minimum_size().y + separation
	# Match the growth above with a spacer below so the bottom edge does not move.
	balance.custom_minimum_size.y = height + maxf(0.0, input.custom_minimum_size.y - DesktopLayout.COMPOSER_SINGLE_LINE)

func _add_message_card(message: Dictionary) -> void:
	if _uses_violet_desktop() and bool(message.get("metadata", {}).get("work_pending", false)):
		return # The live indicator already represents this pending Work request.
	super._add_message_card(message)
	if message_list == null or message_list.get_child_count() == 0:
		return
	var row := message_list.get_child(message_list.get_child_count() - 1)
	if not row is HBoxContainer:
		return
	if _uses_violet_desktop():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card != null:
			var key := &"user_message" if str(message.get("role", "assistant")) == "user" else &"assistant_message"
			card.add_theme_stylebox_override(&"panel", VIOLET_THEME.get_stylebox(key, VIOLET_SURFACE) if key == &"user_message" else StyleBoxEmpty.new())
			if key == &"assistant_message":
				var inset := card.get_child(0) as MarginContainer
				inset.add_theme_constant_override(&"margin_left", 0)
				inset.add_theme_constant_override(&"margin_right", 0)
				card.set_meta(&"text_horizontal_inset", 0.0)
			var meta := card.find_child("MessageSender", true, false) as Label
			if meta != null:
				card.tooltip_text = "" if key == &"user_message" else meta.text
				meta.hide()
			var content := card.find_child("MessageContent", true, false) as RichTextLabel
			if content != null:
				content.add_theme_font_size_override(&"normal_font_size", 14)
				content.add_theme_color_override(&"default_color", Color("#f5efff"))
			if str(message.get("role", "assistant")) == "assistant":
				_add_desktop_message_actions(row, card, message)
			elif content != null:
				_add_desktop_user_tools(row, message)
				var prior := str(message.get("metadata", {}).get("reply_quote", ""))
				if not prior.is_empty():
					var quote := Label.new()
					quote.name = "TrenvoqSentReplyQuote"
					quote.text = "↩ " + prior.replace("\n", " ").replace("\r", " ").left(180)
					quote.tooltip_text = prior
					quote.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
					quote.add_theme_font_size_override(&"font_size", 12)
					quote.add_theme_color_override(&"font_color", Color("#d9bcff"))
					content.get_parent().add_child(quote)
					content.get_parent().move_child(quote, content.get_index())
			if content != null:
				_fit_desktop_card(card, content, _bubble_width())
	for child in row.get_children():
		if child is TextureRect:
			child.visible = false
			child.custom_minimum_size = Vector2.ZERO
			child.queue_free()

func _add_desktop_user_tools(row: HBoxContainer, message: Dictionary) -> void:
	var source_text := str(message.get("content", ""))
	var sent_time := str(message.get("time", ""))
	if source_text.strip_edges().is_empty() and sent_time.is_empty():
		return
	var inset := MarginContainer.new()
	inset.name = "TrenvoqUserToolsInset"
	inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Match the 21px from the bubble's lower edge to the toolbar center
	# and the approximately 12px right inset to the painted pencil.
	var lift := message_list.get_theme_constant(&"separation") - 7
	inset.add_theme_constant_override(&"margin_top", -lift)
	inset.add_theme_constant_override(&"margin_bottom", lift)
	inset.add_theme_constant_override(&"margin_right", 4)
	message_list.add_child(inset)
	var actions := HBoxContainer.new()
	actions.name = "TrenvoqUserTools"
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.size_flags_horizontal = Control.SIZE_SHRINK_END
	actions.add_theme_constant_override(&"separation", 2)
	inset.add_child(actions)
	var stamp := Label.new()
	stamp.name = "UserMessageSentAt"
	stamp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stamp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stamp.add_theme_font_size_override(&"font_size", 11)
	stamp.add_theme_color_override(&"font_color", Color("#aa9dbd"))
	stamp.text = _desktop_message_timestamp(sent_time)
	stamp.visible = not stamp.text.is_empty()
	actions.add_child(stamp)
	var copy := Button.new()
	copy.name = "UserCopyMessage"
	_configure_answer_tool(copy, preload("res://assets/ui/trenvoq_kit/icon_copy.svg"), "Скопировать сообщение")
	copy.disabled = source_text.strip_edges().is_empty()
	copy.pressed.connect(func(): DisplayServer.clipboard_set(source_text))
	actions.add_child(copy)
	var edit := Button.new()
	edit.name = "UserEditMessage"
	_configure_answer_tool(edit, preload("res://assets/ui/trenvoq_kit/icon_edit_message.svg"), "Редактировать в черновике")
	edit.disabled = copy.disabled
	var source_chat_id := chats.active_chat_id
	edit.pressed.connect(func(): _stage_desktop_user_edit(source_chat_id, source_text))
	actions.add_child(edit)
	row.set_meta(&"desktop_pointer_actions", [copy, edit])
	row.set_meta(&"desktop_user_tools", actions)
	actions.modulate.a = 0.0
	_set_desktop_pointer_actions([copy, edit], false)
	for action in [copy, edit]:
		action.focus_entered.connect(_queue_desktop_message_hover)
		action.focus_exited.connect(_queue_desktop_message_hover)

func _desktop_message_timestamp(value: String) -> String:
	if value.length() < 16 or value.substr(10, 1) != "T":
		return ""
	var date := Time.get_datetime_dict_from_unix_time(Time.get_unix_time_from_datetime_string(value))
	var weekday: int = date.weekday
	var names := ["воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"]
	return "%s, %02d.%02d %s" % [names[weekday], date.day, date.month, value.substr(11, 5)]

func _stage_desktop_user_edit(chat_id: String, source_text: String) -> void:
	if input == null or chats.active_chat_id != chat_id or source_text.strip_edges().is_empty():
		return
	if request_busy or file_processing_busy:
		_set_status("Дождись завершения текущего запроса")
		return
	if not input.text.is_empty() or not pending_attachments.is_empty() or not _desktop_reply_quote.is_empty():
		_set_chat_status("Черновик не заменён. Сначала закончи текущее сообщение.")
		input.grab_focus()
		return
	input.text = source_text
	input.text_changed.emit()
	var line := input.get_line_count() - 1
	input.set_caret_line(line)
	input.set_caret_column(input.get_line(line).length())
	input.grab_focus()
	_set_chat_status("Текст в черновике. Исходное сообщение не изменено.")

func _add_desktop_message_actions(row: HBoxContainer, card: PanelContainer, message: Dictionary) -> void:
	var source_text := str(message.get("content", ""))
	var feedback := card.find_child("FeedbackControls", true, false) as HBoxContainer
	if feedback != null:
		# Keep the original connected buttons and feedback state label. A sibling
		# row won't affect either bubble's horizontal anchor or width calculation.
		feedback.name = "FeedbackControls_%s" % feedback.get_instance_id()
		var lift := MarginContainer.new()
		lift.name = "TrenvoqFeedbackInset"
		lift.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lift.add_theme_constant_override(&"margin_top", -10)
		lift.add_theme_constant_override(&"margin_bottom", 6)
		message_list.add_child(lift)
		feedback.reparent(lift, false)
		feedback.add_theme_constant_override(&"separation", 1)
		feedback.alignment = BoxContainer.ALIGNMENT_BEGIN
		var score := int(message.get("feedback", {}).get("score", 0))
		_add_desktop_answer_tools(feedback, score, source_text)

	if source_text.strip_edges().is_empty():
		return
	row.add_theme_constant_override(&"separation", 3)
	var reply := Button.new()
	reply.name = "ReplyToAssistantMessage"
	reply.icon = MESSAGE_ACTION_REPLY
	reply.tooltip_text = "Ответить на это сообщение"
	reply.accessibility_name = reply.tooltip_text
	reply.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_desktop_message_action(reply, false)
	row.add_child(reply)
	var source_chat_id := chats.active_chat_id
	reply.pressed.connect(func():
		if source_chat_id == chats.active_chat_id:
			_set_desktop_reply(source_text)
	)
	var forward := _add_desktop_forward_action(row, source_chat_id, source_text)
	row.set_meta(&"desktop_pointer_actions", [reply, forward])
	_set_desktop_pointer_actions([reply, forward], false)
	for action in [reply, forward]:
		action.focus_entered.connect(_queue_desktop_message_hover)
		action.focus_exited.connect(_queue_desktop_message_hover)
	forward.get_popup().popup_hide.connect(_queue_desktop_message_hover)

func _add_desktop_answer_tools(feedback: HBoxContainer, score: int, source_text: String) -> void:
	var positive := feedback.get_node_or_null("FeedbackPositive") as Button
	var negative := feedback.get_node_or_null("FeedbackNegative") as Button
	if positive == null or negative == null:
		return
	positive.hide()
	negative.hide()
	var rating := MenuButton.new()
	rating.name = "AssistantRatingMenu"
	var thumbs_up := preload("res://assets/ui/trenvoq_kit/icon_rating_like_flat.svg")
	var thumbs_down := preload("res://assets/ui/trenvoq_kit/icon_rating_dislike_flat.svg")
	_configure_answer_tool(rating, preload("res://assets/ui/trenvoq_kit/icon_rating_pair_owner.png"), "Оценить ответ", 22.0)
	if score != 0:
		rating.add_theme_color_override(&"icon_normal_color", Color("#d6a5ff"))
	feedback.add_child(rating)
	rating.add_theme_constant_override(&"icon_max_width", 21)
	var vote := rating.get_popup()
	vote.theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
	vote.add_radio_check_item("Хороший ответ", 1)
	vote.add_radio_check_item("Плохой ответ", 2)
	vote.set_item_icon(0, thumbs_up)
	vote.set_item_icon(1, thumbs_down)
	vote.set_item_icon_max_width(0, 17)
	vote.set_item_icon_max_width(1, 17)
	vote.set_item_checked(0, score == 1)
	vote.set_item_checked(1, score == -1)
	vote.id_pressed.connect(func(choice: int):
		var target := positive if choice == 1 else negative if choice == 2 else null
		if is_instance_valid(target) and not target.disabled:
			target.pressed.emit()
	)
	var copy := Button.new()
	copy.name = "AssistantCopyAnswer"
	_configure_answer_tool(copy, preload("res://assets/ui/trenvoq_kit/icon_copy.svg"), "Скопировать ответ")
	feedback.add_child(copy)
	feedback.move_child(copy, 0)
	feedback.move_child(rating, 1)
	copy.disabled = source_text.strip_edges().is_empty()
	copy.pressed.connect(func(): DisplayServer.clipboard_set(source_text))
	var speak := Button.new()
	speak.name = "AssistantSpeakAnswer"
	_configure_answer_tool(speak, preload("res://assets/ui/icon_speaker.svg"), "Озвучить ответ")
	feedback.add_child(speak)
	feedback.move_child(speak, 2)
	var leading_inset := Control.new()
	leading_inset.name = "AssistantActionsLeadingInset"
	leading_inset.mouse_filter = Control.MOUSE_FILTER_IGNORE
	leading_inset.custom_minimum_size.x = 10.0
	feedback.add_child(leading_inset)
	feedback.move_child(leading_inset, 0)
	speak.disabled = copy.disabled
	speak.pressed.connect(func():
		if not AuroraVoice.say_explicit(source_text):
			_set_status("Голосовой модуль недоступен или занят.")
	)

func _configure_answer_tool(button: Button, icon: Texture2D, caption: String, width: float = 26.0) -> void:
	DesktopLayout.apply_frameless_icon(button, icon, Vector2(width, 28))
	button.add_theme_constant_override(&"icon_max_width", 25)
	button.tooltip_text = caption
	button.accessibility_name = caption
	button.focus_mode = Control.FOCUS_ALL
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("#d29eff")
	focus.set_border_width_all(1)
	focus.set_corner_radius_all(7)
	button.add_theme_stylebox_override(&"focus", focus)

func _style_desktop_message_action(button: Button, selected: bool) -> void:
	button.expand_icon = true
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_theme_constant_override(&"icon_max_width", 25)
	button.custom_minimum_size = Vector2(37, 32)
	button.clip_text = false
	button.focus_mode = Control.FOCUS_ALL
	for state in [&"normal", &"hover", &"pressed", &"disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color("#d29eff")
	focus.set_border_width_all(1)
	focus.set_corner_radius_all(7)
	button.add_theme_stylebox_override(&"focus", focus)
	button.add_theme_color_override(&"icon_normal_color", Color("#c787ff") if selected else Color.WHITE)
	button.add_theme_color_override(&"icon_hover_color", Color("#dfbaff"))
	button.add_theme_color_override(&"icon_pressed_color", Color("#ce94ff"))

func _add_desktop_forward_action(row: HBoxContainer, source_chat_id: String, source_text: String) -> MenuButton:
	var forward := MenuButton.new()
	forward.name = "ForwardAssistantMessage"
	forward.tooltip_text = "Переслать в черновик другого чата"
	forward.accessibility_name = forward.tooltip_text
	forward.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	forward.icon = MESSAGE_ACTION_FORWARD
	_style_desktop_message_action(forward, false)
	row.add_child(forward)
	var menu := forward.get_popup()
	menu.add_item("Нет другого чата")
	forward.about_to_popup.connect(func():
		menu.clear()
		if not _desktop_can_forward(source_chat_id):
			menu.add_item("Сначала завершите текущий запрос или черновик")
			menu.set_item_disabled(0, true)
			return
		for chat in chats.chats:
			if not chat is Dictionary:
				continue
			var id := str(chat.get("id", ""))
			if id.is_empty() or id == source_chat_id:
				continue
			var chat_title := str(chat.get("title", "Новый чат")).left(80)
			var folder := str(chat.get("folder", "")).strip_edges()
			var stamp := str(chat.get("updated_at", chat.get("created_at", ""))).replace("T", " ")
			# Number distinguishes even duplicate titles and timestamps in this menu; exact ID is metadata only.
			menu.add_item("%d. %s • %s • %s" % [menu.item_count + 1, chat_title, folder if not folder.is_empty() else "Без папки", stamp])
			menu.set_item_metadata(menu.item_count - 1, id)
			menu.set_item_tooltip(menu.item_count - 1, "Черновик для: " + chat_title + "\n" + source_text.left(180))
		if menu.item_count == 0:
			menu.add_item("Нет другого чата")
			menu.set_item_disabled(0, true)
	)
	menu.index_pressed.connect(func(index: int):
		if index < 0 or index >= menu.item_count or menu.is_item_disabled(index):
			return
		_stage_desktop_forward(source_chat_id, str(menu.get_item_metadata(index)), source_text)
	)
	return forward

func _input(event: InputEvent) -> void:
	if not _uses_violet_desktop():
		return
	if event is InputEventKey or event is InputEventMouse or event is InputEventScreenTouch:
		_last_desktop_activity_msec = Time.get_ticks_msec()
	if event is InputEventKey and event.pressed:
		_desktop_keyboard_navigation = true
		_queue_desktop_message_hover()
		if event.keycode in [KEY_ESCAPE, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END]:
			_hide_desktop_selection_action()
	elif event is InputEventMouse or event is InputEventScreenTouch:
		_desktop_keyboard_navigation = false
		var point: Vector2 = get_viewport().get_canvas_transform().affine_inverse() * event.position
		_update_desktop_message_hover(point)
		if event is InputEventMouseButton:
			_handle_desktop_selection_pointer(event, point)

func _handle_desktop_selection_pointer(event: InputEventMouseButton, point: Vector2) -> void:
	var over_action := (is_instance_valid(_desktop_selection_action) and _desktop_selection_action.visible
		and _desktop_selection_action.get_global_rect().has_point(point))
	if event.button_index == MOUSE_BUTTON_LEFT:
		if over_action:
			return # Keep native text focus/selection until the button commits.
		if event.pressed:
			_hide_desktop_selection_action()
			_desktop_selection_start = point
		elif _desktop_selection_start != Vector2.INF:
			var start := _desktop_selection_start
			_desktop_selection_start = Vector2.INF
			# TextEdit/RichTextLabel process this mouse release after _input.
			_show_desktop_selection_action.call_deferred(start, point, _desktop_selection_epoch)
	elif event.pressed and not over_action:
		_hide_desktop_selection_action()

func _show_desktop_selection_action(start: Vector2, point: Vector2, epoch: int) -> void:
	if epoch != _desktop_selection_epoch or chats == null or message_scroll == null or not message_scroll.is_visible_in_tree():
		return
	var label := get_viewport().gui_get_focus_owner() as RichTextLabel
	if label == null or label.name != &"MessageContent":
		return
	var card := label.get_parent()
	while card != null and card != message_list and not card.has_meta(&"author_is_user"):
		card = card.get_parent()
	if card == null or card == message_list or not message_list.is_ancestor_of(card) or card.get_meta(&"author_is_user", true):
		return
	var viewport_rect := message_scroll.get_global_rect()
	if not viewport_rect.has_point(start) or not label.get_global_rect().has_point(start):
		return
	var fragment := label.get_selected_text()
	if fragment.strip_edges().is_empty():
		return
	if not is_instance_valid(_desktop_selection_action):
		var theme: Theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
		var action := Button.new()
		action.name = "TrenvoqSelectionAddDraft"
		action.focus_mode = Control.FOCUS_NONE
		action.z_index = 4
		action.add_theme_font_size_override(&"font_size", 13)
		action.add_theme_stylebox_override(&"normal", theme.get_stylebox(&"panel", &"PopupMenu"))
		action.add_theme_stylebox_override(&"hover", theme.get_stylebox(&"hover", &"PopupMenu"))
		action.add_theme_stylebox_override(&"pressed", theme.get_stylebox(&"hover", &"PopupMenu"))
		action.add_theme_stylebox_override(&"disabled", theme.get_stylebox(&"panel", &"PopupMenu"))
		action.pressed.connect(_add_desktop_selection_to_draft)
		add_child(action)
		_desktop_selection_action = action
	var action := _desktop_selection_action
	var too_long := fragment.length() > MAX_REPLY_QUOTE
	action.text = "Выделите до %d символов" % MAX_REPLY_QUOTE if too_long else "Добавить в черновик"
	action.accessibility_name = action.text
	action.disabled = too_long
	action.size = action.get_combined_minimum_size()
	if action.size.x + 8.0 > viewport_rect.size.x or action.size.y + 8.0 > viewport_rect.size.y:
		action.hide()
		return
	var source_rect := label.get_global_rect()
	var y := source_rect.position.y - action.size.y - 5.0
	if y < viewport_rect.position.y + 4.0:
		y = source_rect.end.y + 5.0
	if y > viewport_rect.end.y - action.size.y - 4.0:
		y = point.y - action.size.y - 5.0
	action.global_position = Vector2(
		clampf(point.x - action.size.x * 0.5, viewport_rect.position.x + 4.0, viewport_rect.end.x - action.size.x - 4.0),
		clampf(y, viewport_rect.position.y + 4.0, viewport_rect.end.y - action.size.y - 4.0)
	)
	_desktop_selection_source = weakref(label)
	_desktop_selection_chat_id = chats.active_chat_id
	_desktop_selection_text = fragment
	action.show()

func _hide_desktop_selection_action() -> void:
	_desktop_selection_epoch += 1
	if is_instance_valid(_desktop_selection_action):
		_desktop_selection_action.hide()
	_desktop_selection_source = null
	_desktop_selection_chat_id = ""
	_desktop_selection_text = ""
	_desktop_selection_start = Vector2.INF

func _add_desktop_selection_to_draft() -> void:
	var label := _desktop_selection_source.get_ref() as RichTextLabel if _desktop_selection_source != null else null
	var fragment := _desktop_selection_text
	var valid := (label != null and message_list != null and message_list.is_ancestor_of(label)
		and chats != null and _desktop_selection_chat_id == chats.active_chat_id and label.get_selected_text() == fragment)
	_hide_desktop_selection_action()
	if valid and not fragment.is_empty() and fragment.length() <= MAX_REPLY_QUOTE:
		_set_desktop_reply(fragment)

func _queue_desktop_message_hover() -> void:
	call_deferred("_update_desktop_message_hover", get_global_mouse_position())

func _update_desktop_message_hover(pointer: Vector2) -> void:
	if message_list == null or message_scroll == null:
		return
	var in_chat := message_scroll.get_global_rect().has_point(pointer)
	for row in message_list.get_children():
		if row.is_queued_for_deletion() or not row.has_meta(&"desktop_pointer_actions"):
			continue
		var actions: Array = row.get_meta(&"desktop_pointer_actions")
		var card := row.get_node_or_null("MessageCard") as Control
		if card == null:
			continue
		var area := card.get_global_rect()
		var via_keyboard := false
		var menu_is_open := false
		for action in actions:
			area = area.merge(action.get_global_rect())
			via_keyboard = via_keyboard or (_desktop_keyboard_navigation and action.has_focus())
			if action is MenuButton:
				menu_is_open = action.get_popup().visible
		var user_tools := row.get_meta(&"desktop_user_tools") as Control if row.has_meta(&"desktop_user_tools") else null
		if is_instance_valid(user_tools):
			area = area.merge(user_tools.get_global_rect())
		var shown := (in_chat and area.has_point(pointer)) or via_keyboard or menu_is_open
		if is_instance_valid(user_tools):
			user_tools.modulate.a = 1.0 if shown else 0.0
		_set_desktop_pointer_actions(actions, shown)

func _set_desktop_pointer_actions(actions: Array, shown: bool) -> void:
	for action in actions:
		action.modulate.a = 1.0 if shown else 0.0
		# Keep keyboard focus possible and reserve the layout, but never let
		# an invisible button eat pointer events.
		action.mouse_filter = Control.MOUSE_FILTER_STOP if shown else Control.MOUSE_FILTER_IGNORE

# Automatic Windows restarts must not discard unsent chat state or interrupt
# operations that are still using the existing application instance.
func can_auto_apply_update() -> bool:
	if not is_node_ready() or input == null:
		return false
	if not chats.storage_error.is_empty() or not pending_feedback_context.is_empty():
		return false
	if is_instance_valid(_chat_edit_panel):
		return false
	for window in [feedback_dialog, security_review_dialog, file_dialog, _inline_folder_dialog]:
		if is_instance_valid(window) and window.visible:
			return false
	if not input.text.is_empty() or not pending_attachments.is_empty() or not _desktop_reply_quote.is_empty() or not _chat_drafts.is_empty():
		return false
	if request_busy or file_processing_busy or core_recovery_busy or feedback_review_busy:
		return false
	var work := get_node_or_null("WorkManager") as AuroraWorkManager
	var knowledge := get_node_or_null("KnowledgeBase") as KnowledgeBaseOverlay
	var improvement := get_node_or_null("SelfImprovementCenter") as SelfImprovementOverlay
	var computer := get_node_or_null("ComputerOverlay")
	var autonomy := get_node_or_null("AutonomousCoordinator") as AuroraAutonomousCoordinator
	var pipeline := get_node_or_null("CoreImprovementPipeline") as CoreImprovementPipeline
	var evolution := get_node_or_null("EvolutionRuntime") as AuroraEvolutionRuntime
	if (work != null and work.running) or (knowledge != null and knowledge.import_busy):
		return false
	var active_improver := get("improver") as SelfImprover
	if active_improver != null and bool(active_improver.mutation_status().get("active", false)):
		return false
	if (improvement != null and improvement.busy) or (computer != null and bool(computer.get("setup_busy"))):
		return false
	if (autonomy != null and (autonomy._cycle_running or autonomy._sync_active_count > 0 or autonomy.research._busy)) or (pipeline != null and pipeline._running):
		return false
	if evolution != null and (evolution.controller._cycle_running or evolution.community_learning._running):
		return false
	var voice := get_node_or_null("/root/AuroraVoice") as AuroraVoiceManager
	# A configured continuous mic mode alone is not a finite listening window.
	if voice != null and (voice.speech_queue.running or voice.wake._window_left > 0.0):
		return false
	return true

# Automatic restart requires quiet real interaction in addition to the
# existing strict data/work gate. A manual update click is not delayed by
# its own mouse input or an open harmless settings page.
func can_quiet_auto_apply_update() -> bool:
	if not can_auto_apply_update() or Time.get_ticks_msec() - _last_desktop_activity_msec < QUIET_UPDATE_IDLE_MSEC:
		return false
	for node_name in ["SettingsOverlay", "UpdateOverlay"]:
		var overlay := get_node_or_null(node_name)
		if overlay != null:
			var popup = overlay.get("popup")
			if is_instance_valid(popup) and popup.visible:
				return false
	return true

func _desktop_can_forward(source_chat_id: String) -> bool:
	return _uses_violet_desktop() and not request_busy and not file_processing_busy \
		and chats.active_chat_id == source_chat_id and input != null and input.text.is_empty() \
		and pending_attachments.is_empty() and _desktop_reply_quote.is_empty()

func _stage_desktop_forward(source_chat_id: String, destination: String, source_text: String) -> void:
	if not _desktop_can_forward(source_chat_id) or destination == source_chat_id or chats.get_chat(destination).is_empty():
		return
	if source_text.length() > MAX_REPLY_QUOTE:
		_set_chat_status("Ответ длиннее 4000 символов. Выделите нужный фрагмент для цитаты.", false, true)
		return
	# Do not overwrite a destination draft while forwarding.
	if not (_chat_drafts.get(destination, {}) as Dictionary).is_empty():
		_set_chat_status("В выбранном чате есть черновик. Пересылка отменена.")
		return
	_select_chat(destination, "")
	# Place the source in quote context, not into the user's task text. No auto-send.
	input.text = "Пересылаю ответ TRENVOQ AI."
	_set_desktop_reply(source_text)
	input.grab_focus()

func _activity_disclosure(node_name: String) -> Button:
	var arrow := Button.new()
	arrow.name = node_name
	arrow.flat = true
	arrow.custom_minimum_size = Vector2(18, 18)
	arrow.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for state in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		arrow.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	var glyph := _activity_text()
	glyph.name = "ActivityChevron"
	glyph.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	glyph.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.add_theme_font_size_override(&"font_size", 15)
	glyph.add_theme_color_override(&"font_color", Color("#e6d5f7"))
	arrow.add_child(glyph)
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return arrow

func _activity_text() -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override(&"font_size", 12)
	label.add_theme_color_override(&"font_color", Color("#d9cfe9"))
	return label

var _desktop_thinking_block: VBoxContainer

func _place_desktop_thinking() -> void:
	if not is_instance_valid(_desktop_thinking_block):
		return
	var current := message_list != null and not _desktop_thinking_timer.is_stopped() and chats.active_chat_id == _composer_activity_chat
	var parent: Node = message_list if current else self
	if _desktop_thinking_block.get_parent() != parent:
		_desktop_thinking_block.reparent(parent, false)
	_desktop_thinking_block.visible = current

func _install_desktop_thinking() -> void:
	_desktop_thinking_block = VBoxContainer.new()
	_desktop_thinking_block.name = "DesktopThinkingBlock"
	_desktop_thinking_block.add_theme_constant_override(&"separation", 0)
	add_child(_desktop_thinking_block)
	_desktop_thinking_block.hide()
	_desktop_thinking = Label.new()
	_desktop_thinking.name = "DesktopThinkingDots"
	_desktop_thinking.accessibility_name = "TRENVOQ AI готовит ответ"
	_desktop_thinking.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_desktop_thinking.add_theme_font_size_override(&"font_size", 19)
	_desktop_thinking.add_theme_color_override(&"font_color", Color("#c478ff"))
	var line_inset := MarginContainer.new()
	line_inset.add_theme_constant_override(&"margin_top", -4)
	_desktop_thinking_block.add_child(line_inset)
	var row := HBoxContainer.new()
	row.name = "DesktopThinkingLine"
	row.add_theme_constant_override(&"separation", 6)
	line_inset.add_child(row)
	_desktop_thinking.custom_minimum_size.x = 34.0
	row.add_child(_desktop_thinking)
	var activity := _activity_text()
	activity.name = "DesktopThinkingActivity"
	activity.autowrap_mode = TextServer.AUTOWRAP_OFF
	activity.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	activity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(activity)
	var arrow := _activity_disclosure("DesktopThinkingDisclosure")
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(arrow)
	var details := _activity_text()
	details.name = "DesktopThinkingDetails"
	var details_inset := MarginContainer.new()
	details_inset.add_theme_constant_override(&"margin_left", 40)
	details_inset.add_child(details)
	_desktop_thinking_block.add_child(details_inset)
	details_inset.hide()
	var pulse: Array[Tween] = []
	var stop_pulse := func():
		for active in pulse:
			active.kill()
		pulse.clear()
		activity.self_modulate = Color.WHITE
	var refresh := func():
		var has_steps := not _composer_activity_steps.is_empty()
		var next := "Ход работы"
		if activity.text != next or pulse.is_empty():
			stop_pulse.call()
			activity.text = next
			if not _desktop_thinking_timer.is_stopped():
				# Light breathing effect on the real status; text and layout stay put.
				activity.self_modulate = Color(1.0, 1.0, 1.0, 0.75)
				var animation := activity.create_tween().set_loops()
				animation.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
				animation.tween_property(activity, "self_modulate:a", 1.0, 0.42)
				animation.tween_property(activity, "self_modulate:a", 0.75, 0.7)
				pulse.append(animation)
		var activity_font := activity.get_theme_font(&"font")
		var activity_px := activity.get_theme_font_size(&"font_size")
		activity.custom_minimum_size.x = minf(290.0, ceilf(activity_font.get_string_size(activity.text, HORIZONTAL_ALIGNMENT_LEFT, -1, activity_px).x) + 2.0)
		activity.tooltip_text = ""
		arrow.visible = has_steps
		if has_steps:
			(arrow.get_node("ActivityChevron") as Label).text = "⌄" if details_inset.visible else "›"
			arrow.accessibility_name = "Свернуть ход работы" if details_inset.visible else "Раскрыть ход работы"
			details.text = "\n".join(_composer_activity_steps)
	var toggle_details := func():
		if _composer_activity_steps.is_empty():
			return
		details_inset.visible = not details_inset.visible
		refresh.call()
	arrow.pressed.connect(toggle_details)
	activity.mouse_filter = Control.MOUSE_FILTER_STOP
	activity.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			toggle_details.call()
			activity.accept_event()
	)
	composer_activity_changed.connect(refresh)
	_desktop_thinking.custom_minimum_size.y = ceilf(_desktop_thinking.get_theme_font(&"font").get_height(19))
	_desktop_thinking_timer = Timer.new()
	_desktop_thinking_timer.wait_time = 0.32
	add_child(_desktop_thinking_timer)
	_desktop_thinking_timer.timeout.connect(func():
		_desktop_thinking_phase = _desktop_thinking_phase % 3 + 1
		_desktop_thinking.text = "•".repeat(_desktop_thinking_phase)
	)
	ai_working_started.connect(func(_state: String):
		_desktop_thinking_phase = 1
		_desktop_thinking.text = "•"
		activity.text = ""
		details_inset.hide()
		_desktop_thinking_timer.start()
		refresh.call()
		_place_desktop_thinking()
		_desktop_thinking_block.modulate.a = 0.0
		line_inset.add_theme_constant_override(&"margin_top", -12)
		var enter := _desktop_thinking_block.create_tween().set_parallel(true)
		enter.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		enter.tween_property(_desktop_thinking_block, "modulate:a", 1.0, 0.18)
		enter.tween_method(func(gap: float): line_inset.add_theme_constant_override(&"margin_top", roundi(gap)), -12.0, -4.0, 0.18)
		call_deferred("_scroll_messages_to_bottom")
	)
	ai_working_finished.connect(func():
		_desktop_thinking_timer.stop()
		stop_pulse.call()
		_place_desktop_thinking()
	)

func _set_desktop_reply(text: String) -> void:
	if not _uses_violet_desktop() or input == null:
		return
	if text.length() > MAX_REPLY_QUOTE:
		_set_chat_status("Цитата длиннее 4000 символов. Выделите нужный фрагмент.", false, true)
		return
	var composer_row := find_child("InputRow", true, false) as HBoxContainer
	if composer_row == null or not composer_row.get_parent() is VBoxContainer:
		return
	if not is_instance_valid(_desktop_reply_preview):
		_desktop_reply_preview = HBoxContainer.new()
		_desktop_reply_preview.name = "DesktopReplyPreview"
		_desktop_reply_preview.add_theme_constant_override(&"separation", 6)
		var parent := composer_row.get_parent()
		parent.add_child(_desktop_reply_preview)
		parent.move_child(_desktop_reply_preview, composer_row.get_index())
		_desktop_reply_label = Label.new()
		_desktop_reply_label.name = "DesktopReplyQuote"
		_desktop_reply_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_desktop_reply_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_desktop_reply_label.add_theme_color_override(&"font_color", Color("#e0b7ff"))
		_desktop_reply_preview.add_child(_desktop_reply_label)
		var dismiss := Button.new()
		dismiss.name = "DesktopReplyDismiss"
		dismiss.text = "×"
		dismiss.tooltip_text = "Убрать цитату"
		dismiss.accessibility_name = dismiss.tooltip_text
		dismiss.pressed.connect(_clear_desktop_reply)
		_desktop_reply_preview.add_child(dismiss)

	_desktop_reply_quote = text
	_desktop_reply_chat_id = chats.active_chat_id
	var one_line := _desktop_reply_quote.replace("\r", " ").replace("\n", " ")
	_desktop_reply_label.text = "Ответ на: %s" % (one_line.left(180) + ("…" if one_line.length() > 180 else ""))
	_desktop_reply_label.tooltip_text = _desktop_reply_quote
	_desktop_reply_preview.show()
	input.grab_focus()

func _clear_desktop_reply() -> void:
	_desktop_reply_quote = ""
	_desktop_reply_chat_id = ""
	if is_instance_valid(_desktop_reply_preview):
		_desktop_reply_preview.hide()
		_desktop_reply_label.text = ""
		_desktop_reply_label.tooltip_text = ""

func _take_desktop_reply_context() -> String:
	# Called only by the explicit submit flow after its empty/busy checks.
	var result := _desktop_reply_quote if _desktop_reply_chat_id == chats.active_chat_id else ""
	_clear_desktop_reply()
	return result
