extends RefCounted

const WORDMARK: Texture2D = preload("res://assets/ui/trenvoq_desktop_wordmark.png")
const THEME: Theme = preload("res://ui/themes/TrenvoqDesktop.tres")
const SURFACE := &"ChatSurface"
const STYLED_CAPTION_GEOMETRY := &"trenvoq_styled_caption_geometry"

const KIT_UPDATE: Texture2D = preload("res://assets/ui/trenvoq_kit/sidebar_update_download.svg")
const KIT_ATTACHMENT: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_attachment.svg")
const KIT_LIVE_VOICE: Texture2D = preload("res://assets/ui/trenvoq_kit/voice_assistant.png")
const KIT_SEND: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_send.svg")
const COMPOSER_SINGLE_LINE := 30
const COMPOSER_MAX_EXTRA_LINES := 5
const COMPOSER_HINTS := [
	"Спроси что угодно",
	"Попроси помочь с текстом",
	"Разбери сложный вопрос",
	"Придумай что-нибудь новое",
]
const WORK_COMPOSER_HINTS := [
	"Опиши задачу",
	"Укажи нужный результат",
	"Что нужно изменить?",
	"Что нужно проверить?",
]
const COMPOSER_HINT_SECONDS := 5.0
const KIT_DROPDOWN: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_chevron_down.svg")
const KIT_PLUS: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_plus.png")
const KIT_GEAR: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_settings_clean.svg")
const KIT_PROFILE: Texture2D = preload("res://assets/ui/trenvoq_kit/icon_profile.png")
const DATE_DIVIDER: Texture2D = preload("res://assets/ui/trenvoq_kit/date_divider.svg")

const MIN_DESKTOP_WINDOW := Vector2i(560, 460)
const AUTO_COLLAPSE_WIDTH := 860.0
const SIDEBAR_PREFERENCE := &"trenvoq_sidebar_expanded"
const SIDEBAR_PEEK := &"trenvoq_sidebar_peek"
const SIDEBAR_RAIL_WIDTH := 36
const SIDEBAR_COLLAPSED_LANE_WIDTH := 42
const SIDEBAR_HEADER_GAP := 4
const SIDEBAR_COLLAPSE_ICON: Texture2D = preload("res://assets/ui/trenvoq_kit/sidebar_collapse.svg")
const SIDEBAR_SEARCH_ICON: Texture2D = preload("res://assets/ui/icon_search.svg")
const SIDEBAR_HISTORY_ICON: Texture2D = preload("res://assets/ui/trenvoq_kit/sidebar_history.svg")

# Accepted bytes when total is known; activity only for unmeasured stages.
class SidebarUpdateActivity extends Control:
	const LINE_HEIGHT := 3.0
	const SIDE_INSET := 6.0
	const CYCLE_SECONDS := 1.15
	var phase := 0.0
	var fraction := -1.0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size.y = LINE_HEIGHT
		accessibility_name = "Обновление выполняется"
		visibility_changed.connect(_refresh_animation)
		_refresh_animation()

	func set_update_progress(progress: Dictionary) -> void:
		var stage := str(progress.get("stage", "checking"))
		var total := int(progress.get("total", 0))
		var received := int(progress.get("received", 0))
		fraction = clampf(float(received) / float(total), 0.0, 1.0) if total > 0 and stage in ["downloading", "retrying"] else -1.0
		# Full bytes mean verification, not that installation has completed.
		if fraction >= 1.0 and stage == "downloading":
			fraction = -1.0
		match stage:
			"downloading": accessibility_name = "Загрузка обновления"
			"retrying": accessibility_name = "Ожидание повторной загрузки"
			"verifying": accessibility_name = "Проверка обновления"
			"waiting": accessibility_name = "Ожидание безопасного перезапуска"
			"applying": accessibility_name = "Установка обновления"
			_: accessibility_name = "Проверка наличия обновления"
		_refresh_animation()

	func _refresh_animation() -> void:
		set_process(is_visible_in_tree() and fraction < 0.0)
		phase = 0.0
		queue_redraw()

	func _process(delta: float) -> void:
		phase = fposmod(phase + delta / CYCLE_SECONDS, 1.0)
		queue_redraw()

	func _draw() -> void:
		var width := maxf(0.0, size.x - SIDE_INSET * 2.0)
		if fraction >= 0.0:
			if fraction > 0.0:
				draw_rect(Rect2(SIDE_INSET, 0.0, width * fraction, LINE_HEIGHT), Color("#C7FF2E"))
			return
		var pulse := width * 0.32
		var head := phase * (width + pulse)
		var left := clampf(head - pulse, 0.0, width)
		var right := clampf(head, 0.0, width)
		if right > left:
			draw_rect(Rect2(SIDE_INSET + left, 0.0, right - left, LINE_HEIGHT), Color("#C7FF2E"))


static func install(main: Control) -> HBoxContainer:
	var body := main.find_child("RootLayout", false, false) as HBoxContainer
	if body == null:
		return null
	_configure_desktop_window(main)
	var shell := PanelContainer.new()
	shell.name = "TrenvoqDesktopFrame"
	shell.set_theme(THEME)
	var border := StyleBoxFlat.new()
	border.draw_center = false
	border.border_color = Color("#8024e3")
	border.set_border_width_all(1)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		border.set_content_margin(side, 3)
	border.set_corner_radius_all(0)
	shell.add_theme_stylebox_override(&"panel", border)
	main.add_child(shell)
	shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var inset := MarginContainer.new()
	inset.name = "TrenvoqDesktopInset"
	for edge in ["left", "right", "top", "bottom"]:
		inset.add_theme_constant_override("margin_" + edge, 3)
	shell.add_child(inset)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override(&"separation", 0)
	inset.add_child(stack)
	var bar := PanelContainer.new()
	bar.name = "TrenvoqTitleBar"
	bar.custom_minimum_size.y = 42
	# The OS backing surface is rectangular. Rounded corners expose its dark
	# triangles outside the outline; keep both outer frame and joined title square.
	var title_surface := THEME.get_stylebox(&"header", SURFACE).duplicate() as StyleBoxFlat
	title_surface.set_corner_radius_all(0)
	title_surface.anti_aliasing = true
	bar.add_theme_stylebox_override(&"panel", title_surface)
	stack.add_child(bar)
	var bar_margin := MarginContainer.new()
	bar_margin.add_theme_constant_override(&"margin_left", 16)
	bar_margin.add_theme_constant_override(&"margin_right", 16)
	bar.add_child(bar_margin)
	var row := HBoxContainer.new()
	row.name = "TrenvoqTitleRow"
	row.add_theme_constant_override(&"separation", 12)
	bar_margin.add_child(row)

	var wordmark := TextureRect.new()
	wordmark.name = "TrenvoqWordmark"
	var framed := AtlasTexture.new()
	framed.atlas = WORDMARK
	# Keep the original file; fit the visible wordmark, not its transparent margins.
	framed.region = Rect2(56, 138, 1936, 412)
	wordmark.texture = framed
	wordmark.custom_minimum_size = Vector2(188, 40)
	wordmark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wordmark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	wordmark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	wordmark.tooltip_text = "TRENVOQ AI"
	wordmark.accessibility_name = "TRENVOQ AI"
	row.add_child(wordmark)

	body.reparent(stack, false)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var old_brand := main.find_child("BrandRow", true, false) as Control
	if old_brand != null:
		old_brand.hide()
	var old_header := main.find_child("HeaderPanel", true, false) as Control
	if old_header != null:
		old_header.hide()
	var status := main.find_child("MainStatus", true, false) as Label
	if status != null:
		status.reparent(row, false)
		status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		status.add_theme_font_size_override(&"font_size", 11)
		var compact_status := Label.new()
		compact_status.name = "TrenvoqCompactStatus"
		compact_status.clip_text = true
		compact_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		compact_status.add_theme_font_size_override(&"font_size", 11)
		compact_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		compact_status.mouse_filter = Control.MOUSE_FILTER_STOP
		compact_status.hide()
		stack.add_child(compact_status)
		stack.move_child(compact_status, bar.get_index() + 1)
	var sidebar := main.find_child("SidebarContent", true, false) as VBoxContainer
	if sidebar != null:
		sidebar.add_theme_constant_override(&"separation", 7)
		_add_account_entry(main, sidebar)
	var new_chat := main.find_child("NewChatButton", true, false) as Button
	if new_chat != null:
		new_chat.custom_minimum_size.y = 37
		new_chat.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		new_chat.clip_text = false
		style_compact_label(new_chat)
		new_chat.icon = KIT_PLUS
		new_chat.add_theme_constant_override(&"icon_max_width", 25)
		new_chat.text = "Новый чат"
		new_chat.accessibility_name = "Новый чат"
		new_chat.add_theme_font_size_override(&"font_size", 14)
	var search := main.find_child("ChatSearch", true, false) as LineEdit
	if search != null:
		_fit_sidebar_search(search)
	var history_heading := main.find_child("HistoryHeading", true, false) as Label
	if history_heading != null:
		history_heading.hide()
	var history := main.find_child("ChatList", true, false) as VBoxContainer
	if history != null:
		history.add_theme_constant_override(&"separation", 3)
	var messages := main.find_child("MessageList", true, false) as VBoxContainer
	if messages != null:
		messages.size_flags_vertical = Control.SIZE_EXPAND_FILL
		messages.alignment = BoxContainer.ALIGNMENT_END
		messages.add_theme_constant_override(&"separation", 10)

	_install_sidebar_toggle(main, body)
	_install_chat_scrollbar(main)
	_fit_composer(main)
	fit(main, main.get_viewport_rect().size)
	return row

# The actual scroll owner stays in the centered chat column. A non-Control
# overlay is ignored by MarginContainer's layout and follows the pane edge.
static func _install_chat_scrollbar(main: Control) -> void:
	var scroll := main.get("message_scroll") as ScrollContainer
	var margin := scroll.get_parent() as MarginContainer if scroll != null else null
	if margin == null or margin.has_meta(&"trenvoq_chat_scrollbar"):
		return
	var embedded := scroll.get_v_scroll_bar()
	# Keep the existing overflow width at all times. Hide only the embedded
	# control's presentation; the ScrollContainer still owns scrolling.
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	embedded.self_modulate.a = 0.0
	embedded.mouse_filter = Control.MOUSE_FILTER_IGNORE
	embedded.focus_mode = Control.FOCUS_NONE
	var rail := VScrollBar.new()
	rail.name = "TrenvoqChatScrollbar"
	rail.accessibility_name = "Прокрутка чата"
	rail.focus_mode = Control.FOCUS_CLICK
	rail.hide()
	var overlay := Node2D.new()
	overlay.name = "TrenvoqChatScrollOverlay"
	margin.add_child(overlay)
	overlay.add_child(rail)
	margin.set_meta(&"trenvoq_chat_scrollbar", rail)
	var fit_rail := func() -> void:
		var width := maxf(12.0, rail.get_combined_minimum_size().x)
		var top := margin.get_theme_constant(&"margin_top")
		var bottom := margin.get_theme_constant(&"margin_bottom")
		# Desktop frame and inset put this margin 6 px inside the client.
		rail.position = Vector2(margin.size.x + 4.0 - width, top)
		rail.size = Vector2(width, maxf(0.0, margin.size.y - top - bottom))
	margin.resized.connect(fit_rail)
	margin.theme_changed.connect(fit_rail)
	fit_rail.call()
	embedded.share(rail)
	var update_visibility := func() -> void:
		rail.visible = rail.max_value - rail.min_value > rail.page + 0.5
	embedded.changed.connect(update_visibility)
	update_visibility.call()


# Fit the ordinary borderless Windows startup client into its own monitor's
# usable work area (including negative secondary-monitor origins). If the
# monitor is smaller than the supported UI minimum, keep that minimum and
# anchor to the usable origin rather than inventing a smaller supported size.
static func fit_windowed_startup_rect(position: Vector2i, requested: Vector2i, minimum: Vector2i, usable: Rect2i) -> Rect2i:
	var fitted_size := requested.max(minimum)
	if not usable.has_area():
		return Rect2i(position, fitted_size)
	fitted_size = fitted_size.min(usable.size.max(minimum))
	var last_origin := usable.position + (usable.size - fitted_size).max(Vector2i.ZERO)
	return Rect2i(position.clamp(usable.position, last_origin), fitted_size)


static func _configure_desktop_window(main: Control) -> void:
	var window := main.get_window()
	if window != main.get_tree().root:
		return
	# Windows receives the custom frame at native window creation. Do not
	# bounce its frame style before Godot has settled its client geometry.
	if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
		window.borderless = false
	window.unresizable = false
	window.wrap_controls = false
	window.min_size = MIN_DESKTOP_WINDOW
	if window.mode == Window.MODE_WINDOWED:
		var constrained := Rect2i(window.position, window.size.max(window.min_size))
		var fit_position := false
		if OS.get_name() == "Windows" and DisplayServer.get_name() != "headless":
			var usable := DisplayServer.screen_get_usable_rect(window.current_screen)
			if usable.has_area():
				constrained = fit_windowed_startup_rect(window.position, window.size, window.min_size, usable)
				fit_position = true
		if constrained.size != window.size:
			window.size = constrained.size
		if fit_position and constrained.position != window.position:
			window.position = constrained.position
	# A fixed logical canvas scales the entire interface down rather than
	# reflowing it. Use the actual window extent, keeping menu zoom separate.
	if DisplayServer.get_name() != "headless":
		window.content_scale_size = Vector2i.ZERO


static func _install_sidebar_toggle(main: Control, body: HBoxContainer) -> void:
	var sidebar := body.get_node_or_null("Sidebar") as Control
	if sidebar == null:
		return
	var index := sidebar.get_index()
	var lane := Control.new()
	lane.name = "TrenvoqSidebarLane"
	lane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(lane)
	body.move_child(lane, index)
	sidebar.reparent(lane, false)
	sidebar.custom_minimum_size.x = 0
	sidebar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sidebar.offset_top = SIDEBAR_HEADER_GAP
	var margin := sidebar.get_node_or_null("SidebarMargin") as MarginContainer
	if margin != null:
		margin.add_theme_constant_override(&"margin_top", 32)
	var rail := _install_sidebar_rail(main, lane, sidebar)
	# This stays outside both states; the compact icon lines up with its rail.
	var toggle := Button.new()
	toggle.name = "DesktopSidebarToggle"
	toggle.focus_mode = Control.FOCUS_ALL
	apply_frameless_icon(toggle, SIDEBAR_COLLAPSE_ICON, Vector2(36, 24))
	toggle.position = Vector2(5, 12)
	toggle.size = Vector2(36, 24)
	lane.add_child(toggle)
	toggle.pressed.connect(func(): toggle_sidebar(main, sidebar))
	var update := func():
		rail.visible = not sidebar.visible
		toggle.position.x = 5.0 if sidebar.visible else (SIDEBAR_RAIL_WIDTH - toggle.size.x) * 0.5
		toggle.tooltip_text = "Свернуть боковую панель" if sidebar.visible else "Развернуть боковую панель"
		toggle.accessibility_name = toggle.tooltip_text
	sidebar.visibility_changed.connect(update)
	update.call()


static func _install_sidebar_rail(main: Control, lane: Control, sidebar: Control) -> PanelContainer:
	var rail := PanelContainer.new()
	rail.name = "TrenvoqSidebarIconRail"
	lane.add_child(rail)
	rail.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rail.offset_top = SIDEBAR_HEADER_GAP
	rail.offset_right = SIDEBAR_RAIL_WIDTH - SIDEBAR_COLLAPSED_LANE_WIDTH
	var surface := StyleBoxFlat.new()
	surface.bg_color = Color("#070415")
	surface.border_color = Color("#7940ac")
	surface.set_border_width_all(1)
	surface.set_corner_radius_all(13)
	surface.content_margin_left = 2
	surface.content_margin_right = 2
	surface.content_margin_top = 34
	surface.content_margin_bottom = 15
	rail.add_theme_stylebox_override(&"panel", surface)
	var tools := VBoxContainer.new()
	tools.add_theme_constant_override(&"separation", 6)
	rail.add_child(tools)
	# The supplied plus is offset inside its bitmap. Balance the transparent
	# padding in this rail only so its painted centre matches the other glyphs.
	var centered_plus := AtlasTexture.new()
	centered_plus.atlas = KIT_PLUS
	centered_plus.region = Rect2(Vector2.ZERO, KIT_PLUS.get_size())
	centered_plus.margin = Rect2(0, 0, 12, 0)
	var new_chat := _rail_button(tools, "SidebarIconNewChat", "Новый чат", centered_plus)
	var search := _rail_button(tools, "SidebarIconSearch", "Поиск по чатам", SIDEBAR_SEARCH_ICON)
	var history := _rail_button(tools, "SidebarIconHistory", "История чатов", SIDEBAR_HISTORY_ICON)
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tools.add_child(spacer)
	var profile := _rail_button(tools, "SidebarIconProfile", "Меню аккаунта", preload("res://assets/ui/caption/account-owner-clear.png"))
	var updater := _sidebar_updater(main)
	if updater != null:
		var update := _make_update_button(main, updater, "DesktopRailUpdateButton", Vector2(32, 34))
		tools.add_child(update)
		tools.move_child(update, profile.get_index())
		_add_sidebar_update_activity(tools)

	var mutation := _make_mutation_indicator(main, "DesktopRailMutationButton", Vector2(32, 34))
	tools.add_child(mutation)
	tools.move_child(mutation, profile.get_index())

	_bind_rail_button(new_chat, main.find_child("NewChatButton", true, false) as Button)
	var account_menu := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	if account_menu != null:
		profile.pressed.connect(func():
			var popup := account_menu.get_popup()
			popup.popup()
			_place_popup_above.call_deferred(popup, profile, true)
		)
	search.pressed.connect(func():
		if not sidebar.visible:
			toggle_sidebar(main, sidebar)
		var search_field := main.find_child("ChatSearch", true, false) as LineEdit
		if search_field != null:
			search_field.call_deferred("grab_focus")
	)
	history.pressed.connect(func():
		if not sidebar.visible:
			toggle_sidebar(main, sidebar)
		var first: Button = null
		for item in main.find_children("ChatSelectButton", "Button", true, false):
			if item.is_visible_in_tree() and not item.is_queued_for_deletion() and not item.get_parent().is_queued_for_deletion():
				first = item as Button
				break
		if first == null:
			for item in main.find_children("ChatFolderHeading", "Button", true, false):
				if item.is_visible_in_tree() and not item.is_queued_for_deletion():
					first = item as Button
					break
		if first == null:
			first = main.find_child("NewChatButton", true, false) as Button
		if first != null:
			first.call_deferred("grab_focus")
	)
	return rail


static func _rail_button(parent: VBoxContainer, stable_name: String, description: String, icon: Texture2D) -> Button:
	var button := Button.new()
	button.name = stable_name
	button.tooltip_text = description
	button.accessibility_name = description
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	apply_frameless_icon(button, icon, Vector2(32, 34))
	button.add_theme_constant_override(&"icon_max_width", 32)
	parent.add_child(button)
	return button


static func _bind_rail_button(shortcut: Button, actual: Button) -> void:
	if actual == null:
		shortcut.disabled = true
		return
	shortcut.pressed.connect(func():
		if not actual.disabled:
			actual.pressed.emit()
	)


static func _is_narrow(main: Control) -> bool:
	return main.get_viewport_rect().size.x < AUTO_COLLAPSE_WIDTH


static func toggle_sidebar(main: Control, sidebar: Control) -> void:
	if _is_narrow(main):
		# Narrow users may open an overlay temporarily for search/history.
		# This must not overwrite their wide-layout preference.
		main.set_meta(SIDEBAR_PEEK, not sidebar.visible)
	else:
		main.set_meta(SIDEBAR_PREFERENCE, not sidebar.visible)
	fit(main, main.get_viewport_rect().size)
	main.call_deferred("_on_viewport_resized")


static func _occupied_sidebar_width(main: Control, viewport_width: float) -> int:
	var sidebar := main.find_child("Sidebar", true, false) as Control
	if sidebar != null and sidebar.visible and viewport_width >= AUTO_COLLAPSE_WIDTH:
		return _sidebar_width(viewport_width)
	return SIDEBAR_COLLAPSED_LANE_WIDTH if main.find_child("TrenvoqSidebarLane", true, false) != null else 0


static func _fit_sidebar_visibility(main: Control, viewport: Vector2) -> void:
	var sidebar := main.find_child("Sidebar", true, false) as Control
	if sidebar == null:
		return
	var narrow := viewport.x < AUTO_COLLAPSE_WIDTH
	if not narrow:
		main.set_meta(SIDEBAR_PEEK, false)
	sidebar.visible = bool(main.get_meta(SIDEBAR_PEEK, false)) if narrow else bool(main.get_meta(SIDEBAR_PREFERENCE, true))
	# Keep the rest of the window in its compact layout when history is opened.
	sidebar.offset_right = 244 - SIDEBAR_COLLAPSED_LANE_WIDTH if narrow and sidebar.visible else 0
	sidebar.z_index = 2 if narrow and sidebar.visible else 0
	var toggle := main.find_child("DesktopSidebarToggle", true, false) as Control
	if toggle != null:
		toggle.z_index = 3 if narrow and sidebar.visible else 1


static func _fit_sidebar_search(search: LineEdit) -> void:
	var inner := search.get_parent() as HBoxContainer
	if inner == null:
		return
	var sidebar := inner.get_parent()
	var position := inner.get_index()
	var shell := PanelContainer.new()
	shell.name = "TrenvoqSidebarSearch"
	var frame := (THEME.get_stylebox(&"input", SURFACE) as StyleBoxFlat).duplicate() as StyleBoxFlat
	frame.set_corner_radius_all(11)
	frame.set_border_width_all(0)
	frame.set_content_margin(SIDE_LEFT, 8)
	frame.set_content_margin(SIDE_RIGHT, 7)
	frame.set_content_margin(SIDE_TOP, 1)
	frame.set_content_margin(SIDE_BOTTOM, 1)
	shell.add_theme_stylebox_override(&"panel", frame)
	sidebar.add_child(shell)
	sidebar.move_child(shell, position)
	inner.reparent(shell, false)
	inner.add_theme_constant_override(&"separation", 6)
	var glyph := inner.get_child(0) as Control
	if glyph != null:
		glyph.custom_minimum_size = Vector2(18, 18)
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	search.add_theme_font_size_override(&"font_size", 13)
	var font := search.get_theme_font(&"font")
	search.custom_minimum_size = Vector2(ceilf(font.get_string_size(search.placeholder_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x) + 9.0, 34)
	for state in [&"normal", &"focus", &"read_only"]:
		search.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	search.focus_entered.connect(func(): inner.modulate = Color("#eed9ff"))
	search.focus_exited.connect(func(): inner.modulate = Color.WHITE)

static func _add_account_entry(main: Control, sidebar: VBoxContainer) -> void:
	var settings := main.get_node_or_null("SettingsOverlay")
	var api := main.get_node_or_null("ApiSettings")
	var gear := sidebar.get_node_or_null("SettingsButton") as Button
	if settings == null or gear == null:
		return
	var account := Button.new()
	account.name = "DesktopAccountButton"
	account.text = "Аккаунт"
	account.icon = KIT_PROFILE
	account.add_theme_constant_override(&"icon_max_width", 25)
	account.accessibility_name = "Меню аккаунта"
	account.alignment = HORIZONTAL_ALIGNMENT_LEFT
	account.clip_text = true
	account.custom_minimum_size.y = 34
	account.add_theme_font_size_override(&"font_size", 14)
	var account_row := HBoxContainer.new()
	account_row.name = "DesktopAccountRow"
	account_row.add_theme_constant_override(&"separation", 4)
	var account_shell := PanelContainer.new()
	account_shell.name = "TrenvoqSidebarAccount"
	var frame := (THEME.get_stylebox(&"input", SURFACE) as StyleBoxFlat).duplicate() as StyleBoxFlat
	frame.set_corner_radius_all(11)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		frame.set_content_margin(side, 1)
	account_shell.add_theme_stylebox_override(&"panel", frame)
	var footer := HBoxContainer.new()
	footer.name = "TrenvoqSidebarFooter"
	footer.add_theme_constant_override(&"separation", 4)
	sidebar.add_child(footer)
	sidebar.move_child(footer, gear.get_index())
	gear.hide()
	account_shell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(account_shell)
	account_shell.add_child(account_row)
	account.flat = true
	account_row.add_child(account)
	account.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	style_compact_label(account)
	account.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var account_menu := MenuButton.new()
	account_menu.name = "DesktopAccountMenu"
	account_menu.accessibility_name = "Меню профиля"
	account_menu.tooltip_text = "Меню профиля"
	apply_frameless_icon(account_menu, KIT_DROPDOWN, Vector2(30, 36))
	account_row.add_child(account_menu)
	var popup := account_menu.get_popup()
	popup.theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
	popup.add_separator(account.text)
	popup.add_item("Профиль и память", 1)
	popup.add_icon_item(KIT_GEAR, "Настройки", 2)
	popup.set_item_icon_max_width(popup.get_item_index(2), 20)
	account.pressed.connect(account_menu.show_popup)
	popup.visibility_changed.connect(func():
		if popup.visible:
			_place_popup_above.call_deferred(popup, account_shell, true)
	)
	account_menu.get_popup().id_pressed.connect(func(id: int):
		if id == 1:
			settings.call("show_settings", "account")
		elif id == 2:
			settings.call("show_settings", "general")
	)

	if api != null and api.has_method("personal_state") and api.has_signal("personal_session_changed"):
		var update := func(state: Dictionary):
			var profile: Dictionary = state.get("account", {})
			var display_name := str(profile.get("display_name", "")).strip_edges()
			account.text = ("Аккаунт" if display_name.is_empty() else display_name)
			account.tooltip_text = account.text + " · Меню аккаунта"
			popup.set_item_text(0, account.text)
		update.call(api.call("personal_state"))
		api.connect("personal_session_changed", update)
	var updater := _sidebar_updater(main)
	var update_slot := Control.new()
	update_slot.name = "TrenvoqSidebarUpdateSlot"
	update_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	update_slot.custom_minimum_size = Vector2(40, 38)
	footer.add_child(update_slot)
	if updater != null:
		var update_button := _make_update_button(main, updater, "DesktopSidebarUpdateButton", Vector2(36, 36))
		update_slot.add_child(update_button)
		update_button.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 1)
		_add_sidebar_update_activity(sidebar, footer.get_index() + 1)
	var mutation := _make_mutation_indicator(main, "DesktopSidebarMutationButton", Vector2(36, 36))
	footer.add_child(mutation)
	footer.move_child(mutation, update_slot.get_index())

static func _make_mutation_indicator(main: Control, stable_name: String, footprint: Vector2) -> Button:
	var button := Button.new()
	button.name = stable_name
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	# Owner-selected interwoven core (#1), transparent raster in the
	# existing purple palette. Match the update icon's compact visible glyph.
	var glyph := SelfImprovementOverlay.player_icon(preload("res://assets/ui/trenvoq_kit/sidebar_mutation_core.png"))
	apply_frameless_icon(button, glyph, footprint, true)
	button.expand_icon = false
	button.add_theme_constant_override(&"icon_max_width", 18)
	button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	button.visible = false
	var sources: Array = []
	for source in [main.get("improver") as SelfImprover, main.get_node_or_null("CoreImprovementPipeline") as CoreImprovementPipeline]:
		if is_instance_valid(source): sources.append(source)
	button.accessibility_name = "Управление мутациями"
	var refresh := func(_state: Dictionary):
		if not is_instance_valid(button): return
		var active_count := 0
		for source in sources:
			if not is_instance_valid(source): continue
			var state: Dictionary = source.mutation_status()
			if bool(state.get("active", false)): active_count += 1
		button.visible = active_count > 0
		# A native tooltip can grow to the width of its text. Goal strings may
		# contain unbounded legacy JSON; the full formatted goal belongs only
		# in Settings. Keep the sidebar and collapsed rail hints short.
		button.tooltip_text = "Активных мутаций: %d\nОткрыть управление" % active_count
	button.tree_entered.connect(func():
		for source in sources:
			if is_instance_valid(source) and not source.mutation_control_changed.is_connected(refresh):
				source.mutation_control_changed.connect(refresh)
		refresh.call({})
	)
	button.tree_exiting.connect(func():
		for source in sources:
			if is_instance_valid(source) and source.mutation_control_changed.is_connected(refresh):
				source.mutation_control_changed.disconnect(refresh)
	)
	button.pressed.connect(func():
		var settings := main.get_node_or_null("SettingsOverlay")
		if settings != null and settings.has_method("show_mutations"):
			settings.call("show_mutations")
	)
	refresh.call({})
	return button

static func _add_sidebar_update_activity(parent: Control, index := -1) -> void:
	if OS.get_name() != "Windows":
		return
	var activity := SidebarUpdateActivity.new()
	activity.name = "TrenvoqSidebarUpdateActivity"
	activity.hide()
	parent.add_child(activity)
	if index >= 0:
		parent.move_child(activity, index)


static func _show_sidebar_update_activity(main: Control, active: bool) -> void:
	for indicator in main.find_children("TrenvoqSidebarUpdateActivity", "", true, false):
		(indicator as Control).visible = active


static func _sidebar_update_progress(main: Control, progress: Dictionary) -> void:
	for indicator in main.find_children("TrenvoqSidebarUpdateActivity", "", true, false):
		indicator.call("set_update_progress", progress)


static func _sidebar_updater(main: Control) -> Node:
	if OS.get_name() != "Windows" and not bool(ProjectSettings.get_setting("aurorafox/testing/desktop_preview", false)):
		return null
	return main.get_node_or_null("/root/AuroraUpdate")


static func _make_update_button(main: Control, updater: Node, stable_name: String, footprint: Vector2) -> Button:
	var button := Button.new()
	button.name = stable_name
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	apply_frameless_icon(button, KIT_UPDATE, footprint, true)
	button.add_theme_constant_override(&"icon_max_width", 32)
	var refresh := func():
		button.visible = bool(updater.call("has_sidebar_update_offer"))
		button.disabled = bool(updater.call("is_sidebar_update_busy"))
		if button.disabled:
			button.tooltip_text = "Загружаю и устанавливаю обновление"
		else:
			var info: Dictionary = updater.get("latest_info")
			var version := str(info.get("version", ""))
			button.tooltip_text = ("Скачать полный установщик %s" if info.get("manual_windows_release") == true else "Установить обновление %s и перезапустить") % version
		button.accessibility_name = button.tooltip_text
	var refresh_progress := func(progress: Dictionary):
		_sidebar_update_progress(main, progress)
		if str(progress.get("stage", "")) == "waiting":
			button.tooltip_text = "Ожидание безопасного перезапуска"
			button.accessibility_name = button.tooltip_text
	var refresh_busy := func(busy: bool):
		refresh.call()
		if busy:
			_show_sidebar_update_activity(main, true)
			if updater.has_method("get_sidebar_update_progress"):
				refresh_progress.call(updater.call("get_sidebar_update_progress"))
			main.call("_set_status", "Загружаю и проверяю обновление…")
		else:
			_show_sidebar_update_activity(main, false)
	button.pressed.connect(func():
		if bool(updater.call("is_sidebar_update_busy")):
			return
		# The updater owns the restart admission and temporary cooperative
		# background pause. A busy development cycle cannot reject the click
		# before the updater has acquired that fence.
		_show_sidebar_update_activity(main, true)
		var result: Dictionary = await updater.call("install_sidebar_update")
		if not is_instance_valid(main):
			return
		# During successful handoff the restarting application owns the lifetime.
		if not bool(result.get("applying", false)):
			_show_sidebar_update_activity(main, false)
		if not bool(result.get("ok", false)):
			main.call("_set_status", "Обновление не установлено: " + str(result.get("error", "")), false, true)
		elif not bool(result.get("applying", false)):
			if bool(result.get("manual_required", false)):
				main.call("_set_status", "Открыта страница ручной установки.", true)
			elif bool(result.get("cached", false)):
				main.call("_set_status", "Обновление загружено и проверено; установка ещё не началась.", true)
			else:
				main.call("_set_status", "Обновление подготовлено; перезапуск ещё не начался.", true)
	)
	refresh.call()
	# The desktop installs its containers by reparenting the sidebar. Wait
	# until that is done before subscribing to the long-lived autoload.
	var subscribe := func():
		if not is_instance_valid(button) or not button.is_inside_tree() or not is_instance_valid(updater):
			return
		updater.connect("update_offer_changed", refresh)
		updater.connect("sidebar_update_busy_changed", refresh_busy)
		if updater.has_signal("sidebar_update_progress_changed"):
			updater.connect("sidebar_update_progress_changed", refresh_progress)
		button.tree_exiting.connect(func():
			if is_instance_valid(updater):
				updater.disconnect("update_offer_changed", refresh)
				updater.disconnect("sidebar_update_busy_changed", refresh_busy)
				if updater.has_signal("sidebar_update_progress_changed"):
					updater.disconnect("sidebar_update_progress_changed", refresh_progress)
		, CONNECT_ONE_SHOT)
		refresh_busy.call(bool(updater.call("is_sidebar_update_busy")))
	subscribe.call_deferred()
	return button


static func put_status_last(row: HBoxContainer) -> void:
	var status := row.get_node_or_null("MainStatus")
	if status != null:
		row.move_child(status, row.get_child_count() - 1)

static func fit(main: Control, viewport: Vector2) -> void:
	_fit_sidebar_visibility(main, viewport)
	var lane := main.find_child("TrenvoqSidebarLane", true, false) as Control
	var side_width := _occupied_sidebar_width(main, viewport.x)
	var compact := lane != null and side_width == SIDEBAR_COLLAPSED_LANE_WIDTH
	if lane != null:
		lane.custom_minimum_size.x = side_width
	fit_composer_margins(main, viewport)
	var left_actions := main.find_child("TrenvoqComposerLeftActions", true, false) as HBoxContainer
	if left_actions != null:
		left_actions.add_theme_constant_override(&"separation", 0 if compact else 2)
	var right_actions := main.find_child("TrenvoqComposerRightActions", true, false) as HBoxContainer
	if right_actions != null:
		right_actions.add_theme_constant_override(&"separation", 1)
	var messages := main.find_child("MessagesMargin", true, false) as MarginContainer
	if messages != null:
		var pad := _conversation_column_pad(main, viewport.x, side_width)
		var insets := Vector2i(pad, pad)
		messages.add_theme_constant_override(&"margin_left", insets.x)
		messages.add_theme_constant_override(&"margin_right", insets.y)
		messages.add_theme_constant_override(&"margin_top", 8)
		messages.add_theme_constant_override(&"margin_bottom", 15)
	var welcome := main.find_child("WelcomeState", true, false) as Control
	if welcome != null:
		welcome.custom_minimum_size.y = minf(viewport.y * 0.46, 540.0)
	var subtitle := main.find_child("WelcomeSubtitle", true, false) as Label
	if subtitle != null:
		subtitle.custom_minimum_size.x = welcome_subtitle_width(main, viewport)
	var bar := main.find_child("TrenvoqTitleBar", true, false) as PanelContainer
	var styled := bar != null and bool(bar.get_meta(STYLED_CAPTION_GEOMETRY, false))
	if bar != null and not styled:
		bar.custom_minimum_size.y = clampi(roundi(viewport.y * 0.0531), 42, 52)
	var tiny := viewport.x < 600.0
	var wordmark := main.find_child("TrenvoqWordmark", true, false) as TextureRect
	if wordmark != null and not styled:
		wordmark.custom_minimum_size.x = 76 if tiny else 188
	var title_row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	if title_row != null:
		if not styled:
			title_row.add_theme_constant_override(&"separation", 3 if tiny else 12)
		var status := title_row.get_node_or_null("MainStatus") as Label
		if status != null:
			status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			status.visible = not tiny
	if styled:
		fit_styled_caption_geometry(bar, title_row, wordmark, viewport)
	sync_compact_status(main)

# A styled custom caption must use one logical-coordinate geometry policy,
# regardless of whether the window or the root viewport emitted resize first.
static func fit_styled_caption_geometry(bar: Control, row: HBoxContainer, mark: TextureRect, viewport: Vector2) -> void:
	if not is_instance_valid(bar) or not is_instance_valid(row) or not is_instance_valid(mark):
		return
	bar.custom_minimum_size.y = 34.0
	row.add_theme_constant_override(&"separation", 3)
	mark.custom_minimum_size = Vector2(92 if viewport.x < 600.0 else 112, 27)
	var gap := row.get_node_or_null("PreviewStatusTrailingGap") as Control
	if gap == null:
		return
	var status := row.get_node_or_null("MainStatus") as Label
	var blank := status == null or not status.visible
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL if blank else Control.SIZE_FILL
	gap.visible = blank or (status != null and status.visible and viewport.x > 600.0)
	gap.custom_minimum_size.x = 0.0 if blank else roundf(52.0 * clampf((viewport.x - 600.0) / 300.0, 0.0, 1.0))

static func sync_compact_status(main: Control) -> void:
	var status := main.find_child("MainStatus", true, false) as Label
	var compact := main.find_child("TrenvoqCompactStatus", true, false) as Label
	if status == null or compact == null:
		return
	compact.text = status.text
	compact.tooltip_text = status.tooltip_text if not status.tooltip_text.is_empty() else status.text
	compact.accessibility_name = compact.tooltip_text
	compact.add_theme_color_override(&"font_color", status.get_theme_color(&"font_color"))
	compact.visible = not status.visible and not status.text.is_empty()

static func fit_composer_margins(main: Control, viewport: Vector2) -> void:
	var side_width := _occupied_sidebar_width(main, viewport.x)
	var composer := main.find_child("ComposerMargin", true, false) as MarginContainer
	if composer != null:
		var main_width := viewport.x - _client_horizontal_inset(main) - side_width
		var welcome := composer.get_parent().name == &"WelcomeState"
		var pad := _conversation_column_pad(main, viewport.x, side_width)
		if welcome:
			pad = maxi(pad, roundi((main_width - 640.0) * 0.5))
		else:
			# The composer dock already insets the field 10 px on each side.
			pad = maxi(0, pad - 10)
		composer.add_theme_constant_override(&"margin_left", pad)
		composer.add_theme_constant_override(&"margin_right", pad)
		var work_folder := composer.find_child("WorkFolderOffset", true, false) as MarginContainer
		var docked_work_folder := not welcome and work_folder != null and work_folder.visible
		# Transfer the bottom spacing, without growing the dock or moving the transcript.
		composer.add_theme_constant_override(&"margin_bottom", 12 if welcome else (0 if docked_work_folder else 7))
		composer.add_theme_constant_override(&"margin_top", 13 if docked_work_folder else 6)
		var composer_surface := composer.get_node_or_null("ComposerPanel") as PanelContainer
		var inner := composer_surface.get_child(0) as MarginContainer if composer_surface != null and composer_surface.get_child_count() > 0 else null
		if inner != null:
			inner.add_theme_constant_override(&"margin_top", 16 if docked_work_folder else 8)
			inner.add_theme_constant_override(&"margin_bottom", 0 if docked_work_folder else 8)
		if work_folder != null:
			work_folder.add_theme_constant_override(&"margin_top", -5 if docked_work_folder else -3)
			work_folder.add_theme_constant_override(&"margin_bottom", 2 if docked_work_folder else 0)

static func welcome_subtitle_width(main: Control, viewport: Vector2) -> float:
	var room := viewport.x - _client_horizontal_inset(main) - _occupied_sidebar_width(main, viewport.x) - 60.0
	return maxf(0.0, minf(room, minf(560.0, viewport.x * 0.58)))


static func _sidebar_width(viewport_width: float) -> int:
	return clampi(roundi(viewport_width * 0.188) - 5, 176, 316)

# Match the 736 px reference column on wide screens without starving compact windows.
const CHAT_COLUMN_WIDTH := 736.0

static func _client_horizontal_inset(main: Control) -> float:
	var inset := main.find_child("TrenvoqDesktopInset", true, false) as MarginContainer
	return 12.0 if inset == null else 6.0 + inset.get_theme_constant(&"margin_left") + inset.get_theme_constant(&"margin_right")

static func _conversation_column_pad(main: Control, viewport_width: float, side_width: int) -> int:
	var available := viewport_width - _client_horizontal_inset(main) - side_width
	return maxi(8 if viewport_width < 600.0 else 12, roundi((available - CHAT_COLUMN_WIDTH) * 0.5))

static func message_bubble_budget(main: Control, viewport: Vector2) -> float:
	var side_width := _occupied_sidebar_width(main, viewport.x)
	return viewport.x - _client_horizontal_inset(main) - side_width - 2.0 * _conversation_column_pad(main, viewport.x, side_width)

static func message_card_room(main: Control, viewport: Vector2, card: PanelContainer) -> float:
	var available := viewport.x - _client_horizontal_inset(main) - _occupied_sidebar_width(main, viewport.x)
	var scroll := main.get("message_scroll") as ScrollContainer
	var margin := scroll.get_parent() as MarginContainer if scroll != null else null
	if margin != null:
		available -= margin.get_theme_constant("margin_left") + margin.get_theme_constant("margin_right")
	if scroll != null:
		available -= scroll.get_v_scroll_bar().get_combined_minimum_size().x + maxf(0, scroll.get_theme_constant("scrollbar_h_separation"))
	var row := card.get_parent() as HBoxContainer
	if row != null:
		for sibling in row.get_children():
			if sibling != card and sibling is Control and sibling.visible and not sibling.is_queued_for_deletion():
				available -= sibling.get_combined_minimum_size().x + row.get_theme_constant("separation")
	return maxf(0.0, floorf(available))

static func style_desktop_dialog(dialog: AcceptDialog) -> void:
	# User-approved near-black violet desktop style; content supplies its
	# own title so it never lives in an off-screen native caption strip.
	dialog.force_native = false
	dialog.borderless = true
	var local_theme := Theme.new()
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("#171024")
	panel.border_color = Color("#8961b4")
	panel.set_border_width_all(1)
	# Fill the full rectangular dialog surface; controls may remain rounded.
	panel.set_corner_radius_all(0)
	panel.set_content_margin_all(12.0)
	local_theme.set_stylebox(&"panel", &"AcceptDialog", panel)
	local_theme.set_constant(&"margin", &"AcceptDialog", 12)
	local_theme.set_constant(&"buttons_separation", &"AcceptDialog", 8)
	local_theme.set_color(&"font_color", &"Label", Color("#eee7f6"))
	local_theme.set_color(&"font_color", &"Button", Color("#eee7f6"))
	local_theme.set_color(&"font_hover_color", &"Button", Color.WHITE)
	local_theme.set_color(&"font_pressed_color", &"Button", Color.WHITE)
	local_theme.set_color(&"font_readonly_color", &"TextEdit", Color("#eee7f6"))
	local_theme.set_color(&"font_color", &"TextEdit", Color("#eee7f6"))
	var editor_panel := panel.duplicate() as StyleBoxFlat
	editor_panel.bg_color = Color("#21152e")
	editor_panel.set_corner_radius_all(7)
	editor_panel.set_content_margin_all(6)
	local_theme.set_stylebox(&"normal", &"TextEdit", editor_panel)
	local_theme.set_stylebox(&"read_only", &"TextEdit", editor_panel)
	var button_panel := editor_panel.duplicate() as StyleBoxFlat
	button_panel.bg_color = Color("#2d1b40")
	var button_hover := button_panel.duplicate() as StyleBoxFlat
	button_hover.bg_color = Color("#49305f")
	local_theme.set_stylebox(&"normal", &"Button", button_panel)
	local_theme.set_stylebox(&"hover", &"Button", button_hover)
	local_theme.set_stylebox(&"pressed", &"Button", button_hover)
	dialog.theme = local_theme

static func apply_kit_button(button: Button, icon: Texture2D, min_size: Vector2, primary := false) -> void:
	button.icon = icon
	button.expand_icon = true
	button.add_theme_constant_override(&"icon_max_width", int(min_size.x))
	button.custom_minimum_size = min_size
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		var shape := StyleBoxFlat.new()
		shape.draw_center = false
		shape.set_corner_radius_all(11)
		var accent: bool = state in [&"hover", &"pressed", &"focus"]
		shape.set_border_width_all(1 if accent else 0)
		shape.border_color = Color("#d29eff") if primary or state == &"focus" else Color("#7940ac")
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			shape.set_content_margin(side, 1)
		button.add_theme_stylebox_override(state, shape)

static func apply_frameless_icon(button: Button, icon: Texture2D, min_size: Vector2, accented := false) -> void:
	apply_kit_button(button, icon, min_size)
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	button.add_theme_color_override(&"icon_normal_color", Color("#e6bcff") if accented else Color.WHITE)
	button.add_theme_color_override(&"icon_hover_color", Color("#e2c8ff"))
	button.add_theme_color_override(&"icon_focus_color", Color("#ba72ff"))
	button.add_theme_color_override(&"icon_pressed_color", Color("#d797ff"))


static func style_compact_label(button: Button, selected := false) -> void:
	for state in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
		var shape := StyleBoxFlat.new()
		shape.set_corner_radius_all(9)
		shape.set_content_margin(SIDE_LEFT, 9.0)
		shape.set_content_margin(SIDE_RIGHT, 9.0)
		if state in [&"hover", &"focus", &"pressed"] or (selected and state == &"normal"):
			shape.bg_color = Color("#211031")
		else:
			shape.draw_center = false
		button.add_theme_stylebox_override(state, shape)


static func add_day_separator(list: VBoxContainer, message: Dictionary) -> void:
	var date := str(message.get("time", "")).left(10)
	var parts := date.split("-")
	if parts.size() != 3 or parts[0].length() != 4 or parts[1].length() != 2 or parts[2].length() != 2:
		return
	if not parts[0].is_valid_int() or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return
	if int(parts[1]) not in range(1, 13) or int(parts[2]) not in range(1, 32):
		return
	for i in range(list.get_child_count() - 1, -1, -1):
		var prior := list.get_child(i)
		if not prior.is_queued_for_deletion() and prior.has_meta(&"trenvoq_message_day"):
			if prior.get_meta(&"trenvoq_message_day") == date:
				return
			break

	var today := Time.get_date_string_from_system()
	var yesterday := Time.get_date_string_from_unix_time(Time.get_unix_time_from_datetime_string(today + "T00:00:00") - 86400)
	var caption := "%s.%s.%s" % [parts[2], parts[1], parts[0].right(2)]
	if date == today:
		caption = "Сегодня"
	elif date == yesterday:
		caption = "Вчера"
	var line := HBoxContainer.new()
	line.name = "TrenvoqDaySeparator"
	line.custom_minimum_size.y = 36
	line.set_meta(&"trenvoq_message_day", date)
	line.add_theme_constant_override(&"separation", 8)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list.add_child(line)
	_add_date_wing(line, Rect2(0, 0, 252, 48))
	var pill := PanelContainer.new()
	pill.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var surface := StyleBoxFlat.new()
	surface.bg_color = Color("#110923")
	surface.border_color = Color("#642792")
	surface.set_border_width_all(1)
	surface.set_corner_radius_all(11)
	pill.add_theme_stylebox_override(&"panel", surface)
	line.add_child(pill)
	var label := Label.new()
	label.name = "TrenvoqDayLabel"
	label.text = caption
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.custom_minimum_size = Vector2(85, 26)
	label.add_theme_font_size_override(&"font_size", 12)
	label.add_theme_color_override(&"font_color", Color("#e6d4fb"))
	pill.add_child(label)
	_add_date_wing(line, Rect2(388, 0, 252, 48))

static func _add_date_wing(row: HBoxContainer, region: Rect2) -> void:
	var atlas := AtlasTexture.new()
	atlas.atlas = DATE_DIVIDER
	atlas.region = region
	var wing := TextureRect.new()
	wing.texture = atlas
	wing.self_modulate.a = 0.42
	wing.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	wing.stretch_mode = TextureRect.STRETCH_SCALE
	wing.custom_minimum_size.y = 26
	wing.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	wing.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wing.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(wing)

static func _text_input_menu_index(menu: PopupMenu, editor_class: StringName, item: StringName) -> int:
	if not ClassDB.class_has_integer_constant(editor_class, item):
		return -1
	return menu.get_item_index(ClassDB.class_get_integer_constant(editor_class, item))


static func _label_text_input_menu(menu: PopupMenu, editor_class: StringName, labels: Dictionary) -> void:
	if menu == null:
		return
	menu.theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
	for item in labels:
		var index := _text_input_menu_index(menu, editor_class, item)
		if index >= 0:
			menu.set_item_text(index, labels[item])


static func _text_input_submenu(menu: PopupMenu, editor_class: StringName, item: StringName) -> PopupMenu:
	var index := _text_input_menu_index(menu, editor_class, item)
	return menu.get_item_submenu_node(index) if index >= 0 else null


static func style_text_input_context_menu(editor: Control) -> void:
	if not (editor is TextEdit or editor is LineEdit):
		return
	var menu := (editor as LineEdit).get_menu() if editor is LineEdit else (editor as TextEdit).get_menu()
	var editor_class: StringName = &"LineEdit" if editor is LineEdit else &"TextEdit"
	# Native menus can rebuild their entries when an edit field becomes read-only.
	# Style again on popup, without replacing action IDs, handlers or state.
	var apply_style := _style_text_input_menu.bind(menu, editor_class)
	if not menu.about_to_popup.is_connected(apply_style):
		menu.about_to_popup.connect(apply_style)
	apply_style.call()


static func _style_text_input_menu(menu: PopupMenu, editor_class: StringName) -> void:
	_label_text_input_menu(menu, editor_class, {
		&"MENU_EMOJI_AND_SYMBOL": "Эмодзи и символы",
		&"MENU_CUT": "Вырезать",
		&"MENU_COPY": "Копировать",
		&"MENU_PASTE": "Вставить",
		&"MENU_SELECT_ALL": "Выделить всё",
		&"MENU_CLEAR": "Очистить",
		&"MENU_UNDO": "Отменить",
		&"MENU_REDO": "Повторить",
		&"MENU_SUBMENU_TEXT_DIR": "Направление текста",
		&"MENU_DISPLAY_UCC": "Показывать управляющие символы",
		&"MENU_SUBMENU_INSERT_UCC": "Вставить управляющий символ",
	})
	var writing := _text_input_submenu(menu, editor_class, &"MENU_SUBMENU_TEXT_DIR")
	var controls := _text_input_submenu(menu, editor_class, &"MENU_SUBMENU_INSERT_UCC")
	_label_text_input_menu(writing, editor_class, {
		&"MENU_DIR_INHERITED": "Как в интерфейсе",
		&"MENU_DIR_AUTO": "Определять автоматически",
		&"MENU_DIR_LTR": "Слева направо",
		&"MENU_DIR_RTL": "Справа налево",
	})
	_label_text_input_menu(controls, editor_class, {
		&"MENU_INSERT_LRM": "Метка слева направо (LRM)",
		&"MENU_INSERT_RLM": "Метка справа налево (RLM)",
		&"MENU_INSERT_LRE": "Вложение слева направо (LRE)",
		&"MENU_INSERT_RLE": "Вложение справа налево (RLE)",
		&"MENU_INSERT_LRO": "Принудительно слева направо (LRO)",
		&"MENU_INSERT_RLO": "Принудительно справа налево (RLO)",
		&"MENU_INSERT_PDF": "Конец форматирования направления (PDF)",
		&"MENU_INSERT_ALM": "Метка арабского письма (ALM)",
		&"MENU_INSERT_LRI": "Изоляция слева направо (LRI)",
		&"MENU_INSERT_RLI": "Изоляция справа налево (RLI)",
		&"MENU_INSERT_FSI": "Изоляция по первому сильному знаку (FSI)",
		&"MENU_INSERT_PDI": "Конец изоляции направления (PDI)",
		&"MENU_INSERT_ZWJ": "Соединитель нулевой ширины (ZWJ)",
		&"MENU_INSERT_ZWNJ": "Разъединитель нулевой ширины (ZWNJ)",
		&"MENU_INSERT_WJ": "Соединитель слов (WJ)",
		&"MENU_INSERT_SHY": "Мягкий перенос (SHY)",
	})


static func _fit_composer(main: Control) -> void:
	var composer := main.find_child("ComposerPanel", true, false) as PanelContainer
	var row := main.find_child("InputRow", true, false) as HBoxContainer
	var entry := main.find_child("MessageInput", true, false) as TextEdit
	var attach := main.find_child("AttachButton", true, false) as Button
	var send := main.find_child("SendButton", true, false) as Button
	var dock := main.find_child("VoiceDock", true, false) as Control
	if composer == null or row == null or entry == null or attach == null or send == null or dock == null:
		return
	composer.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	entry.placeholder_text = ""
	entry.accessibility_name = "Текст сообщения"
	style_text_input_context_menu(entry)
	entry.custom_minimum_size.y = COMPOSER_SINGLE_LINE
	entry.add_theme_font_size_override(&"font_size", 13)
	apply_frameless_icon(attach, KIT_ATTACHMENT, Vector2(34, 30))
	attach.add_theme_constant_override(&"icon_max_width", 32)
	apply_frameless_icon(send, KIT_SEND, Vector2(32, 30), true)
	var send_glyph := AtlasTexture.new()
	send_glyph.atlas = KIT_SEND
	send_glyph.region = Rect2(13, 13, 38, 38)
	send.icon = send_glyph
	send.add_theme_constant_override(&"icon_max_width", 20) # Match adjacent visible glyph footprint, not the action hitbox.
	send.size_flags_vertical = Control.SIZE_SHRINK_END
	row.add_theme_constant_override(&"separation", 7)
	var field_frame := PanelContainer.new()
	field_frame.name = "TrenvoqComposerField"
	field_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field_frame.size_flags_vertical = Control.SIZE_SHRINK_END
	field_frame.add_theme_stylebox_override(&"panel", _composer_surface())
	row.add_child(field_frame)
	var content := HBoxContainer.new()
	content.add_theme_constant_override(&"separation", 6)
	field_frame.add_child(content)
	var left_actions := HBoxContainer.new()
	left_actions.name = "TrenvoqComposerLeftActions"
	left_actions.add_theme_constant_override(&"separation", 2)
	left_actions.size_flags_vertical = Control.SIZE_SHRINK_END
	content.add_child(left_actions)
	attach.reparent(left_actions, false)
	attach.hide() # Desktop uses the same file picker from the + menu.
	entry.reparent(content, false)
	var right_actions := HBoxContainer.new()
	right_actions.name = "TrenvoqComposerRightActions"
	right_actions.size_flags_vertical = Control.SIZE_SHRINK_END
	right_actions.add_theme_constant_override(&"separation", 1)
	content.add_child(right_actions)
	dock.reparent(right_actions, false)
	_install_composer_action(main, right_actions, entry, send)
	var text_inset := StyleBoxEmpty.new()
	text_inset.content_margin_top = 3.0
	entry.add_theme_stylebox_override(&"normal", text_inset)
	entry.add_theme_stylebox_override(&"focus", text_inset)
	entry.focus_entered.connect(func(): field_frame.add_theme_stylebox_override(&"panel", _composer_surface(true)))
	entry.focus_exited.connect(func(): field_frame.add_theme_stylebox_override(&"panel", _composer_surface()))
	var resize_input := func():
		var visual_lines := 0
		for i in range(entry.get_line_count()):
			visual_lines += 1 + entry.get_line_wrap_count(i)
		entry.custom_minimum_size.y = COMPOSER_SINGLE_LINE + mini(COMPOSER_MAX_EXTRA_LINES, maxi(0, visual_lines - 1)) * maxi(15, entry.get_line_height())
	entry.text_changed.connect(resize_input)
	if entry.has_signal(&"text_set"):
		entry.connect(&"text_set", resize_input)
	entry.resized.connect(resize_input, CONNECT_DEFERRED)
	attach.size_flags_vertical = Control.SIZE_SHRINK_END
	dock.size_flags_vertical = Control.SIZE_SHRINK_END
	var plus := MenuButton.new()
	plus.name = "ComposerMore"
	plus.icon = KIT_PLUS
	plus.add_theme_constant_override(&"icon_max_width", 28)
	plus.text = ""
	plus.flat = true
	plus.focus_mode = Control.FOCUS_ALL
	plus.accessibility_name = "Вложения и инструменты"
	plus.tooltip_text = "Вложения и инструменты"
	plus.size_flags_vertical = Control.SIZE_SHRINK_END
	apply_frameless_icon(plus, KIT_PLUS, Vector2(30, 30))
	var popup := plus.get_popup()
	popup.theme = preload("res://ui/themes/TrenvoqTitlePopup.tres")
	popup.add_icon_item(KIT_ATTACHMENT, "Прикрепить файл", 1)
	popup.set_item_icon_max_width(popup.get_item_index(1), 20)
	popup.add_item("Инструменты…", 3)
	popup.visibility_changed.connect(func():
		if popup.visible:
			_place_composer_menu_above.call_deferred(plus)
	)
	popup.id_pressed.connect(func(id: int):
		if id == 1:
			attach.pressed.emit()
		elif id == 3:
			_toggle_composer_tools(main, row)
	)
	left_actions.add_child(plus)
	_install_composer_hints(entry)
	var hint := main.find_child("ComposerHint", true, false) as Label
	if hint != null:
		entry.tooltip_text = hint.text
		hint.hide()


# The task catalogue belongs to the composer, not the global settings window.
# Inspect capabilities only: selecting this menu never executes or grants a tool.
static func _toggle_composer_tools(main: Control, row: HBoxContainer) -> void:
	var host := row.get_parent() as VBoxContainer
	if host == null:
		return
	var panel := host.get_node_or_null("ComposerToolsCatalog") as PanelContainer
	if panel != null:
		var was_visible := panel.visible
		host.remove_child(panel)
		panel.queue_free()
		if was_visible:
			return
	panel = PanelContainer.new()
	panel.name = "ComposerToolsCatalog"
	var shape := _composer_surface()
	shape.shadow_size = 0
	shape.set_corner_radius_all(10)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		shape.set_content_margin(side, 8)
	panel.add_theme_stylebox_override(&"panel", shape)
	host.add_child(panel)
	host.move_child(panel, row.get_index())
	var body := VBoxContainer.new()
	body.add_theme_constant_override(&"separation", 4)
	panel.add_child(body)
	var header := HBoxContainer.new()
	body.add_child(header)
	var title := Label.new()
	title.text = "Инструменты задачи"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := Button.new()
	close.name = "CloseComposerTools"
	close.text = "Закрыть"
	style_compact_label(close)
	header.add_child(close)
	close.pressed.connect(panel.hide)
	var chats := main.get("chats") as ChatStore
	var chat: Dictionary = chats.get_active_chat() if chats != null else {}
	var is_work := main.has_method("_inline_work_selected") and bool(main.call("_inline_work_selected", chat))
	panel.set_meta(&"tool_chat_id", str(chat.get("id", "")))
	panel.set_meta(&"tool_work_mode", is_work)
	if is_work:
		_add_tool_catalog_label(body, "В режиме «Работа» сейчас доступна подготовка текстового результата и сохранение в выбранную папку. Внешние инструменты не подключены.", "ToolScopeNotice")
		return
	var registry := main.get("tools") as ToolRegistry
	var entries: Array = registry.describe_tools() if registry != null else []
	if entries.is_empty():
		_add_tool_catalog_label(body, "Инструменты не подключены. Доступен обычный текстовый чат.", "ToolScopeNotice")
		return
	_add_tool_catalog_label(body, "Чат: зарегистрированные возможности. Разрешения и готовность проверяются при выполнении.", "ToolScopeNotice")
	var scroll := ScrollContainer.new()
	scroll.name = "ComposerToolsScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 112
	body.add_child(scroll)
	var list := VBoxContainer.new()
	list.name = "ComposerToolsRows"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for item: Dictionary in entries:
		var name := str(item.get("name", ""))
		var description := str(item.get("description", "")).replace("AuroraFox", "TRENVOQ AI")
		var availability := "Доступ проверяется при запуске"
		if name.begins_with("computer_") or name == "screen_snapshot":
			if OS.get_name() != "Windows":
				availability = "Недоступно на этой платформе"
			elif not ComputerClient.master_enabled_from(main) or not ComputerClient.computer_control_enabled():
				availability = "Управление компьютером выключено"
		var label := _add_tool_catalog_label(list, "%s — %s" % [description, availability])
		label.set_meta(&"registered_tool", name)


static func _add_tool_catalog_label(parent: Control, value: String, stable_name := "") -> Label:
	var label := Label.new()
	if not stable_name.is_empty():
		label.name = stable_name
	label.text = value
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override(&"font_size", 12)
	parent.add_child(label)
	return label


static func _place_composer_menu_above(button: MenuButton) -> void:
	if not is_instance_valid(button) or not button.is_inside_tree():
		return
	_place_popup_above(button.get_popup(), button)


static func _place_popup_above(popup: PopupMenu, button: Control, align_left: bool = false) -> void:
	if not is_instance_valid(popup) or not popup.visible or not is_instance_valid(button) or not button.is_visible_in_tree():
		return
	var target := popup.position
	if popup.is_embedded():
		if align_left:
			target.x = roundi(button.get_global_rect().position.x)
		var region := Rect2i(button.get_viewport().get_visible_rect())
		target.x = clampi(target.x, region.position.x, maxi(region.position.x, region.end.x - popup.size.x))
		target.y = maxi(region.position.y, roundi(button.get_global_rect().position.y) - popup.size.y - 5)
	else:
		var screen := DisplayServer.screen_get_usable_rect(popup.current_screen)
		if align_left:
			target.x = clampi(roundi(button.get_screen_transform().origin.x), screen.position.x, maxi(screen.position.x, screen.end.x - popup.size.x))
		target.y = maxi(screen.position.y, roundi(button.get_screen_transform().origin.y) - popup.size.y - 5)
	popup.position = target


static func _install_composer_action(main: Control, actions: HBoxContainer, entry: TextEdit, send: Button) -> void:
	var slot := Control.new()
	slot.name = "TrenvoqComposerAction"
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.custom_minimum_size = send.custom_minimum_size
	actions.add_child(slot)
	# Keep one physical Button / one accessibility identity throughout the state
	# transitions. Hiding sibling Buttons leaves stale actionable UIA nodes on Windows.
	send.reparent(slot, false)
	send.name = "ComposerActionButton"
	send.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	send.set_meta(&"composer_send_icon", send.icon)
	var submit := Callable(main, "_submit_current")
	if send.pressed.is_connected(submit):
		send.pressed.disconnect(submit)
	send.pressed.connect(func(): _dispatch_composer_action(main, entry, send))
	var refresh := func(): refresh_composer_action(main, entry, send)
	main.connect(&"composer_request_state", refresh)
	entry.text_changed.connect(refresh)
	entry.text_set.connect(refresh)
	refresh.call()


static func _composer_live_stop_state(main: Control) -> String:
	var overlay := main.get_node_or_null("VoiceOverlay")
	return str(overlay.call("desktop_live_stop_state")) if overlay != null and overlay.has_method("desktop_live_stop_state") else ""


static func _dispatch_composer_action(main: Control, entry: TextEdit, action: Button) -> void:
	# A single signal routes the current mode only. Refresh against live state
	# rather than retaining any dormant Send, Voice or Stop callbacks.
	var previous_mode := str(action.get_meta(&"composer_action_mode", ""))
	refresh_composer_action(main, entry, action)
	var mode := str(action.get_meta(&"composer_action_mode", ""))
	if action.disabled or mode != previous_mode:
		return
	var overlay := main.get_node_or_null("VoiceOverlay")
	match mode:
		"send":
			main.call("_submit_current")
		"voice":
			if overlay != null: overlay.call("toggle_live_voice")
		"stop":
			var state := _composer_live_stop_state(main)
			if not state.is_empty():
				if state != "pending" and overlay != null: overlay.call("toggle_live_voice")
			else:
				main.call("cancel_composer_request")


static func refresh_composer_action(main: Control, entry: TextEdit = null, action: Button = null) -> void:
	if action == null:
		action = main.find_child("ComposerActionButton", true, false) as Button
		if action == null:
			return
		entry = main.find_child("MessageInput", true, false) as TextEdit
	var files: Array = main.get("pending_attachments")
	var has_outgoing := not entry.text.is_empty() or not files.is_empty()
	if has_outgoing:
		var overlay := main.get_node_or_null("VoiceOverlay")
		if overlay != null and overlay.has_method("is_live_voice_active") and bool(overlay.call("is_live_voice_active")):
			overlay.call("stop_live_voice")
	# Voice termination owns the same Stop slot until capture shutdown is confirmed.
	# It does not implicitly cancel an answer; after acknowledgement a still-active
	# answer exposes its own Stop. Autonomous/background work is not a composer request.
	var live_state := _composer_live_stop_state(main)
	var pending := bool(main.call("composer_stop_pending"))
	var can_cancel := bool(main.call("can_cancel_composer_request"))
	var busy := bool(main.get("request_busy"))
	var show_stop := not live_state.is_empty() or busy or pending or can_cancel
	var mode := "stop" if show_stop else ("send" if has_outgoing else "voice")
	var caption := "Отправить" if mode == "send" else "Начать голосовой чат"
	var disabled := false
	if show_stop:
		if not live_state.is_empty():
			disabled = live_state == "pending"
			caption = "Останавливаю микрофон…" if live_state == "pending" else ("Повторить остановку микрофона" if live_state == "retry" else "Завершить голосовой чат")
		else:
			disabled = pending or not can_cancel
			caption = "Останавливаю…" if pending else ("Остановить ответ" if can_cancel else "Запрос выполняется; остановка недоступна")
	# Existing frameless style, exact slot and the already approved compact icons.
	if str(action.get_meta(&"composer_action_mode", "")) != mode:
		action.set_meta(&"composer_action_mode", mode)
		match mode:
			"send":
				action.icon = action.get_meta(&"composer_send_icon") as Texture2D
				action.add_theme_constant_override(&"icon_max_width", 20)
				action.add_theme_color_override(&"icon_normal_color", Color("#e6bcff"))
			"voice":
				action.icon = KIT_LIVE_VOICE
				action.add_theme_constant_override(&"icon_max_width", 32)
				action.add_theme_color_override(&"icon_normal_color", Color.WHITE)
			"stop":
				action.icon = preload("res://assets/ui/trenvoq_kit/icon_composer_stop.png")
				action.add_theme_constant_override(&"icon_max_width", 25)
				action.add_theme_color_override(&"icon_normal_color", Color.WHITE)
		action.modulate = Color.WHITE
	action.tooltip_text = caption
	action.accessibility_name = caption
	action.disabled = disabled


static func sync_composer_hint_mode(entry: TextEdit, is_work: bool) -> void:
	var timer := entry.get_node_or_null("TrenvoqComposerHintTimer") as Timer
	if timer == null:
		return
	if bool(timer.get_meta(&"work_mode", false)) != is_work:
		timer.set_meta(&"work_mode", is_work)
		timer.set_meta(&"hint_index", 0)
		timer.stop()
	_refresh_composer_hint(entry, timer)


static func _refresh_composer_hint(entry: TextEdit, timer: Timer) -> void:
	if not entry.text.is_empty() or not entry.is_visible_in_tree() or not entry.editable:
		entry.placeholder_text = ""
		timer.stop()
		return
	var is_work := bool(timer.get_meta(&"work_mode", false))
	var hints: Array = WORK_COMPOSER_HINTS if is_work else COMPOSER_HINTS
	var caption: String = hints[int(timer.get_meta(&"hint_index"))]
	var font := entry.get_theme_font(&"font")
	var style := entry.get_theme_stylebox(&"normal")
	var available := entry.size.x - style.get_margin(SIDE_LEFT) - style.get_margin(SIDE_RIGHT) - 14.0
	if entry.size.x > 0.0 and font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, entry.get_theme_font_size(&"font_size")).x > available:
		caption = "Задача…" if is_work else "Сообщение…"
		if font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, entry.get_theme_font_size(&"font_size")).x > available:
			caption = ""
		entry.placeholder_text = caption
		timer.stop()
		return
	entry.placeholder_text = caption
	if timer.is_stopped():
		timer.start()


static func _install_composer_hints(entry: TextEdit) -> void:
	entry.add_theme_color_override(&"font_placeholder_color", Color(0.86, 0.80, 0.94, 0.57))
	var timer := Timer.new()
	timer.name = "TrenvoqComposerHintTimer"
	timer.wait_time = COMPOSER_HINT_SECONDS
	timer.process_mode = Node.PROCESS_MODE_PAUSABLE
	entry.add_child(timer)
	timer.set_meta(&"hint_index", 0)
	var refresh := _refresh_composer_hint.bind(entry, timer)
	timer.timeout.connect(func():
		if entry.text.is_empty() and entry.is_visible_in_tree() and entry.editable:
			var hints: Array = WORK_COMPOSER_HINTS if bool(timer.get_meta(&"work_mode", false)) else COMPOSER_HINTS
			timer.set_meta(&"hint_index", (int(timer.get_meta(&"hint_index")) + 1) % hints.size())
		refresh.call()
	)
	entry.text_changed.connect(refresh)
	entry.text_set.connect(refresh)
	entry.visibility_changed.connect(refresh)
	entry.resized.connect(refresh, CONNECT_DEFERRED)
	refresh.call()


static func _composer_surface(focused := false) -> StyleBoxFlat:
	# The owner sprite is retained as a reference. A painted border avoids
	# compressing its glow into a sliver at the new one-line height.
	var box := StyleBoxFlat.new()
	box.bg_color = Color("#130824")
	box.border_color = Color("#b958fa") if focused else Color("#7940ac")
	box.set_border_width_all(1)
	box.set_corner_radius_all(15)
	box.shadow_color = Color(0.52, 0.12, 0.98, 0.30 if focused else 0.17)
	box.shadow_size = 5
	box.content_margin_left = 4.0
	box.content_margin_right = 14.0
	box.content_margin_top = 1.0
	box.content_margin_bottom = 1.0
	return box
