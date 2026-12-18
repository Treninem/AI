extends SceneTree
# Run only with an isolated user profile. This writes screenshots, not chat history.
const OUT := "res://artifacts/ui"
const SIZES := [Vector2i(1671, 941), Vector2i(1420, 900), Vector2i(960, 640)]
const FRAME_NAMES := ["trenvoq_reference_1671x941", "trenvoq_message_edges_1420x900", "trenvoq_compact_960x640"]

func _initialize() -> void:
	call_deferred("_capture")

func _require(condition: bool, failure: String) -> bool:
	if not condition:
		push_error(failure)
	return condition

func _capture() -> void:
	if OS.get_environment("AURORA_UI_LAYOUT_FIXTURE") != "1":
		push_error("Use an isolated test profile and set AURORA_UI_LAYOUT_FIXTURE=1")
		quit(2)
		return
	ProjectSettings.set_setting("aurorafox/testing/mobile_preview", false)
	root.wrap_controls = false
	root.min_size = Vector2i(1, 1)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	var packed := load("res://main.tscn") as PackedScene
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var main := packed.instantiate() as Control
	root.add_child(main)
	await process_frame
	await process_frame
	var store := main.get("chats") as ChatStore
	# Add in-memory sample records, with no external connector or user's conversations.
	store.chats.clear()
	store.chats.append({"id": "layout-demo", "title": "Проверка оформления", "messages": [
		{"role": "user", "content": "Покажи новый интерфейс приложения.\n\nВерхнее меню должно быть на одной линии с логотипом. История чатов остаётся слева, поле ввода закреплено внизу.\n\nВ основном окне важно, чтобы длинные сообщения читались целиком и не тянулись через весь экран. При узком окне текст должен переноситься, а кнопки не должны наезжать друг на друга.\n\nПроверь также размер панели, отступы между строками и положение иконок вложений, микрофона и отправки."},
		{"role": "assistant", "content": "Шапка и левое меню теперь занимают меньше места. Диалог выровнен по центру, а длинные сообщения переносятся по ширине окна."},
		{"role": "assistant", "content": "Настройки остались в нижней части панели. Кнопки вложений, микрофона и отправки доступны рядом с полем ввода."},
	]})
	store.chats.append({"id": "layout-demo-two", "title": "Заметки к интерфейсу", "folder": "Оформление", "messages": []})
	store.chats.append({"id": "layout-demo-three", "title": "Проверка компактного окна", "folder": "Проверки", "messages": []})
	store.active_chat_id = "layout-demo"
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")

	var passed := true
	for index in SIZES.size():
		var target: Vector2i = SIZES[index]
		root.size = target
		root.content_scale_size = target
		await create_timer(0.35).timeout
		var title := main.find_child("TrenvoqTitleBar", true, false) as Control
		var sidebar := main.find_child("Sidebar", true, false) as Control
		var pane := main.find_child("MessageScroll", true, false) as Control
		var entry := main.find_child("MessageInput", true, false) as Control
		var attach := main.find_child("AttachButton", true, false) as Control
		var send := main.find_child("SendButton", true, false) as Control
		var settings := main.find_child("SettingsButton", true, false) as Control
		if title == null or sidebar == null or pane == null or entry == null or attach == null or send == null or settings == null:
			push_error("Reference fixture is missing functional controls")
			quit(3)
			return
		print("TRENVOQ_LAYOUT_RECTS %s sidebar=%s entry=%s attach=%s send=%s gear=%s" % [target, sidebar.get_global_rect(), entry.get_global_rect(), attach.get_global_rect(), send.get_global_rect(), settings.get_global_rect()])
		passed = _require(root.size == target, "Test window does not match the capture size") and passed
		passed = _require(title.get_global_rect().end.y <= sidebar.get_global_rect().position.y + 1.0,
			"Sidebar must start under the common title bar") and passed
		passed = _require(absf(sidebar.get_global_rect().end.x / target.x - 0.188) < 0.015,
			"Sidebar width no longer matches the reference proportions") and passed
		var composer_frame := main.find_child("TrenvoqComposerField", true, false) as Control
		var add := main.find_child("ComposerMore", true, false) as Control
		var mic := main.find_child("VoiceMicButton", true, false) as Control
		passed = _require(composer_frame != null and add != null and mic != null
			and composer_frame.is_ancestor_of(attach) and attach.get_global_rect().position.x > composer_frame.get_global_rect().position.x
			and attach.get_global_rect().end.x <= add.get_global_rect().position.x + 1.0
			and composer_frame.is_ancestor_of(add) and add.get_global_rect().end.x <= entry.get_global_rect().position.x + 1.0
			and composer_frame.is_ancestor_of(mic) and entry.get_global_rect().end.x <= mic.get_global_rect().position.x + 1.0
			and composer_frame.is_ancestor_of(send) and mic.get_global_rect().end.x <= send.get_global_rect().position.x + 1.0
			and send.get_global_rect().end.x <= composer_frame.get_global_rect().end.x
			and settings.get_global_rect().end.y >= target.y - 36,
			"Composer controls are out of order or the settings gear is not pinned to the bottom") and passed
		var sidebar_search := main.find_child("TrenvoqSidebarSearch", true, false) as Control
		var sidebar_account := main.find_child("TrenvoqSidebarAccount", true, false) as Control
		var chat_choice := main.find_child("ChatSelectButton", true, false) as Button
		var chat_row := chat_choice.get_parent() as HBoxContainer
		passed = _require(absf(sidebar_search.get_global_rect().end.x - sidebar_account.get_global_rect().end.x) <= 1.0
			and absf(chat_row.get_global_rect().end.x - sidebar_search.get_global_rect().end.x) <= 1.0
			and chat_choice.size.x >= chat_row.size.x - 42.0 and chat_choice.size.y <= 22.0
			and chat_choice.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS,
			"History must be a full-width, compact single-line row") and passed
		var cards := main.find_children("MessageCard", "PanelContainer", true, false)
		passed = _require(cards.size() == 3, "Could not find the chat bubbles to measure") and passed
		if cards.size() == 3:
			var sender := cards[0] as PanelContainer
			var assistant := cards[1] as PanelContainer
			var left := assistant.get_global_rect().position.x
			var right := sender.get_global_rect().end.x
			print("TRENVOQ_MESSAGE_EDGES %s left=%.0f right=%.0f" % [target, left, right])
			passed = _require(absf(left - pane.get_global_rect().position.x) < 3.0
				and absf(right - pane.get_global_rect().end.x) < 3.0,
				"Message bubbles are not aligned to the edges of the desktop chat lane") and passed
			if target == Vector2i(1420, 900):
				passed = _require(absf(left - 322.0) <= 4.0 and absf(right - 1355.0) <= 4.0,
					"Message positions do not fit the two owner guide lines") and passed
		var frame := root.get_texture().get_image()
		passed = _require(not frame.is_empty() and frame.get_size() == target,
			"Rendered framebuffer is missing or has the wrong dimensions") and passed
		if not frame.is_empty():
			var path := "%s/%s.png" % [OUT, FRAME_NAMES[index]]
			passed = _require(frame.save_png(ProjectSettings.globalize_path(path)) == OK, "Could not write " + path) and passed
			print("TRENVOQ_LAYOUT_FRAME %s %dx%d" % [path, target.x, target.y])
	if passed:
		print("TRENVOQ_REFERENCE_LAYOUT_OK")
	quit(0 if passed else 1)
