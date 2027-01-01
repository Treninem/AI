class_name AuroraDesktopVisualTheme
extends Node

const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
const DESKTOP_THEME: Theme = preload("res://ui/themes/AuroraFoxTheme.tres")
const BUTTON_STYLE_STATES := [&"normal", &"hover", &"pressed", &"focus", &"disabled"]
const BUTTON_COLOR_STATES := [&"font_color", &"font_hover_color"]

const FINAL_BACKGROUND: Texture2D = preload("res://assets/ui/aurora_background_final.svg")

const SIDEBAR_WIDE := 286.0
const SIDEBAR_COMPACT := 228.0

var _root: Control
var _last_size := Vector2.ZERO

func _mobile_preview() -> bool:
	return bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))

func _ready() -> void:
	_root = get_parent() as Control
	if _root == null:
		return
	if not get_viewport().size_changed.is_connected(_apply_responsive_layout):
		get_viewport().size_changed.connect(_apply_responsive_layout)
	call_deferred("_apply_after_build")

func _apply_after_build() -> void:
	for _i in range(5):
		await get_tree().process_frame
	if OS.get_name() != "Android":
		_replace_background(_root)
	_remove_temporary_avatar_art(_root)
	_remove_redundant_quick_controls()
	_repair_knowledge_popup()
	await get_tree().process_frame
	_apply_safe_button_styles(_root)
	_apply_popup_styles(_root)
	_apply_responsive_layout()

func _replace_background(node: Node) -> void:
	for child in node.get_children():
		if child is TextureRect:
			var rect := child as TextureRect
			if rect.texture != null and rect.texture.resource_path.ends_with("aurora_background.svg"):
				rect.texture = FINAL_BACKGROUND
				rect.modulate = Color(1, 1, 1, 0.96)
		_replace_background(child)

func _remove_temporary_avatar_art(node: Node) -> void:
	var avatar_slot := _root.find_child("AvatarSlot", true, false) as Control
	if avatar_slot != null:
		avatar_slot.visible = false
		avatar_slot.custom_minimum_size = Vector2.ZERO
	_remove_temporary_avatar_descendants(node)

func _remove_temporary_avatar_descendants(node: Node) -> void:
	for child in node.get_children():
		if child is TextureRect:
			var rect := child as TextureRect
			if rect.texture != null and rect.texture.resource_path.ends_with("fox_logo.svg"):
				rect.visible = false
				rect.custom_minimum_size = Vector2.ZERO
				rect.queue_free()
				continue
		_remove_temporary_avatar_descendants(child)

func _remove_redundant_quick_controls() -> void:
	for node_name in ["VoiceSpeakButton", "VoiceSettingsButton", "KnowledgeBaseButton", "ComputerAgentButton", "UpdateStatusButton"]:
		var control := _root.find_child(node_name, true, false) as Control
		if control != null:
			control.visible = false
			control.queue_free()
	var header_actions := _root.find_child("MainHeaderActions", true, false) as HBoxContainer
	if header_actions != null:
		var has_visible := false
		for child in header_actions.get_children():
			if child is Control and child.visible and not child.is_queued_for_deletion():
				has_visible = true
				break
		header_actions.visible = has_visible

func _find_button_by_text(node: Node, text: String) -> Button:
	if node is Button and str((node as Button).text) == text:
		return node as Button
	for child in node.get_children():
		var found := _find_button_by_text(child, text)
		if found != null:
			return found
	return null

func _repair_knowledge_popup() -> void:
	# The original Knowledge popup put its only close action below an expanding
	# source list. On a tall/narrow embedded mobile window the action could end up
	# outside the visible portion. Promote it into the title row without touching
	# Knowledge import/runtime logic.
	var popup := _root.find_child("KnowledgeBasePopup", true, false) as PopupPanel
	if popup == null or popup.find_child("KnowledgeHeader", true, false) != null:
		return
	var title := popup.find_child("KnowledgeHeading", true, false) as Label
	var close := _find_button_by_text(popup, "Закрыть")
	if title == null or close == null:
		return
	var box := title.get_parent() as VBoxContainer
	if box == null or close.get_parent() != box:
		return
	var title_index := title.get_index()
	var header := HBoxContainer.new()
	header.name = "KnowledgeHeader"
	header.add_theme_constant_override("separation", 12)
	box.add_child(header)
	box.move_child(header, title_index)
	box.remove_child(title)
	header.add_child(title)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.remove_child(close)
	header.add_child(close)
	close.name = "KnowledgeCloseButton"
	close.text = "Готово"
	close.custom_minimum_size = Vector2(96, 42)
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	close.clip_text = false

func _button_label_width(button: Button) -> float:
	if button.text.is_empty():
		return 0.0
	var font := button.get_theme_font("font")
	var font_size := button.get_theme_font_size("font_size")
	if font == null or font_size <= 0:
		return float(button.text.length()) * 8.0 + 28.0
	var text_size := font.get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size)
	var icon_extra := 0.0
	if button.icon != null:
		icon_extra = float(button.icon.get_width()) + 8.0
	return ceilf(text_size.x + icon_extra + 30.0)

func _preserve_flow_button_label(button: Button) -> void:
	# Clipped buttons do not contribute their label to Button minimum width.
	# Inside HFlowContainer that can collapse a text action into an empty pill.
	button.clip_text = false
	button.custom_minimum_size.x = maxf(button.custom_minimum_size.x, _button_label_width(button))
	button.custom_minimum_size.y = maxf(button.custom_minimum_size.y, 40.0)
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN

func _apply_safe_button_styles(node: Node) -> void:
	# Production chat owns its desktop palette, including buttons rebuilt for
	# a newly selected chat. Leave theme normalization for other surfaces.
	if node.name in [&"RootLayout", &"TrenvoqTitleBar"] and OS.get_name() != "Android" and not _mobile_preview():
		return
	for child in node.get_children():
		if child is Button:
			var button := child as Button
			if _is_inside_settings(button) and (button is CheckButton or (OS.get_name() != "Android" and not _mobile_preview())):
				# Keep Settings' own focus, labels and selected navigation intact.
				_apply_safe_button_styles(child)
				continue
			if button.name == &"ApiStatusRefresh" or button.has_meta(&"trenvoq_player_control") or button.has_meta(&"settings_action_label"):
				# This icon has its own compact style and an accessibility label.
				_apply_safe_button_styles(child)
				continue
			for state in BUTTON_STYLE_STATES:
				button.add_theme_stylebox_override(state, DESKTOP_THEME.get_stylebox(state, &"Button"))
			for state in BUTTON_COLOR_STATES:
				button.add_theme_color_override(state, DESKTOP_THEME.get_color(state, &"Button"))
			if button.get_parent() is HFlowContainer or (button.get_parent() is HBoxContainer and button.has_meta(&"api_action_label")):
				_preserve_flow_button_label(button)
			elif button.name in ["WorkNewProjectButton", "WorkCloseButton"]:
				# Header actions shrink to their text width; clipping erases that
				# minimum and turns these actions into empty pills.
				_preserve_flow_button_label(button)
			elif button.name == "KnowledgeCloseButton":
				button.clip_text = false
			else:
				# Fixed/expanding rows may intentionally clip long chat titles.
				button.clip_text = true
		_apply_safe_button_styles(child)

func _is_inside_settings(node: Node) -> bool:
	var ancestor := node.get_parent()
	while ancestor != null:
		if ancestor.name == &"SettingsPopup":
			return true
		ancestor = ancestor.get_parent()
	return false

func _apply_popup_styles(node: Node) -> void:
	for child in node.get_children():
		if child is PopupPanel:
			(child as PopupPanel).add_theme_stylebox_override(&"panel", DESKTOP_THEME.get_stylebox(&"panel", &"PopupPanel"))
		elif child is Panel and child.is_in_group("desktop_popup_background"):
			var preset := DESKTOP_THEME.get_stylebox(&"panel", &"PopupPanel")
			var window := child.get_parent() as Window
			if window != null and not window is PopupPanel and window.borderless and preset is StyleBoxFlat:
				preset = PersistentDialog.window_background_style(preset as StyleBoxFlat)
			(child as Panel).add_theme_stylebox_override(&"panel", preset)
		_apply_popup_styles(child)

func _apply_responsive_layout() -> void:
	if _root == null:
		return
	var viewport := get_viewport().get_visible_rect().size
	if viewport.is_equal_approx(_last_size):
		return
	_last_size = viewport
	var compact := viewport.x < 1180.0
	var desktop_layout := OS.get_name() != "Android" and not _mobile_preview() \
		and _root.find_child("TrenvoqTitleBar", true, false) == null

	var sidebar := _root.find_child("Sidebar", true, false) as Control
	if sidebar != null and desktop_layout:
		sidebar.custom_minimum_size.x = SIDEBAR_COMPACT if compact else SIDEBAR_WIDE

	var header_margin := _root.find_child("HeaderMargin", true, false) as MarginContainer
	if header_margin != null and desktop_layout:
		header_margin.add_theme_constant_override("margin_left", 14 if compact else 24)
		header_margin.add_theme_constant_override("margin_right", 14 if compact else 20)

	var main_panel := _root.find_child("MainPanel", true, false) as Control
	if main_panel != null:
		main_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var composer := _root.find_child("ComposerMargin", true, false) as MarginContainer
	if composer != null and desktop_layout:
		composer.add_theme_constant_override("margin_left", 18 if compact else 34)
		composer.add_theme_constant_override("margin_right", 18 if compact else 34)
		composer.add_theme_constant_override("margin_bottom", 12 if compact else 22)

	var messages := _root.find_child("MessagesMargin", true, false) as MarginContainer
	if messages != null and desktop_layout:
		messages.add_theme_constant_override("margin_left", 22 if compact else 42)
		messages.add_theme_constant_override("margin_right", 22 if compact else 42)

	var message_scroll := _root.find_child("MessageScroll", true, false) as ScrollContainer
	if message_scroll != null:
		message_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL

	_fit_popups(_root, viewport)

func _fit_popups(node: Node, viewport: Vector2) -> void:
	var max_width := maxi(360, int(viewport.x - 40.0))
	var max_height := maxi(420, int(viewport.y - 40.0))
	for child in node.get_children():
		if child is PopupPanel:
			var popup := child as PopupPanel
			var current := popup.size
			if current.x > 0 and current.y > 0:
				popup.size = Vector2i(mini(current.x, max_width), mini(current.y, max_height))
		_fit_popups(child, viewport)
