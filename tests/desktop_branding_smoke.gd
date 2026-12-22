extends SceneTree

const BRAND := "TRENVOQ AI"

func _init() -> void:
	call_deferred("_run")

func _require(condition: bool, failure: String) -> bool:
	if not condition:
		push_error(failure)
	return condition

func _run() -> void:
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.content_scale_size = Vector2i(960, 640)
	var existing_user_dir := OS.get_user_data_dir()
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	for _frame in range(10):
		await process_frame
	var passed := _require(root.title == BRAND, "Main window still has the old product name")
	var brand := main.find_child("TrenvoqWordmark", true, false) as TextureRect
	var composer := main.find_child("MessageInput", true, false) as TextEdit
	var settings := main.find_child("SettingsPopup", true, false) as Window
	var version := main.find_child("SettingsProductVersion", true, false) as Label
	var knowledge := main.find_child("KnowledgeHeading", true, false) as Label
	passed = _require(brand != null and brand.accessibility_name == BRAND and brand.is_visible_in_tree()
		and brand.texture is AtlasTexture and brand.texture.atlas.resource_path.ends_with("trenvoq_desktop_wordmark.png"),
		"Owner wordmark is missing from compact desktop title bar") and passed
	passed = _require(composer != null and not composer.placeholder_text.to_lower().contains("aurorafox") and not composer.placeholder_text.to_lower().contains("аврора") and composer.accessibility_name == "Текст сообщения",
		"Chat input still has the old product name") and passed
	passed = _require(settings != null and settings.title == "Настройки %s" % BRAND
		and version != null and version.text.begins_with(BRAND + " "),
		"Settings still has the old product name") and passed
	passed = _require(knowledge != null and knowledge.text == "База знаний %s" % BRAND
		and main.find_child("KnowledgeCloseButton", true, false) != null,
		"Knowledge name is wrong or changing it broke the responsive header") and passed
	passed = _require(main.call("_fast_local_reply", "Привет!", []) == "Привет, чем могу помочь?",
		"Deterministic greeting still has the old product name") and passed
	main.call("_add_message_card", {"role": "assistant", "content": "Branding check"})
	var senders := main.find_children("MessageSender", "Label", true, false)
	var sender := senders.back() as Label if not senders.is_empty() else null
	passed = _require(sender != null and sender.text == BRAND,
		"Assistant message attribution still has the old product name") and passed
	passed = _require(ProjectSettings.get_setting("application/config/name") == "AuroraFox"
		and OS.get_user_data_dir() == existing_user_dir
		and existing_user_dir.replace("\\", "/").get_file() == "AuroraFox",
		"Branding must not move existing user:// data") and passed
	main.queue_free()
	await process_frame
	if passed:
		print("DESKTOP_BRANDING_SMOKE_OK — TRENVOQ AI / existing AuroraFox user://")
	quit(0 if passed else 1)
