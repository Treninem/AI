extends Control

const Brand = preload("res://ui/display_brand.gd")

const InstalledKnowledgePackSmokeScript = preload("res://scripts/installed_knowledge_pack_smoke.gd")
const InstalledProductionKnowledgePackSmokeScript = preload("res://scripts/installed_production_knowledge_pack_smoke.gd")
const INSTALLED_SMOKE_ENV := "AURORAFOX_INSTALLED_SMOKE_MODE"
const INSTALLED_KNOWLEDGE_SMOKE_MODE := "knowledge-pack-v1"
const INSTALLED_PRODUCTION_KNOWLEDGE_SMOKE_MODE := "knowledge-pack-production-v1"

signal ai_working_started(state: String)
signal ai_working_finished
signal assistant_response_ready(text: String)
signal user_message_submitted(text: String)
signal security_review_decided(approved: bool)

var ai := AIClient.new()
var memory := MemoryStore.new()
var tools := ToolRegistry.new()
var agent := AgentCore.new()
var improver := SelfImprover.new()
var chats := ChatStore.new()
var attachments := AttachmentManager.new()
var public_web := PublicWebManager.new()

var chat_list: VBoxContainer
var message_scroll: ScrollContainer
var message_list: VBoxContainer
var input: TextEdit
var status: Label
var active_title: Label
var file_dialog: FileDialog
var pending_attachments: Array = []
var _chat_drafts: Dictionary = {}
var attachment_bar: HFlowContainer
var attachment_scroll: ScrollContainer
signal composer_request_state
signal composer_activity_changed

var _composer_activity_chat := ""
var _composer_activity_steps: Array[String] = []

func _record_composer_activity(label: String) -> void:
	if not request_busy or composer_stop_pending() or _composer_activity_chat.is_empty():
		return
	if _composer_activity_steps.size() >= 24 or (not _composer_activity_steps.is_empty() and _composer_activity_steps.back() == label):
		return
	_composer_activity_steps.append(label)
	composer_activity_changed.emit()

func _record_web_activity(host: String) -> void:
	# A validated destination from the transport, not from model output.
	_record_composer_activity("Открываю сайт: " + host)


var _composer_request_cancel: Dictionary = {}
var request_busy := false:
	set(value):
		request_busy = value
		if not value:
			_composer_request_cancel = {}
		composer_request_state.emit()

func _begin_composer_request(can_stop: bool) -> void:
	_composer_activity_chat = chats.active_chat_id
	_composer_activity_steps.clear()
	# A synchronous native plugin call exposes no cancellable transport.
	var native = Engine.get_singleton("AuroraFoxRuntime") if OS.get_name() == "Windows" and Engine.has_singleton("AuroraFoxRuntime") else null
	var interruptible := OS.get_name() in ["Windows", "Linux"] and (native == null or not native.has_method("chatLocal"))
	_composer_request_cancel = {"cancelled": false} if can_stop and interruptible else {}
	request_busy = true

func can_cancel_composer_request() -> bool:
	return request_busy and not _composer_request_cancel.is_empty() and not composer_stop_pending()

func composer_stop_pending() -> bool:
	return request_busy and bool(_composer_request_cancel.get("cancelled", false))

func cancel_composer_request() -> void:
	if not can_cancel_composer_request():
		return
	_composer_request_cancel["cancelled"] = true
	_set_status("Останавливаю запрос…")
	composer_request_state.emit()

func _composer_cancel_check(token: Dictionary) -> bool:
	return bool(token.get("cancelled", false))

func _composer_execution_guard(_stage: String, _details: Dictionary, token: Dictionary) -> Dictionary:
	return {"allowed": false, "reason": "cancelled"} if _composer_cancel_check(token) else {"allowed": true}

func _finish_stopped_composer(was_working: bool) -> void:
	if not _composer_activity_steps.is_empty() and not chats.get_chat(_composer_activity_chat).is_empty():
		chats.add_message("assistant", "Остановлено вами.", [], {"composer_activity": _composer_activity_steps.duplicate()}, _composer_activity_chat)
		if chats.active_chat_id == _composer_activity_chat:
			_render_active_chat()
	if was_working:
		AuroraVoice.set_ai_working(false)
		ai_working_finished.emit()
	request_busy = false
	_set_status("Запрос остановлен.")
var file_processing_busy := false
var core_recovery_busy := false
var _chat_edit_panel: PanelContainer
var _chat_edit_epoch := 0
var rename_target_id := ""
var security_review_dialog: ConfirmationDialog
var security_scope_view: TextEdit
var security_scope_summary: Label
var security_scope_heading: Label
var security_review_content: Control
var _desktop_close_dialog: ConfirmationDialog
var feedback_dialog: ConfirmationDialog
var feedback_review_text: Label
var feedback_owner_correction: LineEdit
var feedback_review_busy := false
var pending_feedback_context: Dictionary = {}
var pending_feedback_analysis: Dictionary = {}
var pending_feedback_score := 0
var pending_feedback_note := ""
var pending_feedback_error := ""
var feedback_heading_label: Label
var feedback_correction_hint: Label
var feedback_reanalyze_button: Button
var _rendered_chat_id := ""
var _rendered_message_count := 0
# The desktop can open on recent messages before building older cards.
const STARTUP_HISTORY_THRESHOLD := 32
const STARTUP_RECENT_MESSAGES := 8
const STARTUP_BACKFILL_PER_FRAME := 24
const STARTUP_BACKFILL_BUDGET_USEC := 16000

const BACKGROUND: Texture2D = preload("res://assets/ui/aurora_background.svg")
const FOX_LOGO: Texture2D = preload("res://assets/ui/fox_logo.svg")
const ICON_NEW_CHAT: Texture2D = preload("res://assets/ui/icon_new_chat.svg")
const ICON_SEARCH: Texture2D = preload("res://assets/ui/icon_search.svg")
const ICON_SETTINGS: Texture2D = preload("res://assets/ui/icon_settings.svg")
const ICON_ATTACH: Texture2D = preload("res://assets/ui/icon_attach.svg")
const ICON_SEND: Texture2D = preload("res://assets/ui/icon_send.svg")
const ICON_RENAME: Texture2D = preload("res://assets/ui/icon_rename.svg")
const ICON_DELETE: Texture2D = preload("res://assets/ui/icon_delete.svg")

const BG := Color("080b12")
const SIDEBAR := Color(0.025, 0.032, 0.055, 0.97)
const SURFACE := Color(0.055, 0.066, 0.10, 0.94)
const SURFACE_2 := Color(0.075, 0.09, 0.135, 0.96)
const USER_BUBBLE := Color(0.08, 0.17, 0.25, 0.96)
const ASSISTANT_BUBBLE := Color(0.085, 0.07, 0.135, 0.96)
const ACCENT := Color("a98aff")
const CYAN := Color("45d8ff")
const GREEN := Color("64ff9d")
const DANGER := Color("ff6d82")
const MUTED := Color("8d98ad")
const WHITE := Color("f3f6ff")
const BORDER := Color(0.34, 0.39, 0.55, 0.45)

const WindowsStartupAdmission = preload("res://startup/windows_generation_startup_admission.gd")
var installed_smoke_mode := false

func _enter_tree() -> void:
	# Defense in depth against a direct Main scene argument. Normal Windows
	# startup goes through the minimal Boot scene before Main is instantiated.
	if not WindowsStartupAdmission.allows_product_services():
		_detach_startup_children()
		return
	installed_smoke_mode = OS.get_environment(INSTALLED_SMOKE_ENV) in [
		INSTALLED_KNOWLEDGE_SMOKE_MODE,
		INSTALLED_PRODUCTION_KNOWLEDGE_SMOKE_MODE,
	]
	if not installed_smoke_mode:
		return
	# The exported executable must exercise its real entry scene. Detach normal
	# application children before they enter the tree so the isolated smoke does
	# not start network-capable services or consume user state.
	_detach_startup_children()

func _detach_startup_children() -> void:
	for child in get_children():
		remove_child(child)
		child.free()

func _ready() -> void:
	if not WindowsStartupAdmission.allows_product_services():
		push_warning("TRENVOQ_WINDOWS_STARTUP_HELD: unsupported or unverified generation state.")
		get_tree().quit(WindowsStartupAdmission.HOLD_EXIT)
		return
	if OS.has_feature("windows") and OS.is_debug_build():
		print("TRENVOQ_WINDOWS_STARTUP_DIRECT_ROOT_OK")
	if installed_smoke_mode:
		call_deferred("_run_installed_knowledge_pack_smoke")
		return
	get_window().title = Brand.DISPLAY_NAME
	theme = _build_global_theme()
	add_child(ai)
	add_child(memory)
	add_child(tools)
	add_child(agent)
	add_child(improver)
	add_child(chats)
	chats.storage_failed.connect(func(message: String): _set_status(message, false, true))
	add_child(attachments)
	add_child(public_web)
	agent.setup(ai, memory, tools)
	tools.security_owner_review = Callable(self, "_review_security_scope")
	improver.setup(tools, ai)
	_build_ui()
	if has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop")):
		get_tree().auto_accept_quit = false
		get_window().close_requested.connect(_request_desktop_close)
	if not chats.storage_error.is_empty():
		_set_status(chats.storage_error, false, true)
	if not get_window().files_dropped.is_connected(_on_files_dropped):
		get_window().files_dropped.connect(_on_files_dropped)
	if not get_viewport().size_changed.is_connected(_on_viewport_resized):
		get_viewport().size_changed.connect(_on_viewport_resized)
	var startup_chat := chats.get_active_chat()
	var startup_messages: Array = startup_chat.get("messages", [])
	var desktop_history := OS.get_name() in ["Windows", "Linux"] and has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop"))
	if desktop_history and (startup_messages.size() > STARTUP_HISTORY_THRESHOLD or chats.chats.size() > STARTUP_HISTORY_THRESHOLD):
		active_title.text = str(startup_chat.get("title", "Новый чат"))
		_restore_recent_then_backfill(chats.active_chat_id, startup_messages)
	else:
		_refresh_chat_list()
		_render_active_chat()
	await get_tree().process_frame
	var available := await ai.is_available()
	_set_core_inventory_status(
		"Локальное ядро установлено • ответ не проверен" if available
		else "Встроенный AI недоступен • текстовый интерфейс работает"
	)

	# Main's actual services, composer and initial history have been built.
	# This operation only writes on an existing, native-armed private session.
	if OS.has_feature("windows") and not OS.has_feature("editor") and Engine.has_singleton("TrenvoqWindowsManagedNative"):
		var h := Engine.get_singleton("TrenvoqWindowsManagedNative")
		if h != null and h.get_script() == null and h.get_class() == "TrenvoqWindowsManagedNative" and h.has_method(&"report_owned_generation_main_health"):
			h.call(&"report_owned_generation_main_health")

func _restore_recent_then_backfill(chat_id: String, messages: Array, delay_first_frames := true) -> void:
	# Startup gets a render opportunity; a chat switch paints the recent
	# suffix immediately and then builds older cards in bounded batches.
	if delay_first_frames:
		await get_tree().process_frame
		await get_tree().process_frame
	if chats.active_chat_id != chat_id or not _rendered_chat_id.is_empty():
		return
	var live := message_list
	var older_count := messages.size() - STARTUP_RECENT_MESSAGES if messages.size() > STARTUP_HISTORY_THRESHOLD else 0
	if older_count > 0:
		# Use the normal renderer for the recent suffix and future appended messages.
		_rendered_chat_id = chat_id
		_rendered_message_count = older_count
	_render_active_chat()
	var recent_anchor := _first_startup_message_row(live)
	if older_count > 0 and recent_anchor == null:
		# Invalid or pending-only suffix: preserve the normal full-render fallback.
		_rendered_chat_id = ""
		_rendered_message_count = 0
		_render_active_chat()
		older_count = 0
	await get_tree().process_frame
	if is_instance_valid(chat_list) and chat_list.get_child_count() == 0:
		_refresh_chat_list()
	if older_count == 0 or not _startup_anchor_current(chat_id, live, recent_anchor):
		return

	# Older cards use the existing builders but do not trigger visible layout
	# passes until the one atomic prepend. Never hand this list to other events.
	var staging := VBoxContainer.new()
	staging.name = "StartupHistoryStaging"
	staging.set_meta(&"startup_history_last_day", "")
	staging.add_theme_constant_override("separation", live.get_theme_constant("separation"))
	staging.hide()
	add_child(staging)
	var next := 0
	while next < older_count and _startup_anchor_current(chat_id, live, recent_anchor):
		var batch_start := Time.get_ticks_usec()
		var stop := mini(next + STARTUP_BACKFILL_PER_FRAME, older_count)
		message_list = staging
		while next < stop:
			if messages[next] is Dictionary:
				_add_message_card(messages[next])
			next += 1
			if Time.get_ticks_usec() - batch_start >= STARTUP_BACKFILL_BUDGET_USEC:
				break
		message_list = live
		await get_tree().process_frame
	if not _startup_anchor_current(chat_id, live, recent_anchor):
		staging.queue_free()
		return

	var last_old_day := ""
	for ix in range(staging.get_child_count() - 1, -1, -1):
		var separator := staging.get_child(ix)
		if separator.has_meta(&"trenvoq_message_day"):
			last_old_day = str(separator.get_meta(&"trenvoq_message_day"))
			break
	if not last_old_day.is_empty():
		for separator in live.get_children():
			if separator.has_meta(&"trenvoq_message_day"):
				if str(separator.get_meta(&"trenvoq_message_day")) == last_old_day:
					live.remove_child(separator)
					separator.queue_free()
				break
	var y_before := recent_anchor.position.y
	var insertion := 0
	for child in staging.get_children():
		child.reparent(live, false)
		live.move_child(child, insertion)
		insertion += 1
	staging.queue_free()
	# Wait for the prepend's layout before compensating in the scrollbar.
	# Adding the shift to its current value also keeps any intervening wheel delta.
	await get_tree().process_frame
	if _startup_anchor_current(chat_id, live, recent_anchor):
		var shift := roundi(recent_anchor.position.y - y_before)
		message_scroll.scroll_vertical += shift

func _first_startup_message_row(list: VBoxContainer) -> Control:
	for row in list.get_children():
		if row is Control and not row.is_queued_for_deletion() and row.get_node_or_null("MessageCard") != null:
			return row
	return null

func _startup_anchor_current(chat_id: String, list: VBoxContainer, anchor: Variant) -> bool:
	return chats.active_chat_id == chat_id and message_list == list and is_instance_valid(anchor) and not anchor.is_queued_for_deletion() and anchor.get_parent() == list

func _run_installed_knowledge_pack_smoke() -> void:
	var result_path := OS.get_environment("AURORAFOX_KNOWLEDGE_SMOKE_RESULT")
	var mode := OS.get_environment(INSTALLED_SMOKE_ENV)
	var result: Dictionary
	if mode == INSTALLED_PRODUCTION_KNOWLEDGE_SMOKE_MODE:
		var pack_dir := OS.get_environment("AURORAFOX_PRODUCTION_PACK_DIR")
		result = InstalledProductionKnowledgePackSmokeScript.new().run(result_path, pack_dir)
	else:
		result = InstalledKnowledgePackSmokeScript.new().run(result_path)
	if not bool(result.get("ok", false)):
		push_error(str(result.get("error", "installed knowledge smoke failed")))
	get_tree().quit(int(result.get("exit_code", 1)))

func _style(fill: Color, border: Color = Color.TRANSPARENT, radius := 16, border_width := 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.border_width_left = border_width
	style.border_width_right = border_width
	style.border_width_top = border_width
	style.border_width_bottom = border_width
	style.corner_radius_top_left = radius
	style.corner_radius_top_right = radius
	style.corner_radius_bottom_left = radius
	style.corner_radius_bottom_right = radius
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style

func _apply_button(button: Button, accent := false, danger := false, compact := false) -> void:
	var normal := SURFACE_2 if not accent else Color(0.18, 0.11, 0.30, 0.98)
	var hover := Color(0.12, 0.14, 0.21, 0.99)
	var pressed := Color(0.15, 0.11, 0.23, 1.0)
	var border := BORDER
	if accent:
		border = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.8)
		hover = Color(0.23, 0.15, 0.36, 1.0)
	if danger:
		border = Color(DANGER.r, DANGER.g, DANGER.b, 0.55)
		hover = Color(0.27, 0.09, 0.13, 0.98)
	button.add_theme_stylebox_override("normal", _style(normal, border, 12, 1))
	button.add_theme_stylebox_override("hover", _style(hover, border, 12, 1))
	button.add_theme_stylebox_override("pressed", _style(pressed, border, 12, 1))
	button.add_theme_stylebox_override("focus", _style(hover, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.95), 12, 1))
	button.add_theme_stylebox_override("disabled", _style(Color(0.06, 0.07, 0.09, 0.72), Color(0.18, 0.20, 0.25, 0.55), 12, 1))
	button.add_theme_color_override("font_color", WHITE)
	button.add_theme_color_override("font_hover_color", WHITE)
	button.add_theme_color_override("font_pressed_color", WHITE)
	button.add_theme_color_override("font_disabled_color", Color(0.45, 0.48, 0.55, 0.75))
	button.add_theme_font_size_override("font_size", 14 if compact else 15)
	button.expand_icon = false
	button.clip_text = true

func _apply_input_style(control: Control) -> void:
	control.add_theme_stylebox_override("normal", _style(Color(0.035, 0.043, 0.068, 0.98), BORDER, 15, 1))
	control.add_theme_stylebox_override("focus", _style(Color(0.045, 0.052, 0.08, 1.0), Color(CYAN.r, CYAN.g, CYAN.b, 0.72), 15, 1))
	control.add_theme_color_override("font_color", WHITE)
	control.add_theme_color_override("font_placeholder_color", MUTED)

func _build_global_theme() -> Theme:
	var ui := Theme.new()
	ui.set_stylebox("normal", "Button", _style(Color(0.06, 0.07, 0.11, 0.98), BORDER, 11, 1))
	ui.set_stylebox("hover", "Button", _style(Color(0.10, 0.12, 0.18, 1.0), Color(CYAN.r, CYAN.g, CYAN.b, 0.56), 11, 1))
	ui.set_stylebox("pressed", "Button", _style(Color(0.14, 0.10, 0.22, 1.0), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.78), 11, 1))
	ui.set_stylebox("focus", "Button", _style(Color(0.10, 0.11, 0.17, 1.0), Color(CYAN.r, CYAN.g, CYAN.b, 0.72), 11, 1))
	ui.set_stylebox("disabled", "Button", _style(Color(0.04, 0.045, 0.07, 0.78), Color(0.18, 0.20, 0.28, 0.55), 11, 1))
	ui.set_color("font_color", "Button", WHITE)
	ui.set_color("font_hover_color", "Button", Color.WHITE)
	ui.set_color("font_pressed_color", "Button", Color.WHITE)
	ui.set_color("font_disabled_color", "Button", Color(0.48, 0.52, 0.60, 0.72))
	ui.set_font_size("font_size", "Button", 15)
	ui.set_stylebox("normal", "LineEdit", _style(Color(0.035, 0.043, 0.068, 0.98), BORDER, 11, 1))
	ui.set_stylebox("focus", "LineEdit", _style(Color(0.045, 0.052, 0.08, 1.0), Color(CYAN.r, CYAN.g, CYAN.b, 0.72), 11, 1))
	ui.set_color("font_color", "LineEdit", WHITE)
	ui.set_color("font_placeholder_color", "LineEdit", MUTED)
	ui.set_stylebox("normal", "TextEdit", _style(Color(0.035, 0.043, 0.068, 0.98), BORDER, 12, 1))
	ui.set_stylebox("focus", "TextEdit", _style(Color(0.045, 0.052, 0.08, 1.0), Color(CYAN.r, CYAN.g, CYAN.b, 0.72), 12, 1))
	ui.set_color("font_color", "TextEdit", WHITE)
	ui.set_color("font_placeholder_color", "TextEdit", MUTED)
	ui.set_color("font_color", "Label", WHITE)
	ui.set_constant("separation", "HBoxContainer", 8)
	ui.set_constant("separation", "VBoxContainer", 8)
	return ui

func _build_ui() -> void:
	var base := ColorRect.new()
	base.name = "ChatCanvas"
	base.color = BG
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(base)

	var background := TextureRect.new()
	background.texture = BACKGROUND
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.modulate = Color(1, 1, 1, 0.82)
	add_child(background)

	var veil := ColorRect.new()
	veil.name = "ChatBackgroundVeil"
	veil.color = Color(0.01, 0.015, 0.028, 0.34)
	veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(veil)

	var root := HBoxContainer.new()
	root.name = "RootLayout"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)

	var sidebar_bg := ColorRect.new()
	sidebar_bg.name = "Sidebar"
	sidebar_bg.color = SIDEBAR
	sidebar_bg.custom_minimum_size.x = 286
	root.add_child(sidebar_bg)

	var sidebar_margin := MarginContainer.new()
	sidebar_margin.name = "SidebarMargin"
	sidebar_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	sidebar_margin.add_theme_constant_override("margin_left", 16)
	sidebar_margin.add_theme_constant_override("margin_right", 16)
	sidebar_margin.add_theme_constant_override("margin_top", 18)
	sidebar_margin.add_theme_constant_override("margin_bottom", 16)
	sidebar_bg.add_child(sidebar_margin)

	var sidebar := VBoxContainer.new()
	sidebar.name = "SidebarContent"
	sidebar.add_theme_constant_override("separation", 10)
	sidebar_margin.add_child(sidebar)

	var brand_row := HBoxContainer.new()
	brand_row.name = "BrandRow"
	brand_row.add_theme_constant_override("separation", 10)
	sidebar.add_child(brand_row)
	var sidebar_mobile_slot := HBoxContainer.new()
	sidebar_mobile_slot.name = "SidebarMobileNavSlot"
	sidebar_mobile_slot.visible = false
	brand_row.add_child(sidebar_mobile_slot)
	var logo := TextureRect.new()
	logo.texture = FOX_LOGO
	logo.custom_minimum_size = Vector2(52, 52)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	brand_row.add_child(logo)
	var brand_text := VBoxContainer.new()
	brand_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	brand_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand_row.add_child(brand_text)
	var brand := Label.new()
	brand.name = "ProductBrandLabel"
	brand.text = Brand.DISPLAY_NAME
	brand.add_theme_font_size_override("font_size", 23)
	brand.add_theme_color_override("font_color", WHITE)
	brand_text.add_child(brand)
	var version := Label.new()
	version.text = _current_version()
	version.add_theme_font_size_override("font_size", 12)
	version.add_theme_color_override("font_color", ACCENT)
	brand_text.add_child(version)

	var new_chat := Button.new()
	new_chat.name = "NewChatButton"
	new_chat.text = "Новый чат"
	new_chat.icon = ICON_NEW_CHAT
	new_chat.alignment = HORIZONTAL_ALIGNMENT_LEFT
	new_chat.custom_minimum_size.y = 48
	new_chat.pressed.connect(_new_chat)
	_apply_button(new_chat, true)
	sidebar.add_child(new_chat)

	var search_row := HBoxContainer.new()
	search_row.add_theme_constant_override("separation", 8)
	sidebar.add_child(search_row)
	var search_icon := TextureRect.new()
	search_icon.texture = ICON_SEARCH
	search_icon.custom_minimum_size = Vector2(22, 22)
	search_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	search_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	search_icon.modulate = Color(1, 1, 1, 0.74)
	search_row.add_child(search_icon)
	var search := LineEdit.new()
	search.name = "ChatSearch"
	search.placeholder_text = "Поиск по чатам"
	search.custom_minimum_size.y = 42
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(q): _refresh_chat_list(q))
	_apply_input_style(search)
	search_row.add_child(search)

	var history_title := Label.new()
	history_title.name = "HistoryHeading"
	history_title.text = "ИСТОРИЯ"
	history_title.add_theme_font_size_override("font_size", 11)
	history_title.add_theme_color_override("font_color", Color(0.58, 0.62, 0.72, 0.9))
	sidebar.add_child(history_title)

	var scroll := ScrollContainer.new()
	scroll.name = "ChatHistoryScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sidebar.add_child(scroll)
	chat_list = VBoxContainer.new()
	chat_list.name = "ChatList"
	chat_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chat_list.add_theme_constant_override("separation", 6)
	scroll.add_child(chat_list)

	var settings_button := Button.new()
	settings_button.name = "SettingsButton"
	settings_button.text = "Настройки"
	settings_button.icon = ICON_SETTINGS
	settings_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	settings_button.custom_minimum_size.y = 44
	settings_button.pressed.connect(_show_tools_info)
	_apply_button(settings_button)
	sidebar.add_child(settings_button)

	var main_panel := VBoxContainer.new()
	main_panel.name = "MainPanel"
	main_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main_panel.add_theme_constant_override("separation", 0)
	root.add_child(main_panel)

	var header_panel := PanelContainer.new()
	header_panel.name = "HeaderPanel"
	header_panel.custom_minimum_size.y = 70
	header_panel.add_theme_stylebox_override("panel", _style(Color(0.025, 0.03, 0.05, 0.88), Color(0.24, 0.27, 0.38, 0.35), 0, 0))
	main_panel.add_child(header_panel)
	var header_margin := MarginContainer.new()
	header_margin.name = "HeaderMargin"
	header_margin.add_theme_constant_override("margin_left", 24)
	header_margin.add_theme_constant_override("margin_right", 20)
	header_margin.add_theme_constant_override("margin_top", 11)
	header_margin.add_theme_constant_override("margin_bottom", 10)
	header_panel.add_child(header_margin)
	var header := HBoxContainer.new()
	header.name = "HeaderContent"
	header.add_theme_constant_override("separation", 12)
	header_margin.add_child(header)
	var mobile_nav_slot := HBoxContainer.new()
	mobile_nav_slot.name = "MobileNavSlot"
	mobile_nav_slot.visible = false
	header.add_child(mobile_nav_slot)
	var title_box := VBoxContainer.new()
	title_box.name = "TitleBox"
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_box)
	active_title = Label.new()
	active_title.name = "ActiveChatTitle"
	active_title.text = "Новый чат"
	active_title.clip_text = true
	active_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	active_title.add_theme_font_size_override("font_size", 20)
	active_title.add_theme_color_override("font_color", WHITE)
	title_box.add_child(active_title)
	status = Label.new()
	status.name = "MainStatus"
	status.text = "Инициализация…"
	status.clip_text = true
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.add_theme_font_size_override("font_size", 12)
	status.add_theme_color_override("font_color", MUTED)
	title_box.add_child(status)
	var header_actions := HBoxContainer.new()
	header_actions.name = "MainHeaderActions"
	header_actions.alignment = BoxContainer.ALIGNMENT_END
	header_actions.add_theme_constant_override("separation", 8)
	header.add_child(header_actions)
	var avatar_slot := Control.new()
	avatar_slot.name = "AvatarSlot"
	avatar_slot.custom_minimum_size = Vector2(58, 48)
	header_actions.add_child(avatar_slot)

	var messages_margin := MarginContainer.new()
	messages_margin.name = "MessagesMargin"
	messages_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	messages_margin.add_theme_constant_override("margin_left", 26)
	messages_margin.add_theme_constant_override("margin_right", 26)
	messages_margin.add_theme_constant_override("margin_top", 18)
	messages_margin.add_theme_constant_override("margin_bottom", 8)
	main_panel.add_child(messages_margin)
	message_scroll = ScrollContainer.new()
	message_scroll.name = "MessageScroll"
	message_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	message_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	message_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	messages_margin.add_child(message_scroll)
	message_list = VBoxContainer.new()
	message_list.name = "MessageList"
	message_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	message_list.add_theme_constant_override("separation", 14)
	message_scroll.add_child(message_list)

	var composer_margin := MarginContainer.new()
	composer_margin.name = "ComposerMargin"
	composer_margin.add_theme_constant_override("margin_left", 24)
	composer_margin.add_theme_constant_override("margin_right", 24)
	composer_margin.add_theme_constant_override("margin_top", 8)
	composer_margin.add_theme_constant_override("margin_bottom", 20)
	main_panel.add_child(composer_margin)
	var composer_panel := PanelContainer.new()
	composer_panel.name = "ComposerPanel"
	composer_panel.add_theme_stylebox_override("panel", _style(Color(0.025, 0.032, 0.052, 0.96), Color(0.28, 0.32, 0.46, 0.6), 20, 1))
	composer_margin.add_child(composer_panel)
	var composer_inner := MarginContainer.new()
	composer_inner.add_theme_constant_override("margin_left", 10)
	composer_inner.add_theme_constant_override("margin_right", 10)
	composer_inner.add_theme_constant_override("margin_top", 8)
	composer_inner.add_theme_constant_override("margin_bottom", 8)
	composer_panel.add_child(composer_inner)
	var composer := VBoxContainer.new()
	composer.add_theme_constant_override("separation", 7)
	composer_inner.add_child(composer)

	attachment_bar = HFlowContainer.new()
	attachment_bar.name = "AttachmentBar"
	attachment_bar.add_theme_constant_override("h_separation", 6)
	attachment_bar.add_theme_constant_override("v_separation", 6)
	if has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop")):
		attachment_scroll = ScrollContainer.new()
		attachment_scroll.name = "AttachmentScroll"
		attachment_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		attachment_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		attachment_scroll.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		attachment_scroll.hide()
		composer.add_child(attachment_scroll)
		attachment_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		attachment_scroll.add_child(attachment_bar)
		attachment_bar.minimum_size_changed.connect(_fit_attachment_scroll, CONNECT_DEFERRED)
		attachment_bar.resized.connect(_fit_attachment_scroll, CONNECT_DEFERRED)
	else:
		composer.add_child(attachment_bar)

	var input_row := HBoxContainer.new()
	input_row.name = "InputRow"
	input_row.add_theme_constant_override("separation", 8)
	composer.add_child(input_row)
	var attach := Button.new()
	attach.name = "AttachButton"
	attach.icon = ICON_ATTACH
	attach.tooltip_text = "Прикрепить файлы"
	attach.custom_minimum_size = Vector2(46, 46)
	attach.pressed.connect(_open_file_dialog)
	_apply_button(attach, false, false, true)
	input_row.add_child(attach)

	input = TextEdit.new()
	input.name = "MessageInput"
	input.placeholder_text = "Сообщение для %s…" % Brand.DISPLAY_NAME
	input.custom_minimum_size.y = 72
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	input.gui_input.connect(_on_input_gui)
	input.add_theme_font_size_override("font_size", 16)
	_apply_input_style(input)
	input_row.add_child(input)
	if is_instance_valid(attachment_scroll):
		input.resized.connect(_fit_attachment_scroll, CONNECT_DEFERRED)
		input.text_changed.connect(_fit_attachment_scroll, CONNECT_DEFERRED)

	var voice_dock := HBoxContainer.new()
	voice_dock.name = "VoiceDock"
	voice_dock.add_theme_constant_override("separation", 6)
	input_row.add_child(voice_dock)

	var send := Button.new()
	send.name = "SendButton"
	send.icon = ICON_SEND
	send.tooltip_text = "Отправить"
	send.custom_minimum_size = Vector2(52, 46)
	send.pressed.connect(_submit_current)
	_apply_button(send, true, false, true)
	input_row.add_child(send)

	var hint := Label.new()
	hint.name = "ComposerHint"
	hint.text = "Enter — отправить   •   Shift+Enter — новая строка   •   файлы можно перетащить в окно"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.52, 0.56, 0.66, 0.9))
	composer.add_child(hint)

	file_dialog = FileDialog.new()
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.use_native_dialog = true
	file_dialog.files_selected.connect(_on_files_selected)
	add_child(file_dialog)


	feedback_dialog = ConfirmationDialog.new()
	feedback_dialog.name = "FeedbackReviewDialog"
	feedback_dialog.title = "Разбор оценки ответа"
	feedback_dialog.ok_button_text = "Сохранить как личный опыт"
	feedback_dialog.cancel_button_text = "Не сохранять"
	feedback_dialog.min_size = Vector2i(280, 210)
	feedback_dialog.borderless = true
	feedback_dialog.force_native = false
	feedback_dialog.wrap_controls = false
	var feedback_theme := Theme.new()
	feedback_theme.set_stylebox("panel", "AcceptDialog", _style(Color("#171024"), Color("#654698"), 16))
	feedback_theme.set_constant("margin", "AcceptDialog", 12)
	feedback_theme.set_constant("buttons_separation", "AcceptDialog", 8)
	feedback_theme.set_constant("buttons_min_width", "AcceptDialog", 96)
	feedback_dialog.theme = feedback_theme
	feedback_dialog.dialog_hide_on_ok = false
	feedback_dialog.confirmed.connect(_confirm_feedback_learning)
	feedback_dialog.canceled.connect(_decline_feedback_learning)
	feedback_dialog.close_requested.connect(_decline_feedback_learning)
	add_child(feedback_dialog)
	feedback_dialog.get_label().hide()
	_apply_button(feedback_dialog.get_ok_button(), true, false, true)
	_apply_button(feedback_dialog.get_cancel_button(), false, false, true)
	# The shared compact button style clips text and consequently measures only padding.
	feedback_dialog.get_ok_button().clip_text = false
	feedback_dialog.get_cancel_button().clip_text = false
	# The dialog owns the footer. Its content must not propagate the review's text height.
	var feedback_content := Control.new()
	feedback_content.name = "FeedbackReviewContent"
	feedback_content.clip_contents = true
	feedback_dialog.add_child(feedback_content)
	var feedback_heading := Label.new()
	feedback_heading_label = feedback_heading
	feedback_heading.text = "Разбор оценки ответа"
	feedback_heading.add_theme_font_size_override("font_size", 18)
	feedback_heading.add_theme_color_override("font_color", WHITE)
	feedback_heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	feedback_content.add_child(feedback_heading)
	feedback_heading.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	var feedback_scroll := ScrollContainer.new()
	feedback_scroll.name = "FeedbackReviewScroll"
	feedback_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	feedback_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	feedback_content.add_child(feedback_scroll)
	feedback_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	feedback_review_text = Label.new()
	feedback_review_text.add_theme_font_size_override("font_size", 14)
	feedback_review_text.add_theme_color_override("font_color", WHITE)
	feedback_review_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feedback_review_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	feedback_scroll.add_child(feedback_review_text)
	var correction_hint := Label.new()
	feedback_correction_hint = correction_hint
	correction_hint.text = "Что не так? Уточнение заменит предложенный личный опыт."
	correction_hint.add_theme_font_size_override("font_size", 12)
	correction_hint.add_theme_color_override("font_color", Color("#c7b5da"))
	correction_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var correction_area := VBoxContainer.new()
	correction_area.add_theme_constant_override(&"separation", 4)
	feedback_content.add_child(correction_area)
	correction_area.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	correction_area.grow_vertical = Control.GROW_DIRECTION_BEGIN
	correction_area.add_child(correction_hint)
	feedback_owner_correction = LineEdit.new()
	feedback_owner_correction.name = "FeedbackOwnerCorrection"
	feedback_owner_correction.placeholder_text = "Уточнить, что неверно (необязательно)"
	feedback_owner_correction.accessibility_name = "Что не так в разборе?"
	feedback_owner_correction.max_length = 500
	_apply_input_style(feedback_owner_correction)
	correction_area.add_child(feedback_owner_correction)
	feedback_reanalyze_button = Button.new()
	feedback_reanalyze_button.name = "FeedbackReanalyze"
	feedback_reanalyze_button.text = "Разобрать заново"
	feedback_reanalyze_button.accessibility_name = "Разобрать оценку заново"
	_apply_button(feedback_reanalyze_button, false, false, true)
	feedback_reanalyze_button.clip_text = false
	feedback_reanalyze_button.pressed.connect(_reanalyze_pending_feedback)
	feedback_reanalyze_button.hide()
	correction_area.add_child(feedback_reanalyze_button)
	# Reserve space for the heading and correction even after the hint wraps on resize.
	var fit_feedback_content := func() -> void:
		if feedback_content.size.x < 1.0:
			return
		var heading_height := feedback_heading.get_combined_minimum_size().y
		var correction_height := correction_area.get_combined_minimum_size().y
		feedback_heading.offset_bottom = heading_height
		feedback_scroll.offset_top = heading_height + 8.0
		correction_area.offset_top = -correction_height
		feedback_scroll.offset_bottom = -correction_height - 8.0
	feedback_content.resized.connect(fit_feedback_content, CONNECT_DEFERRED)
	correction_area.minimum_size_changed.connect(fit_feedback_content, CONNECT_DEFERRED)
	fit_feedback_content.call_deferred()

	security_review_dialog = ConfirmationDialog.new()
	security_review_dialog.name = "SecurityOwnerReviewDialog"
	security_review_dialog.title = "Разрешить проверку ваших систем?"
	if has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop")):
		preload("res://scripts/trenvoq_desktop_layout.gd").style_desktop_dialog(security_review_dialog)
	security_review_dialog.ok_button_text = "Разрешить один раз"
	security_review_dialog.cancel_button_text = "Отказать"
	security_review_dialog.min_size = Vector2i(280, 190)
	security_review_dialog.wrap_controls = false
	security_review_dialog.confirmed.connect(func(): security_review_decided.emit(true))
	security_review_dialog.canceled.connect(func(): security_review_decided.emit(false))
	security_review_dialog.close_requested.connect(func():
		security_review_dialog.hide()
		security_review_decided.emit(false)
	)
	security_review_content = Control.new()
	security_review_content.name = "SecurityReviewContent"
	security_review_content.clip_contents = true
	security_scope_heading = Label.new()
	security_scope_heading.text = "Разрешить проверку ваших систем?"
	security_scope_heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	security_scope_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	security_scope_heading.add_theme_font_size_override(&"font_size", 17)
	security_review_content.add_child(security_scope_heading)
	security_scope_heading.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	security_scope_summary = Label.new()
	security_scope_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	security_review_content.add_child(security_scope_summary)
	security_scope_summary.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	security_scope_view = TextEdit.new()
	security_scope_view.editable = false
	security_scope_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	security_scope_view.scroll_fit_content_height = false
	security_scope_view.scroll_fit_content_width = false
	security_scope_view.custom_minimum_size.y = 76
	security_review_content.add_child(security_scope_view)
	security_scope_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var fit_security_content := func():
		var heading_height := security_scope_heading.get_combined_minimum_size().y
		security_scope_heading.offset_bottom = heading_height
		security_scope_summary.offset_top = heading_height + 6.0
		var header_height := security_scope_summary.get_combined_minimum_size().y
		security_scope_summary.offset_bottom = heading_height + 6.0 + header_height
		security_scope_view.offset_top = heading_height + header_height + 14.0
	security_review_content.resized.connect(fit_security_content, CONNECT_DEFERRED)
	security_scope_summary.minimum_size_changed.connect(fit_security_content, CONNECT_DEFERRED)
	security_scope_heading.minimum_size_changed.connect(fit_security_content, CONNECT_DEFERRED)
	security_review_dialog.add_child(security_review_content)
	add_child(security_review_dialog)
	security_review_dialog.get_label().hide()

func _security_review_bounds() -> Rect2i:
	var viewport := Rect2i(get_window().get_visible_rect())
	var dimensions := Vector2i(mini(600, maxi(280, viewport.size.x - 24)), mini(500, maxi(190, viewport.size.y - 24)))
	return Rect2i(viewport.position + (viewport.size - dimensions) / 2, dimensions)

func _fit_security_review_dialog() -> void:
	var desired := _security_review_bounds()
	security_review_content.custom_minimum_size = Vector2(maxi(220, desired.size.x - 42), maxi(130, desired.size.y - 95))
	security_review_dialog.size = desired.size
	security_review_dialog.position = desired.position

func _review_security_scope(scope_text: String, baseline_hash: String) -> bool:
	# Only this local UI event can approve a tool request; imported/model text cannot.
	security_scope_summary.text = "Подтвердите право тестировать все URL из scope. Будут выполнены ограниченные GET-запросы. Проверьте адреса, срок, private-lab и лимиты ниже."
	security_scope_view.text = scope_text + ("\nBaseline SHA-256: " + baseline_hash if not baseline_hash.is_empty() else "")
	_fit_security_review_dialog()
	security_review_dialog.popup(_security_review_bounds())
	_fit_security_review_dialog.call_deferred()
	return bool(await security_review_decided)

func _current_version() -> String:
	var value := str(ProjectSettings.get_setting("application/config/version", "1.0.0.0"))
	if not value.to_upper().begins_with("V"):
		value = "V" + value
	return value.to_upper()

var _status_scope_chat := ""
var _setting_local_status := false
var _last_global_status := {"text": "Чат готов", "good": false, "error": false, "inventory": true}
var _status_is_core_inventory := true

# Installation/engine inventory cannot verify an answer. Delayed inventory
# refreshes may update only that category, never an operation or storage error.
func _set_core_inventory_status(text: String) -> void:
	if not _status_is_core_inventory or request_busy or not chats.storage_error.is_empty():
		return
	_set_status(text)
	_status_is_core_inventory = true
	_last_global_status["inventory"] = true

func _set_status(text: String, good := false, error := false) -> void:
	_status_is_core_inventory = false
	if not _setting_local_status:
		_status_scope_chat = ""
		_last_global_status = {"text": text, "good": good, "error": error, "inventory": false}
	if status == null:
		return
	if not chats.storage_error.is_empty():
		text = chats.storage_error
		good = false
		error = true
	status.text = text
	status.add_theme_color_override("font_color", DANGER if error else (GREEN if good else MUTED))

func _set_chat_status(text: String, good := false, error := false) -> void:
	_setting_local_status = true
	_set_status(text, good, error)
	_setting_local_status = false
	_status_scope_chat = chats.active_chat_id

func _restore_global_status_for_chat() -> void:
	if not _status_scope_chat.is_empty() and _status_scope_chat != chats.active_chat_id:
		var inventory := bool(_last_global_status.get("inventory", false))
		_set_status(str(_last_global_status.text), bool(_last_global_status.good), bool(_last_global_status.error))
		if inventory and chats.storage_error.is_empty():
			_status_is_core_inventory = true
			_last_global_status["inventory"] = true

func _on_viewport_resized() -> void:
	call_deferred("_fit_message_widths")
	_fit_attachment_scroll.call_deferred()
	if is_instance_valid(feedback_dialog) and feedback_dialog.visible:
		_fit_feedback_review_dialog.call_deferred()
	if is_instance_valid(security_review_dialog) and security_review_dialog.visible:
		_fit_security_review_dialog.call_deferred()

func _request_desktop_close() -> void:
	if not has_method("can_auto_apply_update") or bool(call("can_auto_apply_update")):
		get_tree().quit()
		return
	if is_instance_valid(_desktop_close_dialog):
		if _desktop_close_dialog.visible:
			return
	else:
		_desktop_close_dialog = ConfirmationDialog.new()
		_desktop_close_dialog.name = "DesktopCloseConfirmation"
		_desktop_close_dialog.title = "Закрыть TRENVOQ AI?"
		_desktop_close_dialog.dialog_text = "Есть незавершённые действия или несохранённые данные. Закрыть приложение?"
		_desktop_close_dialog.dialog_autowrap = true
		_desktop_close_dialog.ok_button_text = "Закрыть"
		_desktop_close_dialog.cancel_button_text = "Остаться"
		preload("res://scripts/trenvoq_desktop_layout.gd").style_desktop_dialog(_desktop_close_dialog)
		add_child(_desktop_close_dialog)
		_desktop_close_dialog.confirmed.connect(func(): get_tree().quit())
	_desktop_close_dialog.popup_centered(Vector2i(mini(420, int(get_viewport_rect().size.x)-24), 160))

func _new_chat() -> void:
	if request_busy or file_processing_busy:
		return
	AuroraVoice.stop()
	_remember_chat_draft()
	chats.create_chat()
	_restore_global_status_for_chat()
	_restore_chat_draft()
	var search_field := find_child("ChatSearch", true, false) as LineEdit
	if search_field != null:
		search_field.clear()
	_refresh_chat_list()
	_render_active_chat()
	input.grab_focus()

func _remember_chat_draft() -> void:
	if input == null or chats.active_chat_id.is_empty():
		return
	if input.text.is_empty() and pending_attachments.is_empty():
		_chat_drafts.erase(chats.active_chat_id)
	else:
		_chat_drafts[chats.active_chat_id] = {"text": input.text, "attachments": pending_attachments.duplicate()}

func _restore_chat_draft() -> void:
	var draft: Dictionary = _chat_drafts.get(chats.active_chat_id, {})
	input.text = str(draft.get("text", ""))
	pending_attachments = draft.get("attachments", []).duplicate()
	_chat_drafts.erase(chats.active_chat_id)
	_refresh_attachment_bar()

func _select_chat(id: String, query: String) -> void:
	if id == chats.active_chat_id or chats.get_chat(id).is_empty():
		return
	# The agent still reads active-chat context during a request. Keep the
	# selected context stable until it finishes or cancellation is confirmed.
	if request_busy or file_processing_busy:
		_set_chat_status("Дождитесь ответа или остановите текущий запрос.")
		return
	_remember_chat_draft()
	chats.active_chat_id = id
	chats.queue_save()
	_restore_global_status_for_chat()
	_restore_chat_draft()
	_refresh_chat_list(query)
	var messages: Array = chats.get_active_chat().get("messages", [])
	if has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop")) and messages.size() > STARTUP_HISTORY_THRESHOLD:
		for child in message_list.get_children():
			child.queue_free()
		_rendered_chat_id = ""
		_rendered_message_count = 0
		_restore_recent_then_backfill(id, messages, false)
	else:
		_render_active_chat()

func _confirm_delete_chat(id: String, query: String, title_text: String) -> void:
	if request_busy or file_processing_busy or chats.get_chat(id).is_empty():
		return
	var dialog := ConfirmationDialog.new()
	dialog.name = "ChatDeleteConfirmation"
	dialog.title = "Удалить чат?"
	if has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop")):
		preload("res://scripts/trenvoq_desktop_layout.gd").style_desktop_dialog(dialog)
	var confirmed_title := str(chats.get_chat(id).get("title", title_text))
	dialog.dialog_text = "Удалить чат «%s» и его историю?" % confirmed_title
	dialog.dialog_autowrap = true
	dialog.ok_button_text = "Удалить"
	dialog.cancel_button_text = "Отмена"
	add_child(dialog)
	dialog.confirmed.connect(func():
		if dialog.is_queued_for_deletion():
			return
		if not request_busy and not file_processing_busy and not chats.get_chat(id).is_empty():
			if str(chats.get_chat(id).get("title", "")) != confirmed_title:
				_set_chat_status("Название чата изменилось. Подтвердите удаление снова.")
			else:
				var was_current := chats.active_chat_id == id
				if chats.delete_chat(id):
					_chat_drafts.erase(id)
					if was_current:
						_restore_global_status_for_chat()
						_restore_chat_draft()
					_refresh_chat_list(query)
					if was_current:
						_render_active_chat()
		dialog.queue_free()
	, CONNECT_ONE_SHOT)
	dialog.canceled.connect(dialog.queue_free, CONNECT_ONE_SHOT)
	dialog.popup_centered(Vector2i(mini(380, int(get_viewport_rect().size.x) - 16), 150))

func _effective_chat_query(query: String) -> String:
	var field := find_child("ChatSearch", true, false) as LineEdit
	return field.text if query.is_empty() and field != null else query

func _refresh_chat_list(query: String = "") -> void:
	_cancel_chat_edit()
	_chat_edit_epoch += 1
	query = _effective_chat_query(query)
	if chat_list == null:
		return
	for child in chat_list.get_children():
		child.queue_free()
	var source: Array = chats.search(query)
	for chat in source:
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 4)
		var id := str(chat.get("id", ""))
		row.set_meta(&"chat_id", id)
		var title_text := str(chat.get("title", "Новый чат"))
		var active := id == chats.active_chat_id

		var select := Button.new()
		select.name = "ChatSelectButton"
		select.text = title_text
		select.tooltip_text = title_text
		select.alignment = HORIZONTAL_ALIGNMENT_LEFT
		select.custom_minimum_size.y = 40
		select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_apply_button(select, active, false, true)
		select.pressed.connect(func():
			if request_busy or file_processing_busy:
				return
			_select_chat(id, query)
		)
		row.add_child(select)

		var rename := Button.new()
		rename.name = "ChatRenameButton"
		rename.icon = ICON_RENAME
		rename.tooltip_text = "Переименовать чат"
		rename.custom_minimum_size = Vector2(36, 40)
		_apply_button(rename, false, false, true)
		rename.pressed.connect(func():
			if _chat_row_current(row):
				_open_rename_chat(id, title_text)
		)
		row.add_child(rename)

		var del := Button.new()
		del.name = "ChatDeleteButton"
		del.icon = ICON_DELETE
		del.tooltip_text = "Удалить чат"
		del.custom_minimum_size = Vector2(36, 40)
		_apply_button(del, false, true, true)
		del.pressed.connect(func():
			if request_busy or file_processing_busy:
				return
			_confirm_delete_chat(id, query, title_text)
		)
		row.add_child(del)
		chat_list.add_child(row)

func _chat_row_current(row: Control) -> bool:
	var node: Node = row
	while node != null and node != chat_list:
		if node.is_queued_for_deletion():
			return false
		node = node.get_parent()
	return node == chat_list and row.is_visible_in_tree()

func _open_rename_chat(id: String, current_title: String) -> void:
	_open_chat_edit(id, "title", current_title)

# The history editor remains in the existing sidebar and never creates a Window.
# Each stage owns its own controls and captures a unique epoch, not mutable input
# from a later stage. Rebuilding the list or hiding the sidebar revokes the stage.
func _open_chat_edit(id: String, key: String, initial: String) -> void:
	if request_busy or file_processing_busy or key not in ["title", "folder"]:
		return
	var current := chats.get_chat(id)
	var fallback := "Новый чат" if key == "title" else ""
	if current.is_empty() or str(current.get(key, fallback)) != initial:
		return
	var history := find_child("ChatHistoryScroll", true, false) as ScrollContainer
	if history == null or not history.is_visible_in_tree():
		return
	_cancel_chat_edit()
	_chat_edit_epoch += 1
	var epoch := _chat_edit_epoch
	rename_target_id = id
	var panel := PanelContainer.new()
	panel.name = "ChatInlineEditor"
	_chat_edit_panel = panel
	var style := _style(Color(0.055, 0.035, 0.10, 0.97), Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.65), 10, 1)
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		style.set_content_margin(side, 6)
	panel.add_theme_stylebox_override("panel", style)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 4)
	panel.add_child(stack)
	var heading := Label.new()
	heading.text = "Название чата" if key == "title" else "Папка чата"
	heading.add_theme_font_size_override("font_size", 13)
	heading.add_theme_color_override("font_color", WHITE)
	stack.add_child(heading)
	var target := Label.new()
	target.text = str(current.get("title", "Новый чат"))
	target.tooltip_text = target.text
	target.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	target.add_theme_font_size_override("font_size", 11)
	target.add_theme_color_override("font_color", MUTED)
	stack.add_child(target)
	var field := LineEdit.new()
	field.name = "RenameChatInput" if key == "title" else "ChatFolderName"
	field.accessibility_name = heading.text
	field.placeholder_text = "Название чата" if key == "title" else "Пусто = Недавние"
	field.max_length = OwnerResourcePolicy.value("chat_title_chars") if key == "title" else 48
	field.custom_minimum_size.y = 34
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_size_override("font_size", 13)
	_apply_input_style(field)
	field.text = initial
	stack.add_child(field)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)
	stack.add_child(actions)
	var cancel := Button.new()
	cancel.name = "ChatEditCancel"
	cancel.text = "Отмена"
	cancel.custom_minimum_size.y = 30
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_button(cancel, false, false, true)
	actions.add_child(cancel)
	var save := Button.new()
	save.name = "ChatEditSave"
	save.text = "Сохранить"
	save.custom_minimum_size.y = 30
	save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_button(save, true, false, true)
	actions.add_child(save)
	for button in [cancel, save]:
		button.add_theme_font_size_override("font_size", 12)
		for state in ["normal", "hover", "pressed", "focus", "disabled"]:
			var box := button.get_theme_stylebox(state).duplicate() as StyleBox
			box.set_content_margin(SIDE_LEFT, 5)
			box.set_content_margin(SIDE_RIGHT, 5)
			box.set_content_margin(SIDE_TOP, 4)
			box.set_content_margin(SIDE_BOTTOM, 4)
			button.add_theme_stylebox_override(state, box)
	cancel.pressed.connect(func():
		if epoch == _chat_edit_epoch: _cancel_chat_edit()
	)
	save.pressed.connect(func(): _commit_chat_edit(epoch, id, key, initial, field))
	field.text_submitted.connect(func(_value): _commit_chat_edit(epoch, id, key, initial, field))
	for control in [field, cancel, save]:
		control.gui_input.connect(func(event: InputEvent):
			if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and epoch == _chat_edit_epoch:
				control.accept_event()
				_cancel_chat_edit()
		)
	var host := history.get_parent()
	host.add_child(panel)
	host.move_child(panel, history.get_index())
	panel.visibility_changed.connect(func():
		if epoch == _chat_edit_epoch and not panel.is_visible_in_tree(): _cancel_chat_edit()
	)
	field.grab_focus()
	field.select_all()

func _cancel_chat_edit() -> void:
	if not is_instance_valid(_chat_edit_panel):
		return
	var panel := _chat_edit_panel
	_chat_edit_panel = null
	rename_target_id = ""
	_chat_edit_epoch += 1
	panel.hide()
	panel.name = "RetiredChatEditor"
	panel.queue_free()

func _restore_history_scroll(value: int, epoch: int) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var history := find_child("ChatHistoryScroll", true, false) as ScrollContainer
	if is_instance_valid(history) and epoch == _chat_edit_epoch:
		history.scroll_vertical = value

func _commit_chat_edit(epoch: int, id: String, key: String, initial: String, field: LineEdit) -> void:
	if epoch != _chat_edit_epoch or not is_instance_valid(_chat_edit_panel) or not _chat_edit_panel.is_visible_in_tree() or not is_instance_valid(field):
		return
	var value := field.text.strip_edges()
	var history := find_child("ChatHistoryScroll", true, false) as ScrollContainer
	var scroll_value := history.scroll_vertical if history != null else 0
	_cancel_chat_edit()
	if request_busy or file_processing_busy:
		_set_chat_status("Дождитесь завершения текущего действия и повторите изменение.")
		return
	var current := chats.get_chat(id)
	var fallback := "Новый чат" if key == "title" else ""
	if current.is_empty() or str(current.get(key, fallback)) != initial:
		_set_chat_status("Чат изменился. Откройте редактирование снова.", false, true)
		return
	if key == "title" and value.is_empty():
		_set_chat_status("Введите название чата.")
		return
	var saved := chats.rename_chat(id, value) if key == "title" else chats.set_chat_folder(id, value)
	if not saved:
		_set_chat_status("Не удалось сохранить изменение чата.", false, true)
		return
	_refresh_chat_list()
	_restore_history_scroll.call_deferred(scroll_value, _chat_edit_epoch)
	if key == "title" and id == chats.active_chat_id and active_title != null:
		active_title.text = str(chats.get_chat(id).get("title", "Новый чат"))

func _render_active_chat() -> void:
	if message_list == null:
		return
	var chat := chats.get_active_chat()
	active_title.text = str(chat.get("title", "Новый чат")) if active_title != null else "Новый чат"
	var messages: Array = chat.get("messages", [])
	var changed_chat := _rendered_chat_id != chats.active_chat_id or messages.size() < _rendered_message_count
	var follow_tail := changed_chat or _rendered_message_count == 0 or _chat_near_bottom()
	if changed_chat:
		for child in message_list.get_children():
			child.queue_free()
		_rendered_chat_id = chats.active_chat_id
		_rendered_message_count = 0
	if messages.is_empty():
		if changed_chat or message_list.get_child_count() == 0:
			_add_welcome_state()
	else:
		if _rendered_message_count == 0 and not changed_chat:
			for child in message_list.get_children():
				child.queue_free()
		for i in range(_rendered_message_count, messages.size()):
			var message = messages[i]
			if message is Dictionary:
				_add_message_card(message)
	_rendered_message_count = messages.size()
	if follow_tail:
		_scroll_messages_to_bottom.call_deferred()

func _chat_near_bottom() -> bool:
	if message_scroll == null:
		return true
	var bar := message_scroll.get_v_scroll_bar()
	return bar.max_value - bar.page - bar.value <= 24.0

func _fit_message_widths() -> void:
	if message_list == null:
		return
	var maximum := _bubble_width()
	var adaptive := find_child("TrenvoqTitleBar", true, false) != null
	for row in message_list.get_children():
		var card := row.get_node_or_null("MessageCard") as PanelContainer
		if card == null or row.is_queued_for_deletion():
			continue
		var content := card.find_child("MessageContent", true, false) as RichTextLabel
		if adaptive and content != null:
			_fit_desktop_card(card, content, maximum)
		else:
			card.custom_minimum_size.x = maximum
			if content != null:
				content.custom_minimum_size.x = maxf(176.0, maximum - 44.0)

func _fit_desktop_card(card: PanelContainer, content: RichTextLabel, maximum: float) -> void:
	maximum = minf(maximum, preload("res://scripts/trenvoq_desktop_layout.gd").message_card_room(self, get_viewport_rect().size, card))
	var font := content.get_theme_font(&"normal_font")
	var font_size := content.get_theme_font_size(&"normal_font_size")
	var width := 0.0
	for line in content.text.left(4096).split("\n"):
		width = maxf(width, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		if width >= maximum:
			break
	var floor := 100.0 if bool(card.get_meta(&"author_is_user", false)) else 160.0
	var text_inset := float(card.get_meta(&"text_horizontal_inset", 34.0))
	var final_width := clampf(ceilf(width) + text_inset + 1.0, minf(floor, maximum), maximum)
	card.custom_minimum_size.x = final_width
	content.custom_minimum_size.x = maxf(34.0, final_width - text_inset)

func _add_welcome_state() -> void:
	var center := VBoxContainer.new()
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.custom_minimum_size.y = maxf(300.0, get_viewport_rect().size.y * 0.48)
	message_list.add_child(center)
	var logo := TextureRect.new()
	logo.texture = FOX_LOGO
	logo.custom_minimum_size = Vector2(116, 116)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	center.add_child(logo)
	var title := Label.new()
	title.text = "Чем займёмся?"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 28)
	title.add_theme_color_override("font_color", WHITE)
	center.add_child(title)
	var subtitle := Label.new()
	subtitle.text = "Чат, код, файлы, проекты и локальные инструменты — в одном диалоге."
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.add_theme_font_size_override("font_size", 15)
	subtitle.add_theme_color_override("font_color", MUTED)
	center.add_child(subtitle)

func _bubble_width() -> float:
	var available := get_viewport_rect().size.x
	if message_scroll != null and message_scroll.size.x > 0.0:
		available = message_scroll.size.x
	available = maxf(220.0, available - 18.0)
	return minf(760.0, maxf(220.0, available * 0.72))

func _add_message_card(message: Dictionary) -> void:
	var adaptive := find_child("TrenvoqTitleBar", true, false) != null
	if adaptive:
		var staged := message_list.has_meta(&"startup_history_last_day")
		var day := str(message.get("time", "")).left(10)
		if not staged or day != str(message_list.get_meta(&"startup_history_last_day")):
			var before := message_list.get_child_count()
			preload("res://scripts/trenvoq_desktop_layout.gd").add_day_separator(message_list, message)
			if staged and message_list.get_child_count() > before:
				message_list.set_meta(&"startup_history_last_day", day)
	var role := str(message.get("role", "assistant"))
	var is_user := role == "user"
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_END if is_user else BoxContainer.ALIGNMENT_BEGIN
	row.add_theme_constant_override("separation", 9)
	message_list.add_child(row)

	if not is_user:
		var avatar := TextureRect.new()
		avatar.texture = FOX_LOGO
		avatar.custom_minimum_size = Vector2(34, 34)
		avatar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		avatar.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		avatar.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(avatar)

	var bubble_width := _bubble_width()
	var card := PanelContainer.new()
	card.name = "MessageCard"
	card.set_meta(&"author_is_user", is_user)
	card.custom_minimum_size.x = bubble_width
	card.size_flags_horizontal = Control.SIZE_SHRINK_END if is_user else Control.SIZE_SHRINK_BEGIN
	card.add_theme_stylebox_override("panel", _style(USER_BUBBLE if is_user else ASSISTANT_BUBBLE, Color(CYAN.r, CYAN.g, CYAN.b, 0.34) if is_user else Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.38), 18, 1))
	row.add_child(card)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	card.add_child(margin)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 7)
	margin.add_child(body)
	var meta := Label.new()
	meta.name = "MessageSender"
	meta.text = ("Вы" if is_user else Brand.DISPLAY_NAME) + ("  •  " + str(message.get("time", "")) if not str(message.get("time", "")).is_empty() else "")
	meta.add_theme_font_size_override("font_size", 11)
	meta.add_theme_color_override("font_color", CYAN if is_user else ACCENT)
	body.add_child(meta)
	var content := RichTextLabel.new()
	content.name = "MessageContent"
	content.selection_enabled = adaptive
	content.bbcode_enabled = false
	content.fit_content = true
	content.scroll_active = false
	content.custom_minimum_size.x = maxf(176.0, bubble_width - 44.0)
	content.text = str(message.get("content", ""))
	content.add_theme_font_size_override("normal_font_size", 15 if adaptive else 16)
	content.add_theme_color_override("default_color", WHITE)
	body.add_child(content)
	if adaptive:
		content.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_fit_desktop_card(card, content, bubble_width)
	var metadata: Dictionary = message.get("metadata", {})
	if not is_user and str(metadata.get("response_origin", "")) in ["deterministic_ui_greeting", "deterministic_local_math"]:
		var origin := Label.new()
		origin.text = "Точный локальный расчёт • модель не использовалась" if str(metadata.get("response_origin", "")) == "deterministic_local_math" else "Быстрый системный ответ • локальное ядро не использовалось"
		if adaptive:
			origin.clip_text = true
			origin.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			origin.tooltip_text = origin.text
		origin.add_theme_font_size_override("font_size", 10)
		origin.add_theme_color_override("font_color", MUTED)
		body.add_child(origin)
	var message_attachments: Array = message.get("attachments", [])
	if not message_attachments.is_empty():
		var files := HFlowContainer.new()
		files.add_theme_constant_override("h_separation", 6)
		files.add_theme_constant_override("v_separation", 6)
		body.add_child(files)
		for item in message_attachments:
			if not item is Dictionary:
				continue
			var chip := Label.new()
			chip.text = _short_file_name(str(item.get("name", "file")))
			chip.tooltip_text = str(item.get("name", "file"))
			chip.add_theme_font_size_override("font_size", 11)
			chip.add_theme_color_override("font_color", Color(0.78, 0.84, 0.94, 0.94))
			chip.add_theme_stylebox_override("normal", _style(Color(0.03, 0.04, 0.065, 0.72), Color(0.3, 0.35, 0.48, 0.55), 9, 1))
			files.add_child(chip)
	if not is_user:
		_add_feedback_controls(body, message)

func _add_feedback_controls(body: VBoxContainer, message: Dictionary) -> void:
	var message_id := str(message.get("id", ""))
	if message_id.is_empty():
		return
	var feedback: Dictionary = message.get("feedback", {})
	var current_score := int(feedback.get("score", 0))
	var controls := HBoxContainer.new()
	controls.name = "FeedbackControls"
	controls.add_theme_constant_override("separation", 4)
	body.add_child(controls)
	for definition in [
		{"score": 1, "text": "+", "tooltip": "Полезный и правильный ответ"},
		{"score": -1, "text": "−", "tooltip": "Неправильный или бесполезный ответ"}
	]:
		var button := Button.new()
		var score := int(definition.score)
		button.name = "FeedbackPositive" if score > 0 else "FeedbackNegative"
		button.text = str(definition.text)
		button.tooltip_text = str(definition.tooltip)
		button.custom_minimum_size = Vector2(32, 28)
		button.focus_mode = Control.FOCUS_ALL
		button.accessibility_name = str(definition.tooltip)
		_apply_button(button, current_score == score, score < 0, true)
		button.pressed.connect(_on_message_feedback.bind(message_id, score))
		controls.add_child(button)
	var state := str(feedback.get("state", ""))
	if not state.is_empty():
		var state_label := Label.new()
		state_label.text = {
			"recorded": "Оценка сохранена",
			"reviewing": "Анализирую…",
			"awaiting_confirmation": "Разбор готов — требуется подтверждение",
			"accepted": "Личный опыт сохранён",
			"experience_pending": "Оценка подтверждена; запись опыта не подтверждена",
			"experience_unconfirmed": "Оценка сохранена; запись опыта не подтверждена",
			"declined": "Разбор не сохранён",
			"review_failed": "Оценка сохранена, разбор не выполнен"
		}.get(state, "Оценка сохранена")
		state_label.add_theme_font_size_override("font_size", 10)
		state_label.add_theme_color_override("font_color", MUTED)
		controls.add_child(state_label)

func _on_message_feedback(message_id: String, requested_score: int) -> void:
	if feedback_review_busy:
		_set_status("Завершаю текущий разбор оценки…")
		return
	if not pending_feedback_context.is_empty():
		_set_status("Сначала подтвердите или отклоните уже подготовленный разбор")
		return
	var context := chats.feedback_context(message_id)
	if context.is_empty():
		_set_status("Не удалось связать оценку с точным ответом", false, true)
		return
	var current: Dictionary = context.get("feedback", {})
	if str(current.get("state", "")) in ["experience_pending", "experience_unconfirmed"] and int(current.get("score", 0)) != requested_score:
		_set_status("Запись личного опыта не подтверждена. Повторный разбор заблокирован до проверки.", false, true)
		return
	var score := 0 if int(current.get("score", 0)) == requested_score else requested_score
	if score == 0:
		if not chats.set_message_feedback(message_id, 0):
			_set_status("Не удалось отменить оценку ответа", false, true)
			return
		agent.experience.retract_feedback(message_id)
		_force_chat_rerender()
		_set_status("Оценка ответа отменена", true)
		return
	pending_feedback_context = context.duplicate(true)
	pending_feedback_context["message_id"] = message_id
	pending_feedback_score = score
	if score < 0:
		_show_pending_feedback_review()
		feedback_owner_correction.grab_focus.call_deferred()
	else:
		await _run_pending_feedback_review()

func _run_pending_feedback_review(correction: String = "") -> void:
	if pending_feedback_context.is_empty() or feedback_review_busy:
		return
	var message_id := str(pending_feedback_context.get("message_id", ""))
	var score := pending_feedback_score
	var original := pending_feedback_context.duplicate(true)
	var previous := pending_feedback_analysis.duplicate(true)
	if not chats.set_message_feedback(message_id, score, {}, "reviewing"):
		_set_status("Не удалось связать разбор с исходным ответом", false, true)
		return
	feedback_review_busy = true
	pending_feedback_error = ""
	feedback_dialog.get_ok_button().disabled = true
	feedback_reanalyze_button.disabled = true
	feedback_owner_correction.editable = false
	feedback_review_text.text = "Анализирую замечание…"
	_force_chat_rerender()
	_set_status("Локально анализирую оценённый ответ; ничего не изменяю без подтверждения…")
	var analysis := await agent.analyze_user_feedback(str(original.get("prompt", "")), str(original.get("answer", "")),
		score, pending_feedback_note, correction, previous)
	feedback_review_busy = false
	feedback_dialog.get_ok_button().disabled = false
	feedback_reanalyze_button.disabled = false
	feedback_owner_correction.editable = true
	if pending_feedback_context.is_empty() or str(pending_feedback_context.get("message_id", "")) != message_id:
		return
	if not bool(analysis.get("ok", false)):
		pending_feedback_error = str(analysis.get("error", "Разбор не получился")).left(240)
		chats.set_message_feedback(message_id, score, {}, "review_failed")
		_force_chat_rerender()
		_show_pending_feedback_review(correction if not previous.is_empty() else pending_feedback_note)
		return
	# A rejected review is not a new explanation just because confidence changed.
	if not previous.is_empty() and _same_feedback_analysis(previous, analysis):
		pending_feedback_error = "Не удалось найти новую причину: повторён предыдущий разбор."
		chats.set_message_feedback(message_id, score, {}, "review_failed")
		_force_chat_rerender()
		_show_pending_feedback_review(correction)
		return
	pending_feedback_analysis = analysis
	chats.set_message_feedback(message_id, score, {}, "awaiting_confirmation")
	_force_chat_rerender()
	_show_pending_feedback_review()

func _same_feedback_analysis(previous: Dictionary, candidate: Dictionary) -> bool:
	var whitespace := RegEx.new()
	if whitespace.compile("\\s+") != OK:
		return false
	for key in ["summary", "observed", "proposed_lesson"]:
		var left := whitespace.sub(str(previous.get(key, "")).strip_edges(), " ", true)
		var right := whitespace.sub(str(candidate.get(key, "")).strip_edges(), " ", true)
		if left != right:
			return false
	return true

func _reanalyze_pending_feedback() -> void:
	if pending_feedback_score < 0 and not pending_feedback_analysis.is_empty() and not feedback_review_busy:
		await _run_pending_feedback_review(feedback_owner_correction.text.strip_edges().left(500))

func _show_pending_feedback_review(initial_text: String = "") -> void:
	var waiting_note := pending_feedback_score < 0 and pending_feedback_analysis.is_empty()
	var ready := not pending_feedback_analysis.is_empty()
	feedback_owner_correction.text = initial_text
	feedback_heading_label.text = "Что не так с ответом?" if waiting_note else "Разбор оценки ответа"
	feedback_correction_hint.text = "Необязательно. Разбор учтёт твоё замечание." if waiting_note else (
		"Если разбор неверный, уточни почему и нажми «Разобрать заново»." if pending_feedback_score < 0
		else "Можно уточнить, какой личный опыт сохранить.")
	feedback_owner_correction.placeholder_text = "Что не соответствует ответу?" if waiting_note else "Что неверно в разборе?"
	feedback_owner_correction.accessibility_name = feedback_owner_correction.placeholder_text
	feedback_reanalyze_button.visible = ready and pending_feedback_score < 0
	feedback_dialog.cancel_button_text = "Отмена" if not ready else "Не сохранять"
	feedback_dialog.ok_button_text = "Сохранить" if ready else "Разобрать"
	feedback_dialog.get_ok_button().disabled = feedback_review_busy or (ready and not pending_feedback_error.is_empty())
	if not pending_feedback_error.is_empty():
		feedback_review_text.text = "Разбор не получился: " + pending_feedback_error + "\n\nМожно повторить или закрыть окно. Ничего не сохранено в личный опыт."
	elif not ready:
		feedback_review_text.text = "Напиши, что именно неверно или чего не хватило. Программа сверит замечание с исходным вопросом и ответом."
	else:
		var analysis := pending_feedback_analysis
		feedback_review_text.text = "%s\n\nНаблюдение: %s\n\nПредлагаемый личный опыт: %s\n\nНичего не будет сохранено в опыт или обучение без вашего подтверждения." % [
			str(analysis.get("summary", "Разбор готов")), str(analysis.get("observed", "")), str(analysis.get("proposed_lesson", ""))
		]
	if not feedback_dialog.visible:
		feedback_dialog.popup(_feedback_review_bounds())
	_fit_feedback_review_dialog.call_deferred()

func _feedback_review_bounds() -> Rect2i:
	var visible_rect := Rect2i(get_window().get_visible_rect())
	var width := mini(550, maxi(280, visible_rect.size.x - 28))
	var height := mini(354, maxi(210, visible_rect.size.y - 28))
	var desired := Vector2i(width, height)
	return Rect2i(visible_rect.position + (visible_rect.size - desired) / 2, desired)

func _fit_feedback_review_dialog() -> void:
	if not feedback_dialog.visible:
		return
	var desired := _feedback_review_bounds()
	feedback_dialog.size = desired.size
	feedback_dialog.position = desired.position


func _confirm_feedback_learning() -> void:
	if pending_feedback_context.is_empty() or feedback_review_busy:
		return
	if pending_feedback_analysis.is_empty():
		if pending_feedback_score < 0:
			pending_feedback_note = feedback_owner_correction.text.strip_edges().left(500)
		await _run_pending_feedback_review()
		return
	if not pending_feedback_error.is_empty():
		return
	var prompt := str(pending_feedback_context.get("prompt", "")).strip_edges()
	var lesson := str(pending_feedback_analysis.get("proposed_lesson", "")).strip_edges()
	var message_id := str(pending_feedback_context.get("message_id", ""))
	if not bool(pending_feedback_analysis.get("safe_to_save", false)):
		chats.set_message_feedback(message_id, pending_feedback_score, {}, "declined")
		feedback_dialog.hide()
		_clear_pending_feedback()
		_force_chat_rerender()
		_set_status("Core пометил предложение как небезопасное — личный опыт не изменён", false, true)
		return
	var accepted_analysis := pending_feedback_analysis.duplicate(true)
	var correction := feedback_owner_correction.text.strip_edges().left(500)
	if pending_feedback_score > 0 and not correction.is_empty():
		lesson = correction
		accepted_analysis["proposed_lesson"] = correction
		accepted_analysis["lesson_source"] = "owner_correction"
	# Commit the exact review row first. Unknown history outcomes never trigger
	# learning; a later confirmation cannot repeat this transaction automatically.
	var current := chats.feedback_context(message_id)
	if current.is_empty() or current.get("prompt") != pending_feedback_context.get("prompt") or current.get("answer") != pending_feedback_context.get("answer") or current.get("conversation_id") != pending_feedback_context.get("conversation_id"):
		_finish_feedback_commit("Исходный ответ изменился. Личный опыт не изменён.", false)
		return
	var score := pending_feedback_score
	if not chats.set_message_feedback(message_id, score, accepted_analysis, "experience_pending"):
		_finish_feedback_commit("Не удалось записать оценку. Личный опыт не изменён.", false)
		return
	chats.save_all()
	var recorded := chats.feedback_context(message_id).get("feedback", {}) as Dictionary
	if not chats.storage_error.is_empty() or recorded.get("state") != "experience_pending" or recorded.get("score") != score or recorded.get("analysis") != accepted_analysis or not _feedback_history_readback():
		_finish_feedback_commit("Запись оценки не подтверждена. Личный опыт не изменён.", false)
		return
	agent.experience.retract_feedback(message_id)
	if pending_feedback_score < 0:
		agent.experience.record_failure(prompt, "Подтверждённый владельцем feedback: " + lesson, message_id)
	else:
		agent.experience.save_skill({
			"name": "Подтверждённый полезный ответ",
			"goal_pattern": prompt,
			"summary": lesson,
			"steps": [],
			"tools": [],
			"confidence": clampf(float(pending_feedback_analysis.get("confidence", 0.6)), 0.35, 0.9),
			"source_feedback_id": message_id
		})
	# ExperienceStore's older void writer has no commit transaction with chat
	# history. Report success only when the exact active record is readable.
	var saved := _feedback_experience_readback(message_id, score, prompt, lesson)
	var review_recorded := chats.set_message_feedback(message_id, score, accepted_analysis, "accepted" if saved else "experience_unconfirmed")
	if review_recorded:
		chats.save_all()
		review_recorded = chats.storage_error.is_empty() and _feedback_history_readback()
	if not review_recorded:
		_finish_feedback_commit("Запись финального состояния оценки не подтверждена. Не повторяйте автоматически.", false)
		return
	_finish_feedback_commit("Разбор сохранён как личный опыт; веса модели не изменены." if saved else "Оценка сохранена, но запись личного опыта не подтверждена. Не повторяйте автоматически.", saved)

func _feedback_history_readback() -> bool:
	var payload := JSON.stringify({"active_chat_id": chats.active_chat_id, "chats": chats.chats})
	return FileAccess.file_exists(ChatStore.SAVE_PATH) and FileAccess.get_sha256(ChatStore.SAVE_PATH) == payload.sha256_text()

func _feedback_experience_readback(message_id: String, score: int, prompt: String, lesson: String) -> bool:
	var matches := []
	var paths := [ExperienceStore.SKILLS_PATH, ExperienceStore.FAILURES_PATH]
	for path in paths:
		if not FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			return false
		var parsed = JSON.parse_string(file.get_as_text())
		file.close()
		if not parsed is Array:
			return false
		for row in parsed:
			if row is Dictionary and str(row.get("source_feedback_id", "")) == message_id and bool(row.get("active", true)):
				matches.append({"path": path, "row": row})
	if matches.size() != 1:
		return false
	var item: Dictionary = matches[0]
	var row: Dictionary = item.row
	if score < 0:
		return item.path == ExperienceStore.FAILURES_PATH and row.get("task") == prompt and row.get("note") == "Подтверждённый владельцем feedback: " + lesson
	return item.path == ExperienceStore.SKILLS_PATH and row.get("goal_pattern") == prompt and row.get("summary") == lesson

func _finish_feedback_commit(message: String, success: bool) -> void:
	feedback_dialog.hide()
	_clear_pending_feedback()
	_force_chat_rerender()
	_set_status(message, success, not success)

func _decline_feedback_learning() -> void:
	if pending_feedback_context.is_empty() and not feedback_dialog.visible:
		return
	if not pending_feedback_context.is_empty() and (feedback_review_busy or not pending_feedback_analysis.is_empty() or not pending_feedback_error.is_empty()):
		chats.set_message_feedback(str(pending_feedback_context.get("message_id", "")), pending_feedback_score, {}, "declined")
	feedback_dialog.hide()
	_clear_pending_feedback()
	_force_chat_rerender()
	_set_status("Личный опыт не изменён", true)

func _clear_pending_feedback() -> void:
	pending_feedback_context.clear()
	pending_feedback_analysis.clear()
	pending_feedback_score = 0
	pending_feedback_note = ""
	pending_feedback_error = ""
	if is_instance_valid(feedback_owner_correction):
		feedback_owner_correction.clear()

func _force_chat_rerender() -> void:
	var chat_id := chats.active_chat_id
	var previous_scroll := message_scroll.scroll_vertical if message_scroll != null else 0
	var follow_tail := _chat_near_bottom()
	_rendered_chat_id = ""
	_rendered_message_count = 0
	_render_active_chat()
	if not follow_tail:
		_restore_feedback_scroll.call_deferred(chat_id, previous_scroll)

func _restore_feedback_scroll(chat_id: String, position: int) -> void:
	# Allow the replacement cards and deferred tail scroll to settle first.
	await get_tree().process_frame
	await get_tree().process_frame
	if chats.active_chat_id == chat_id and is_instance_valid(message_scroll):
		message_scroll.scroll_vertical = position

func _scroll_messages_to_bottom() -> void:
	if message_scroll == null:
		return
	await get_tree().process_frame
	var bar := message_scroll.get_v_scroll_bar()
	message_scroll.scroll_vertical = int(bar.max_value)

func _open_file_dialog() -> void:
	if not request_busy and not file_processing_busy:
		file_dialog.popup_centered_ratio(0.72)

func _on_files_selected(paths: PackedStringArray) -> void:
	await _ingest_files(paths)

func _on_files_dropped(paths: PackedStringArray) -> void:
	await _ingest_files(paths)

func _attachment_path_key(path: String) -> String:
	var normalized := ProjectSettings.globalize_path(path).simplify_path()
	return normalized.to_lower() if OS.get_name() == "Windows" else normalized

func _ingest_files(paths: PackedStringArray) -> void:
	if request_busy or file_processing_busy or paths.is_empty():
		return
	file_processing_busy = true
	var failures: Array[String] = []
	for path in paths:
		var duplicate := false
		for existing in pending_attachments:
			if _attachment_path_key(str(existing.get("path", ""))) == _attachment_path_key(path):
				duplicate = true
				break
		if duplicate:
			continue
		_set_chat_status("Добавляю файл: %s…" % path.get_file())
		# Keep file selection instant. The actual instruction-aware analysis starts
		# only after Send, when words such as "изучи" are available.
		var item := attachments.describe(path)
		if item.get("ok", false):
			pending_attachments.append(item)
		else:
			failures.append("%s: %s" % [path.get_file(), str(item.get("error", "анализ не выполнен"))])
	_refresh_attachment_bar()
	file_processing_busy = false
	if failures.is_empty():
		var waiting := pending_attachments.any(func(item): return not bool(item.get("analyzed", false)))
		_set_chat_status(("Добавлено вложений: %d • анализ при отправке" if waiting else "Файлы готовы • %d вложений") % pending_attachments.size(), true)
	else:
		_set_chat_status("Не удалось разобрать %d файл(а/ов): %s" % [failures.size(), failures[0]], false, true)

func _short_file_name(value: String) -> String:
	if value.length() <= 34:
		return value
	return value.substr(0, 19) + "…" + value.substr(value.length() - 12)

func _fit_attachment_scroll() -> void:
	if not is_instance_valid(attachment_scroll) or not is_instance_valid(attachment_bar):
		return
	attachment_scroll.visible = not pending_attachments.is_empty()
	if not attachment_scroll.visible:
		attachment_scroll.custom_minimum_size.y = 0
		return
	var viewport_height := get_viewport_rect().size.y
	var cap := clampf(viewport_height * 0.22, 38.0, 120.0)
	# On short windows keep a usable transcript even with six lines of
	# draft text and many attachments. All chips remain reachable by scroll.
	if viewport_height < 500.0 and is_instance_valid(input) and input.size.y >= 90.0:
		cap = minf(cap, 42.0)
	var natural_height := maxf(36.0, attachment_bar.get_combined_minimum_size().y)
	var desired := minf(cap, natural_height)
	if absf(attachment_scroll.custom_minimum_size.y - desired) > 0.5:
		attachment_scroll.custom_minimum_size.y = desired

func _refresh_attachment_bar() -> void:
	if attachment_bar == null:
		return
	for child in attachment_bar.get_children():
		attachment_bar.remove_child(child)
		child.queue_free()
	for item in pending_attachments:
		var chip := Button.new()
		var full_name := str(item.get("name", "file"))
		chip.text = _short_file_name(full_name)
		chip.tooltip_text = "%s\n%s • %s B%s\nНажмите, чтобы убрать вложение" % [
			full_name, item.get("kind", ""), item.get("size", 0),
			" • анализ готов" if bool(item.get("analyzed", false)) else " • ожидает анализа"
		]
		chip.icon = ICON_ATTACH
		chip.custom_minimum_size.y = 36
		_apply_button(chip, false, false, true)
		if is_instance_valid(attachment_scroll):
			chip.custom_minimum_size = Vector2(140, 36)
			chip.add_theme_font_size_override(&"font_size", 12)
			chip.add_theme_constant_override(&"icon_max_width", 18)
			chip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			chip.accessibility_name = full_name
		var target = item
		chip.pressed.connect(func(): pending_attachments.erase(target); _refresh_attachment_bar())
		attachment_bar.add_child(chip)
	_fit_attachment_scroll()
	_fit_attachment_scroll.call_deferred()

func _on_input_gui(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ENTER and not event.shift_pressed:
		get_viewport().set_input_as_handled()
		_submit_current()

func submit_voice_text(text: String) -> void:
	var clean := text.strip_edges()
	if clean.is_empty() or input == null:
		return
	# Dictation is an editable draft, never an automatically submitted request.
	if request_busy or file_processing_busy or not input.editable:
		_set_chat_status("Диктовка не вставлена. Черновик не изменён.")
		return
	var last_line := input.get_line_count() - 1
	input.deselect()
	input.set_caret_line(last_line)
	input.set_caret_column(input.get_line(last_line).length())
	input.insert_text_at_caret(("" if input.text.is_empty() else " ") + clean)
	_set_chat_status("Текст вставлен. Проверьте его перед отправкой.")

func _take_desktop_reply_context() -> String:
	return ""

# Only an exact affirmative single-URL instruction authorizes automatic fetch.
# Complex requests are not rewritten to a different action; their automatic web
# step is skipped and any model-selected tool action is denied by the scoped guard.
func _explicit_url_prefetch(instruction: String) -> bool:
	var urls := public_web.extract_urls(instruction)
	if urls.size() != 1:
		return false
	for command in ["открой ссылку ", "прочитай ссылку ", "прочитай страницу "]:
		if instruction.substr(0, command.length()).to_lower() == command and instruction.substr(command.length()) == urls[0]:
			return true
	return false

func _submit_current(authorized_voice_text := "", voice_origin := "") -> void:
	if request_busy:
		return
	if file_processing_busy:
		_set_status("Сначала заканчиваю локальный анализ вложений…")
		return
	var text := authorized_voice_text.strip_edges() if not authorized_voice_text.is_empty() else input.text.strip_edges()
	if text.is_empty() and pending_attachments.is_empty():
		return
	# Validate local file availability before clearing the unsent draft.
	for item: Dictionary in pending_attachments:
		var path := str(item.get("path", ""))
		var probe := FileAccess.open(path, FileAccess.READ) if not path.is_empty() else null
		if probe == null:
			_set_chat_status("Файл недоступен: %s. Уберите или прикрепите заново. Черновик сохранён." % str(item.get("name", path.get_file())), false, true)
			return
		probe.close()
	var submitted_live_token := ""
	if voice_origin == "voice_live":
		var source_overlay := get_node_or_null("VoiceOverlay")
		if source_overlay != null and source_overlay.has_method("live_response_token"):
			submitted_live_token = str(source_overlay.call("live_response_token"))
		if submitted_live_token.is_empty() or authorized_voice_text.is_empty():
			return
	var scoped_chat := not authorized_voice_text.is_empty() or not (text == "/ollama" or text.begins_with("/ollama "))
	var desktop := has_method("_uses_violet_desktop") and bool(call("_uses_violet_desktop"))
	_begin_composer_request(desktop and scoped_chat)
	var cancel_token := _composer_request_cancel
	AuroraVoice.stop()
	input.clear()
	var shown := text
	if shown.is_empty():
		shown = "Проанализируй прикреплённые файлы."
	var attachment_copy := pending_attachments.duplicate(true)
	var reply_context := _take_desktop_reply_context()
	var submitted_metadata: Dictionary = {} if reply_context.is_empty() else {"reply_quote": reply_context}
	if authorized_voice_text.is_empty():
		submitted_metadata["input_origin"] = "attachments_only" if text.is_empty() else "typed"
	else:
		submitted_metadata["input_origin"] = "voice_live" if voice_origin == "voice_live" else "voice_mic"
	var explicit_helper := authorized_voice_text.is_empty() and (shown == "/ollama" or shown.begins_with("/ollama "))
	if explicit_helper:
		submitted_metadata["response_origin"] = "optional_local_ollama_prompt"
	var submitted_chat_id := chats.active_chat_id
	var submitted_message_id := chats.add_message("user", shown, attachment_copy, submitted_metadata, submitted_chat_id)
	user_message_submitted.emit(shown)
	pending_attachments.clear()
	_refresh_attachment_bar()
	_refresh_chat_list()
	_render_active_chat()
	_scroll_messages_to_bottom.call_deferred()
	# An explicit text command does not pass through web, agents or memory.
	if explicit_helper:
		await _submit_explicit_ollama(shown.trim_prefix("/ollama").strip_edges(), not attachment_copy.is_empty() or not reply_context.is_empty(), submitted_chat_id)
		return
	var work_state := "AI_READING" if not attachment_copy.is_empty() else "AI_WORKING"
	ai_working_started.emit(work_state)
	AuroraVoice.set_ai_working(true, work_state)
	if not attachment_copy.is_empty():
		_set_status("Локально разбираю вложения по вашей команде…")
		var failed_files: Array[String] = []
		for i in range(attachment_copy.size()):
			var path := str(attachment_copy[i].get("path", ""))
			if path.is_empty():
				continue
			_record_composer_activity("Читаю файл: " + path.get_file())
			var analyzed := await attachments.analyze(path, shown, false)
			if _composer_cancel_check(cancel_token):
				_finish_stopped_composer(true)
				return
			if bool(analyzed.get("ok", false)) and bool(analyzed.get("analyzed", false)):
				attachment_copy[i] = analyzed
			else:
				# The file may have vanished between preflight and analysis.
				# Never substitute a previously captured stale excerpt.
				attachment_copy[i]["content"] = ""
				attachment_copy[i]["analyzed"] = false
				attachment_copy[i]["warnings"] = [str(analyzed.get("analysis_error", analyzed.get("error", "Файл не обработан")))]
				failed_files.append(path.get_file())
		chats.update_message_attachments(submitted_chat_id, submitted_message_id, attachment_copy)
		if not failed_files.is_empty():
			var failure := "Не удалось прочитать вложения: %s. Прикрепите их заново и повторите запрос." % ", ".join(failed_files)
			chats.add_message("assistant", failure, [], {"response_origin":"attachment_error"}, submitted_chat_id)
			if chats.active_chat_id == submitted_chat_id:
				_render_active_chat()
				_refresh_chat_list()
			AuroraVoice.set_ai_working(false)
			ai_working_finished.emit()
			request_busy = false
			_set_status(failure, false, true)
			return
	_set_status("%s думает…" % Brand.DISPLAY_NAME)
	var web_result: Dictionary
	var urls := public_web.extract_urls(shown)
	var url_tools_blocked := not urls.is_empty() and not _explicit_url_prefetch(shown)
	if url_tools_blocked:
		web_result = {"handled": true, "context": "\nСсылки из текущего текста не открывались. Для чтения страницы требуется отдельная явная команда."}
	elif public_web.has_method("process_user_message_tracked"):
		web_result = await public_web.call("process_user_message_tracked", shown, _record_web_activity)
	else:
		web_result = await public_web.process_user_message(shown)
	if _composer_cancel_check(cancel_token):
		_finish_stopped_composer(true)
		return
	var web_context := str(web_result.get("context", "")) if bool(web_result.get("handled", false)) else ""
	var task := shown + attachments.build_context(attachment_copy) + web_context
	var quoted_context: Array = []
	if not reply_context.is_empty():
		# The quoted answer is prior assistant context, not part of the user task
		# consumed by the planner, intent routing or durable task memory.
		quoted_context = agent._active_chat_context()
		quoted_context.append({"role": "assistant", "content": "Выбранный предыдущий ответ:\n" + reply_context})
	var answer := _fast_local_reply(shown, attachment_copy) if reply_context.is_empty() else ""
	var response_origin := "deterministic_ui_greeting" if not answer.is_empty() else "aurorafox_core"
	# Only a fresh, self-contained request may bypass ordinary context routing.
	var submitted_rows: Array = chats.get_chat(submitted_chat_id).get("messages", [])
	if answer.is_empty() and attachment_copy.is_empty() and reply_context.is_empty() and urls.is_empty() and not bool(web_result.get("handled", false)) and submitted_rows.size() == 1 and str(submitted_rows[0].get("id", "")) == submitted_message_id:
		answer = _bounded_local_math_reply(shown)
		if not answer.is_empty():
			response_origin = "deterministic_local_math"
	var core_failed := false
	var core_startup_failed := false
	var core_unavailable := false
	if answer.is_empty():
		var stop_check := Callable(self, "_composer_cancel_check").bind(cancel_token) if not cancel_token.is_empty() else Callable()
		var execution_guard := Callable(self, "_composer_execution_guard").bind(cancel_token) if stop_check.is_valid() else Callable()
		if url_tools_blocked:
			execution_guard = func(stage: String, details: Dictionary):
				if stage == "before_tool":
					return {"allowed": false, "reason": "explicit_url_permission_required"}
				return _composer_execution_guard(stage, details, cancel_token)
		if execution_guard.is_valid():
			answer = await agent.run_task_scoped(task, quoted_context, execution_guard, stop_check)
		else:
			answer = await agent.run_task(task, quoted_context)
	if url_tools_blocked and answer == AgentCore.EXECUTION_CONTROL_PREFIX + "explicit_url_permission_required":
		answer = "Ссылку не открывал. Если нужно прочитать её содержимое, напишите «открой ссылку» и сам адрес отдельным сообщением."
		response_origin = "url_permission_required"
	if _composer_cancel_check(cancel_token):
		_finish_stopped_composer(true)
		return
	if answer.begins_with("Ошибка модели:"):
		core_failed = true
		var core_error := answer.trim_prefix("Ошибка модели:").strip_edges()
		core_startup_failed = _is_core_startup_failure(core_error)
		core_unavailable = _is_core_unavailable(core_error)
		if core_startup_failed:
			response_origin = "core_startup_status"
		elif core_unavailable:
			response_origin = "core_unavailable"
		else:
			response_origin = "core_request_error"
		if core_startup_failed and not core_recovery_busy:
			# Startup recovery is independent of this failed request. ADR-0003
			# forbids retrying or relaunching a request that missed its deadline.
			ai.retry_core_now()
			core_recovery_busy = true
			call_deferred("_recover_core_background")
		answer = _core_failure_message(core_error)
	AuroraVoice.set_ai_working(false)
	ai_working_finished.emit()
	var runtime := ai.runtime_info()
	var saved_response_id := chats.add_message("assistant", answer, [], {
		"response_origin": response_origin,
		"runtime": "local_exact_math" if response_origin == "deterministic_local_math" else str(runtime.get("runtime", "AuroraFox Core")),
		"active_model": "" if response_origin == "deterministic_local_math" else str(runtime.get("last_model_path", runtime.get("model_path", ""))).get_file(),
		"app_version": _current_version(),
		"core_failed": core_failed,
		"composer_activity": _composer_activity_steps.duplicate()
	}, submitted_chat_id)
	if saved_response_id.is_empty():
		request_busy = false
		_set_status("Ответ не сохранён: исходный чат больше недоступен.", false, true)
		return
	if chats.active_chat_id == submitted_chat_id: _render_active_chat()
	_refresh_chat_list()
	if core_failed:
		if core_startup_failed:
			_set_status("Текстовый интерфейс готов • Core запускается в фоне • зарегистрировано инструментов: %d • локальных записей памяти: %d" % [tools.tools.size(), memory.memory.size()])
		elif core_unavailable:
			_set_status("Встроенный AI недоступен • текстовый интерфейс работает")
		else:
			_set_status("Последний запрос к Core завершился ошибкой • повторите сообщение")
	elif response_origin == "url_permission_required":
		_set_status("Ссылка не открывалась • требуется явная команда")
	elif response_origin == "deterministic_local_math":
		_set_status("Точный локальный расчёт • модель не использовалась", true)
	elif response_origin == "deterministic_ui_greeting":
		# A canned greeting does not establish that the local backend can answer.
		_set_status("Быстрый системный ответ • локальное ядро не использовалось" if ai.is_available()
			else "Быстрый системный ответ • встроенный AI недоступен")
	else:
		_set_status("Ответ получен от локального ядра", true)
	if chats.active_chat_id == submitted_chat_id: assistant_response_ready.emit(answer)
	var voice_overlay := get_node_or_null("VoiceOverlay")
	if not core_failed and chats.active_chat_id == submitted_chat_id:
		if voice_origin == "voice_live":
			if voice_overlay != null and voice_overlay.has_method("matches_live_response") and bool(voice_overlay.call("matches_live_response", submitted_live_token, submitted_chat_id)):
				AuroraVoice.say_explicit(answer)
		else:
			AuroraVoice.say(answer)
	request_busy = false

func _submit_explicit_ollama(question: String, has_extra_context: bool, submitted_chat_id := "") -> void:
	var target_chat_id: String = submitted_chat_id if not submitted_chat_id.is_empty() else chats.active_chat_id
	if target_chat_id.is_empty() or chats.get_chat(target_chat_id).is_empty():
		request_busy = false
		return
	_set_status("Проверяю дополнительную локальную модель Ollama…")
	var result := {"ok": false, "error": "Команда /ollama не принимает вложения или цитаты."} if has_extra_context else await ai.request_explicit_ollama_chat(question)
	var ok := bool(result.get("ok", false))
	var answer := str(result.get("content", "")) if ok else str(result.get("error", "Локальная Ollama недоступна."))
	var saved_response_id := chats.add_message("assistant", answer, [], {
		"response_origin": "optional_local_ollama" if ok else "optional_local_ollama_unavailable",
		"runtime": "Ollama (локально)",
		"active_model": str(result.get("model", "")),
		"app_version": _current_version(),
		"core_failed": not ok
	}, target_chat_id)
	if saved_response_id.is_empty():
		request_busy = false
		_set_status("Ответ не сохранён: исходный чат больше недоступен.", false, true)
		return
	if chats.active_chat_id == target_chat_id:
		_render_active_chat()
		_set_status("Ответ получен от дополнительной локальной модели Ollama" if ok else "Запрос к локальной Ollama не выполнен", ok)
		assistant_response_ready.emit(answer)
		if ok: AuroraVoice.say(answer)
	_refresh_chat_list()
	request_busy = false

func _is_core_startup_failure(error: String) -> bool:
	var lower := error.to_lower()
	return lower.begins_with("aurorafox core продолжает подготовку") \
		or lower.begins_with("aurorafox core не успел подготовиться") \
		or lower.begins_with("aurorafox core занят подготовкой") \
		or lower.begins_with("фоновая подготовка aurorafox core") \
		or lower.begins_with("не удалось запустить встроенный aurorafox core engine") \
		or lower.begins_with("aurorafox core engine завершился во время загрузки")

func _is_core_unavailable(error: String) -> bool:
	var lower := error.to_lower()
	return lower.begins_with("встроенный aurorafox core отсутствует") \
		or lower.begins_with("встроенный aurorafox core engine отсутствует") \
		or lower == "локальная модель aurorafox не установлена" \
		or lower == "локальный core backend пока не подключён на этой платформе" \
		or lower == "desktop core runtime is windows-only" \
		or lower == "встроенное ядро aurorafox недоступно в этой android-сборке" \
		or lower == "встроенный inference runtime не включен" \
		or lower == "local android llm runtime unavailable" \
		or lower == "local runtime unavailable"

func _core_failure_message(error: String) -> String:
	if _is_core_startup_failure(error):
		return "Встроенный AI ещё запускается в фоне. Сообщение сохранено; повторите его через несколько секунд — устанавливать или настраивать ничего не нужно."
	if _is_core_unavailable(error):
		return "Встроенный AI недоступен в текущей установке. Ваше сообщение осталось в чате."
	if error.begins_with("Core request deadline:"):
		return "Встроенный AI не успел ответить вовремя. Сообщение сохранено; попробуйте повторить запрос."
	return "Не удалось получить ответ от встроенного AI. Сообщение сохранено; попробуйте повторить запрос."

func _recover_core_background() -> void:
	var result := await ai.warmup()
	core_recovery_busy = false
	if bool(result.get("ok", false)):
		_set_status("Движок запущен • ответ не проверен")
	else:
		_set_status("Текстовый режим доступен • локальное ядро продолжит восстановление при следующем запросе")

func _bounded_local_math_reply(text: String) -> String:
	return preload("res://scripts/local_exact_math.gd").reply(text)

func _fast_local_reply(text: String, attachment_copy: Array) -> String:
	if not attachment_copy.is_empty():
		return ""
	var normalized := text.to_lower().strip_edges()
	while normalized.ends_with("!") or normalized.ends_with(".") or normalized.ends_with(","):
		normalized = normalized.substr(0, normalized.length() - 1).strip_edges()
	if normalized in ["привет", "здравствуй", "здравствуйте", "добрый день", "добрый вечер", "доброе утро", "hello", "hi"]:
		return "Привет, чем могу помочь?"
	return ""

func _show_tools_info() -> void:
	_cancel_chat_edit()
	var settings_panel := get_node_or_null("SettingsOverlay")
	if settings_panel != null and settings_panel.has_method("show_settings"):
		settings_panel.call("show_settings")
