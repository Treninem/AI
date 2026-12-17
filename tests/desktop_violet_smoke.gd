extends SceneTree

const THEME: Theme = preload("res://ui/themes/TrenvoqDesktop.tres")
const SURFACE := &"ChatSurface"

func _init() -> void:
	call_deferred("_run")

func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
	return condition

func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.content_scale_size = Vector2i(1280, 800)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	for _frame in range(10):
		await process_frame
	var canvas := main.find_child("ChatCanvas", true, false) as ColorRect
	var backdrop := main.find_child("TrenvoqDesktopBackground", true, false) as TextureRect
	var background := main.find_child("OwnerBackground", true, false) as TextureRect
	var composer := main.find_child("ComposerPanel", true, false) as PanelContainer
	var field := main.find_child("MessageInput", true, false) as TextEdit
	var send := main.find_child("SendButton", true, false) as Button
	var gear := main.find_child("SettingsButton", true, false) as Button
	var passed := _require(canvas != null and canvas.color.is_equal_approx(THEME.get_color(&"canvas", SURFACE)),
		"Desktop canvas must use the editable near-black palette")
	passed = _require(backdrop != null and backdrop.is_visible_in_tree() and backdrop.texture != null
		and backdrop.texture.resource_path == "res://assets/ui/trenvoq_desktop_background.png"
		and backdrop.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"Desktop must render the owner's original backdrop without intercepting interaction") and passed
	var sidebar_art := main.find_child("TrenvoqDesktopSidebar", true, false) as TextureRect
	passed = _require(sidebar_art != null and sidebar_art.texture != null and sidebar_art.get_index() == 0
		and sidebar_art.texture.resource_path == "res://assets/ui/trenvoq_desktop_sidebar.png"
		and sidebar_art.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"Sidebar art must stay behind interactive chat controls") and passed
	passed = _require(background != null and not background.visible and background.texture is AtlasTexture,
		"Desktop must hide, not remove, the original illustrated background") and passed
	passed = _require(composer != null and composer.get_theme_stylebox(&"panel") == THEME.get_stylebox(&"composer", SURFACE)
		and field != null and field.get_theme_stylebox(&"focus") == THEME.get_stylebox(&"input_focus", SURFACE),
		"Composer must use violet resource and preserve focus styling") and passed
	passed = _require(send != null and send.get_theme_stylebox(&"normal") == THEME.get_stylebox(&"normal", &"PrimaryButton")
		and not send.pressed.get_connections().is_empty(),
		"Send action must be branded and remain connected") and passed
	passed = _require(gear != null and gear.text.is_empty() and gear.icon != null
		and gear.accessibility_name == "Настройки" and not gear.pressed.get_connections().is_empty(),
		"Icon-only Settings must retain accessibility and the real handler") and passed
	var launcher := main.find_child("EvolutionLauncher", true, false) as Button
	passed = _require(launcher != null and gear != null and launcher.get_parent() == gear.get_parent()
		and not launcher.pressed.get_connections().is_empty(),
		"Evolution launcher must remain accessible without overlaying the composer") and passed
	var first_category := main.find_child("SettingsNav_general", true, false) as Button
	var second_category := main.find_child("SettingsNav_voice", true, false) as Button
	passed = _require(first_category != null and second_category != null
		and first_category.get_theme_color(&"font_color") != second_category.get_theme_color(&"font_color"),
		"Selected Settings category must keep its own visible state") and passed
	for role in ["user", "assistant"]:
		main.call("_add_message_card", {"role": role, "content": "Проверка оформления"})
		var cards := main.find_children("MessageCard", "PanelContainer", true, false)
		var card := cards.back() as PanelContainer if not cards.is_empty() else null
		var key := &"user_message" if role == "user" else &"assistant_message"
		passed = _require(card != null and card.get_theme_stylebox(&"panel") == THEME.get_stylebox(key, SURFACE),
			"Dynamically added %s message must use its desktop style" % role) and passed

	main.queue_free()
	await process_frame
	if passed:
		print("TRENVOQ_DESKTOP_VIOLET_SMOKE_OK")
	quit(0 if passed else 1)
