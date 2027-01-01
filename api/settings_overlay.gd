class_name AuroraApiSettingsOverlay
extends Node

signal personal_session_changed(state: Dictionary)
signal personal_memory_changed(items: Array)
signal personal_request_failed(message: String)

const PERSONAL_SESSION_PATH := "user://personal_session.json"
const DEFAULT_PUBLIC_API_URL := "https://api.aurorafox.ru"
const PERSONAL_REQUEST_TIMEOUT := 12.0
const MAX_VISIBLE_MEMORY_ROWS := 30

var manager: AuroraApiGatewayManager
const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
var popup: Window
var status_label: Label
var url_label: Label
var enabled_toggle: CheckButton
var port_box: SpinBox
var key_name: LineEdit
var token_output: LineEdit
var keys_box: VBoxContainer

var _personal_session: Dictionary = {}
var _personal_memory_cache: Array = []
var _personal_busy := false
var _personal_delete_pending := false
var _last_personal_error := ""

var personal_page: VBoxContainer
var personal_status_label: Label
var personal_form: VBoxContainer
var personal_email: LineEdit
var personal_password: LineEdit
var personal_login_button: Button
var personal_guest_button: Button
var personal_session_actions: HFlowContainer
var personal_refresh_button: Button
var personal_migrate_button: Button
var personal_logout_button: Button
var personal_memory_status: Label
var personal_memory_box: VBoxContainer

const BG := Color(0.025, 0.03, 0.05, 0.995)
const SURFACE := Color(0.055, 0.065, 0.10, 0.98)
const BORDER := Color(0.34, 0.39, 0.55, 0.55)
const ACCENT := Color("a98aff")
const CYAN := Color("45d8ff")
const GREEN := Color("64ff9d")
const WHITE := Color("f3f6ff")
const MUTED := Color("8d98ad")
const WARNING := Color("ffbd75")

func _ready() -> void:
	_load_personal_session()
	call_deferred("_bootstrap")

func _bootstrap() -> void:
	await get_tree().process_frame
	manager = get_parent().get_node_or_null("ApiGatewayManager") as AuroraApiGatewayManager
	if OS.get_name() != "Android" and manager != null:
		_build_popup()
		_inject_settings_button()
		manager.status_changed.connect(_on_status_changed)
		manager.key_created.connect(_on_key_created)
		_refresh()
	await get_tree().process_frame
	_inject_personal_settings_page()
	if not personal_session_changed.is_connected(_on_personal_session_changed):
		personal_session_changed.connect(_on_personal_session_changed)
	if not personal_memory_changed.is_connected(_on_personal_memory_changed):
		personal_memory_changed.connect(_on_personal_memory_changed)
	if not personal_request_failed.is_connected(_on_personal_request_failed):
		personal_request_failed.connect(_on_personal_request_failed)
	personal_session_changed.emit(personal_state())
	if str(_personal_session.get("kind", "")) == "account" and _access_needs_refresh():
		call_deferred("_refresh_personal_session_background")

func _inject_personal_settings_page() -> void:
	var settings = get_parent().get_node_or_null("SettingsOverlay")
	if settings == null:
		return
	var pages = settings.get("page_stack")
	if not pages is TabContainer:
		return
	if pages.find_child("SettingsPage_account", false, false) != null:
		personal_page = _settings_page_box(pages.find_child("SettingsPage_account", false, false))
		_refresh_personal_ui()
		return

	var nav_indices = settings.get("nav_indices")
	if not nav_indices is Dictionary:
		return
	if _is_mobile_layout():
		var mobile = settings.get("mobile_nav")
		if mobile is OptionButton:
			var selector := mobile as OptionButton
			selector.add_item("Аккаунт и память")
			selector.set_item_metadata(selector.item_count - 1, "account")
	else:
		var settings_popup = settings.get("popup")
		var nav = settings_popup.find_child("SettingsNavigation", true, false) if settings_popup is Window else null
		if nav is Container and settings.has_method("_add_nav_button"):
			settings.call("_add_nav_button", nav, "account", "Аккаунт и память")

	if not settings.has_method("_page"):
		return
	var page = settings.call(
		"_page",
		"account",
		"Аккаунт и память",
		"Личная сессия и синхронизация памяти."
	)
	if not page is VBoxContainer:
		return
	personal_page = page as VBoxContainer
	_build_personal_page(personal_page)
	_refresh_personal_ui()

func _settings_page_box(page_node: Node) -> VBoxContainer:
	if page_node == null:
		return null
	for child in page_node.find_children("*", "VBoxContainer", true, false):
		return child as VBoxContainer
	return null

func _build_personal_page(page: VBoxContainer) -> void:
	var session_card := _personal_card(
		page,
		"Личная сессия",
		"Гостевая сессия хранится отдельно от аккаунта."
	)
	personal_status_label = Label.new()
	personal_status_label.name = "PersonalSessionStatus"
	personal_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	personal_status_label.add_theme_color_override("font_color", MUTED)
	session_card.add_child(personal_status_label)

	personal_form = VBoxContainer.new()
	personal_form.name = "PersonalLoginForm"
	personal_form.add_theme_constant_override("separation", 8)
	session_card.add_child(personal_form)

	personal_email = LineEdit.new()
	personal_email.name = "PersonalEmail"
	personal_email.placeholder_text = "Электронная почта"
	personal_email.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	personal_email.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	personal_form.add_child(personal_email)

	personal_password = LineEdit.new()
	personal_password.name = "PersonalPassword"
	personal_password.placeholder_text = "Пароль"
	personal_password.secret = true
	personal_password.secret_character = "•"
	personal_password.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	personal_password.text_submitted.connect(_on_personal_password_submitted)
	personal_form.add_child(personal_password)

	var login_actions := HFlowContainer.new()
	login_actions.add_theme_constant_override("h_separation", 8)
	login_actions.add_theme_constant_override("v_separation", 8)
	personal_form.add_child(login_actions)
	personal_login_button = _button("Войти", true)
	personal_login_button.name = "PersonalLoginButton"
	personal_login_button.pressed.connect(_login_from_ui)
	login_actions.add_child(personal_login_button)
	personal_guest_button = _button("Продолжить как гость")
	personal_guest_button.name = "PersonalGuestButton"
	personal_guest_button.pressed.connect(_guest_from_ui)
	login_actions.add_child(personal_guest_button)

	var offline_hint := Label.new()
	offline_hint.text = "Локальный ИИ, файлы и память доступны без входа. Для синхронизации нужен интернет."
	offline_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	offline_hint.add_theme_font_size_override("font_size", 12)
	offline_hint.add_theme_color_override("font_color", MUTED)
	personal_form.add_child(offline_hint)

	personal_session_actions = HFlowContainer.new()
	personal_session_actions.name = "PersonalSessionActions"
	personal_session_actions.add_theme_constant_override("h_separation", 8)
	personal_session_actions.add_theme_constant_override("v_separation", 8)
	session_card.add_child(personal_session_actions)
	personal_refresh_button = _button("Обновить личную память", true)
	personal_refresh_button.name = "PersonalMemoryRefreshButton"
	personal_refresh_button.pressed.connect(_refresh_memories_from_ui)
	personal_session_actions.add_child(personal_refresh_button)
	personal_migrate_button = _button("Перенести гостевые данные")
	personal_migrate_button.name = "PersonalMigrateGuestButton"
	personal_migrate_button.pressed.connect(_retry_migration_from_ui)
	personal_session_actions.add_child(personal_migrate_button)
	personal_logout_button = _button("Выйти на этом устройстве")
	personal_logout_button.name = "PersonalLogoutButton"
	personal_logout_button.pressed.connect(_logout_from_ui)
	personal_session_actions.add_child(personal_logout_button)

	var memory_card := _personal_card(
		page,
		"Личная память",
		"Здесь только память текущего аккаунта или гостя, отдельно от общей базы знаний."
	)
	personal_memory_status = Label.new()
	personal_memory_status.name = "PersonalMemoryStatus"
	personal_memory_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	personal_memory_status.add_theme_color_override("font_color", MUTED)
	memory_card.add_child(personal_memory_status)
	personal_memory_box = VBoxContainer.new()
	personal_memory_box.name = "PersonalMemoryList"
	personal_memory_box.add_theme_constant_override("separation", 7)
	memory_card.add_child(personal_memory_box)

func _personal_card(parent: VBoxContainer, title_text: String, subtitle_text: String) -> VBoxContainer:
	var settings := get_parent().get_node_or_null("SettingsOverlay") as AuroraSettingsOverlay
	if settings != null:
		return settings._add_card(parent, title_text, subtitle_text)
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _style(SURFACE, Color(0.25, 0.30, 0.43, 0.54), 16))
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 14)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 9)
	margin.add_child(box)
	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 17)
	title.add_theme_color_override("font_color", WHITE)
	box.add_child(title)
	var subtitle := Label.new()
	subtitle.text = subtitle_text
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.add_theme_font_size_override("font_size", 12)
	subtitle.add_theme_color_override("font_color", MUTED)
	box.add_child(subtitle)
	return box

func _refresh_personal_ui() -> void:
	if personal_status_label == null:
		return
	var state := personal_state()
	var kind := str(state.get("kind", ""))
	var signed_in := bool(state.get("signed_in", false))
	personal_form.visible = not signed_in
	personal_session_actions.visible = signed_in
	personal_migrate_button.visible = kind == "account" and bool(state.get("pending_guest_migration", false))
	if kind == "account":
		var account: Dictionary = state.get("account", {})
		var display_name := str(account.get("display_name", "")).strip_edges()
		var email := str(account.get("email", "")).strip_edges()
		personal_status_label.text = "Аккаунт: %s%s" % [display_name if not display_name.is_empty() else email, " • " + email if not display_name.is_empty() and display_name != email else ""]
		personal_status_label.add_theme_color_override("font_color", GREEN)
	elif kind == "guest":
		var guest_id := str(state.get("guest_id", ""))
		personal_status_label.text = "Гостевая личная сессия • %s" % (guest_id.substr(0, 8) if not guest_id.is_empty() else "активна")
		personal_status_label.add_theme_color_override("font_color", CYAN)
	else:
		personal_status_label.text = "Вход не выполнен. Локальные функции TRENVOQ AI доступны без аккаунта."
		personal_status_label.add_theme_color_override("font_color", MUTED)
	var last_error := str(state.get("last_error", "")).strip_edges()
	if not last_error.is_empty():
		personal_status_label.text += "\n" + last_error
		personal_status_label.add_theme_color_override("font_color", WARNING)
	_render_personal_memories()

func _render_personal_memories() -> void:
	if personal_memory_box == null or personal_memory_status == null:
		return
	for child in personal_memory_box.get_children():
		child.queue_free()
	var state := personal_state()
	if not bool(state.get("signed_in", false)):
		personal_memory_status.text = "Войди в аккаунт или продолжи как гость, чтобы увидеть синхронизируемую личную память."
		return
	var items := personal_memory_cache()
	if items.is_empty():
		personal_memory_status.text = "Личная синхронизируемая память пока пуста или ещё не загружена."
		return
	personal_memory_status.text = "Записей: %d%s" % [items.size(), " • показаны последние %d" % MAX_VISIBLE_MEMORY_ROWS if items.size() > MAX_VISIBLE_MEMORY_ROWS else ""]
	var visible_count := mini(MAX_VISIBLE_MEMORY_ROWS, items.size())
	for i in range(visible_count):
		var item = items[i]
		if item is Dictionary:
			_add_personal_memory_row(item)

func _add_personal_memory_row(item: Dictionary) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _style(Color(0.030, 0.036, 0.060, 0.96), Color(0.21, 0.27, 0.40, 0.50), 12))
	personal_memory_box.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 10)
	panel.add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	margin.add_child(row)
	var text := Label.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.text = _personal_memory_preview(item.get("payload", null))
	text.tooltip_text = text.text
	row.add_child(text)
	var remove := _button("Удалить запись личной памяти")
	remove.name = "PersonalMemoryRemoveButton"
	remove.disabled = _personal_busy or _personal_delete_pending
	if not remove.has_meta(&"settings_action_label"):
		remove.custom_minimum_size.x = 88
	var entity_id := str(item.get("entity_id", ""))
	var revision := int(item.get("revision", 0))
	var payload = item.get("payload", {})
	remove.pressed.connect(func(): _request_personal_memory_delete(entity_id, revision, payload, remove))
	row.add_child(remove)

func _personal_memory_preview(payload: Variant) -> String:
	if payload is Dictionary:
		var data := payload as Dictionary
		for key in ["content", "text", "memory", "title", "value"]:
			var candidate := str(data.get(key, "")).strip_edges()
			if not candidate.is_empty():
				return candidate.substr(0, 260)
		return JSON.stringify(data).substr(0, 260)
	if payload is Array:
		return JSON.stringify(payload).substr(0, 260)
	var text := str(payload).strip_edges()
	return text.substr(0, 260) if not text.is_empty() else "Личная запись памяти"

func _set_personal_controls_busy(value: bool) -> void:
	for control in [personal_login_button, personal_guest_button, personal_refresh_button, personal_migrate_button, personal_logout_button]:
		if control is BaseButton:
			(control as BaseButton).disabled = value or _personal_delete_pending
	if is_instance_valid(personal_memory_box):
		for row_button in personal_memory_box.find_children("PersonalMemoryRemoveButton*", "Button", true, false):
			(row_button as Button).disabled = value or _personal_delete_pending

func _on_personal_password_submitted(_text: String) -> void:
	await _login_from_ui()

func _login_from_ui() -> void:
	if _personal_delete_pending: return
	if personal_email == null or personal_password == null:
		return
	_set_personal_controls_busy(true)
	var result := await login_personal(personal_email.text, personal_password.text)
	personal_password.text = ""
	if bool(result.get("ok", false)):
		await fetch_personal_memories()
	_set_personal_controls_busy(false)
	_refresh_personal_ui()

func _guest_from_ui() -> void:
	if _personal_delete_pending: return
	_set_personal_controls_busy(true)
	var result := await enter_guest()
	if bool(result.get("ok", false)):
		await fetch_personal_memories()
	_set_personal_controls_busy(false)
	_refresh_personal_ui()

func _refresh_memories_from_ui() -> void:
	if _personal_delete_pending: return
	_set_personal_controls_busy(true)
	await fetch_personal_memories()
	_set_personal_controls_busy(false)
	_refresh_personal_ui()

func _retry_migration_from_ui() -> void:
	if _personal_delete_pending: return
	_set_personal_controls_busy(true)
	var result := await retry_guest_migration()
	if bool(result.get("ok", false)):
		await fetch_personal_memories()
	_set_personal_controls_busy(false)
	_refresh_personal_ui()

func _logout_from_ui() -> void:
	if _personal_delete_pending: return
	_set_personal_controls_busy(true)
	await logout_personal()
	_set_personal_controls_busy(false)
	_refresh_personal_ui()

# Use the existing in-Settings confirmation, with no new popup. Reject a
# stale row or changed local session instead of deleting a different account's data.
func _request_personal_memory_delete(entity_id: String, revision: int, payload: Variant, button: Button) -> void:
	var settings := get_parent().get_node_or_null("SettingsOverlay") as AuroraSettingsOverlay
	if settings == null or not is_instance_valid(button) or button.disabled or not button.is_visible_in_tree() or _personal_busy or _personal_delete_pending or not bool(personal_state().get("signed_in", false)):
		return
	var expected_session := _personal_session.duplicate(true)
	var expected_payload = payload.duplicate(true) if payload is Dictionary or payload is Array else payload
	settings._confirm_action("Удаление записи личной памяти", "Удалить эту запись из синхронизируемой личной памяти? Это действие затронет текущую личную сессию.", func():
		if not is_instance_valid(button) or button.disabled or _personal_busy or _personal_delete_pending or _personal_session != expected_session:
			return
		var current := _personal_memory_cache.any(func(item): return item is Dictionary and str(item.get("entity_id", "")) == entity_id and int(item.get("revision", -1)) == revision and item.get("payload", null) == expected_payload)
		if not current: return
		await _delete_memory_from_ui(entity_id, revision, expected_payload, button)
	, Callable(), "Удалить запись")

func _delete_memory_from_ui(entity_id: String, revision: int, payload: Variant, button: Button) -> void:
	_personal_delete_pending = true
	_set_personal_controls_busy(true)
	button.disabled = true
	await delete_personal_memory(entity_id, revision, payload)
	_personal_delete_pending = false
	_set_personal_controls_busy(_personal_busy)
	# The async request can emit a refresh and retire the original row.
	# Rebuild from current cache rather than touching that former button.
	_refresh_personal_ui()

func _on_personal_session_changed(_state: Dictionary) -> void:
	_refresh_personal_ui()

func _on_personal_memory_changed(_items: Array) -> void:
	_refresh_personal_ui()

func _on_personal_request_failed(_message: String) -> void:
	_refresh_personal_ui()

func _is_mobile_layout() -> bool:
	return OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))

func personal_base_url() -> String:
	var configured := OS.get_environment("AURORAFOX_PUBLIC_URL").strip_edges()
	if configured.is_empty():
		configured = str(ProjectSettings.get_setting("aurorafox/api/public_url", DEFAULT_PUBLIC_API_URL)).strip_edges()
	if configured.is_empty():
		configured = DEFAULT_PUBLIC_API_URL
	while configured.ends_with("/"):
		configured = configured.left(configured.length() - 1)
	return configured

func personal_busy() -> bool:
	return _personal_busy

func personal_state() -> Dictionary:
	var kind := str(_personal_session.get("kind", ""))
	var account: Dictionary = {}
	var raw_account = _personal_session.get("account", {})
	if raw_account is Dictionary:
		account = raw_account.duplicate(true)
	return {
		"kind": kind,
		"signed_in": kind in ["account", "guest"],
		"account": account,
		"guest_id": str(_personal_session.get("guest_id", "")),
		"device_id": str(_personal_session.get("device_id", "")),
		"access_expires_at": int(_personal_session.get("access_expires_at", 0)),
		"refresh_expires_at": int(_personal_session.get("refresh_expires_at", 0)),
		"pending_guest_migration": not str(_personal_session.get("pending_guest_token", "")).is_empty(),
		"last_error": _last_personal_error,
		"memory_items": _personal_memory_cache.size(),
		"service": personal_base_url()
	}

func personal_memory_cache() -> Array:
	return _personal_memory_cache.duplicate(true)

func login_personal(email: String, password: String) -> Dictionary:
	if _personal_busy:
		return {"ok": false, "error": "Операция аккаунта уже выполняется"}
	var clean_email := email.strip_edges()
	if clean_email.is_empty() or password.is_empty():
		return {"ok": false, "error": "Укажи e-mail и пароль"}
	_personal_busy = true
	var previous_guest := ""
	if str(_personal_session.get("kind", "")) == "guest":
		previous_guest = str(_personal_session.get("guest_token", ""))
	elif not str(_personal_session.get("pending_guest_token", "")).is_empty():
		previous_guest = str(_personal_session.get("pending_guest_token", ""))
	var response := await _request_json(
		"/v1/auth/login",
		HTTPClient.METHOD_POST,
		{
			"email": clean_email,
			"password": password,
			"device_name": _device_name(),
			"platform": _platform_name()
		}
	)
	if not bool(response.get("ok", false)):
		_personal_busy = false
		return _personal_failure(response)
	var data: Dictionary = response.get("data", {})
	_personal_session = {
		"kind": "account",
		"account": data.get("account", {}),
		"access_token": str(data.get("access_token", "")),
		"access_expires_at": int(data.get("access_expires_at", 0)),
		"refresh_token": str(data.get("refresh_token", "")),
		"refresh_expires_at": int(data.get("refresh_expires_at", 0)),
		"session_id": str(data.get("session_id", "")),
		"device_id": str(data.get("device_id", ""))
	}
	if not previous_guest.is_empty():
		var migration := await _request_json(
			"/v1/account/migrate-guest",
			HTTPClient.METHOD_POST,
			{"guest_token": previous_guest},
			str(_personal_session.get("access_token", ""))
		)
		if not bool(migration.get("ok", false)):
			_personal_session["pending_guest_token"] = previous_guest
	_save_personal_session()
	_last_personal_error = ""
	_personal_busy = false
	personal_session_changed.emit(personal_state())
	return {"ok": true, "state": personal_state()}

func enter_guest() -> Dictionary:
	if _personal_busy:
		return {"ok": false, "error": "Операция аккаунта уже выполняется"}
	if str(_personal_session.get("kind", "")) == "account":
		return {"ok": false, "error": "Сначала выйди из аккаунта на этом устройстве"}
	if str(_personal_session.get("kind", "")) == "guest" and not str(_personal_session.get("guest_token", "")).is_empty():
		return {"ok": true, "state": personal_state()}
	_personal_busy = true
	var response := await _request_json(
		"/v1/auth/guest",
		HTTPClient.METHOD_POST,
		{"device_name": _device_name(), "platform": _platform_name()}
	)
	if not bool(response.get("ok", false)):
		_personal_busy = false
		return _personal_failure(response)
	var data: Dictionary = response.get("data", {})
	_personal_session = {
		"kind": "guest",
		"guest_token": str(data.get("guest_token", "")),
		"guest_id": str(data.get("guest_id", "")),
		"device_id": str(data.get("device_id", "")),
		"created_at": int(data.get("created_at", 0))
	}
	_save_personal_session()
	_last_personal_error = ""
	_personal_busy = false
	personal_session_changed.emit(personal_state())
	return {"ok": true, "state": personal_state()}

func _refresh_personal_session_background() -> void:
	await refresh_personal_session()

func refresh_personal_session() -> Dictionary:
	if str(_personal_session.get("kind", "")) != "account":
		return {"ok": false, "error": "Аккаунт не активен"}
	var refresh_token := str(_personal_session.get("refresh_token", ""))
	if refresh_token.is_empty():
		return {"ok": false, "error": "Сессия требует повторного входа"}
	var response := await _request_json(
		"/v1/auth/refresh",
		HTTPClient.METHOD_POST,
		{"refresh_token": refresh_token}
	)
	if not bool(response.get("ok", false)):
		if int(response.get("status", 0)) == 401:
			_clear_personal_session()
			personal_session_changed.emit(personal_state())
		return _personal_failure(response)
	var data: Dictionary = response.get("data", {})
	for key in ["access_token", "access_expires_at", "refresh_token", "refresh_expires_at", "session_id", "device_id"]:
		if data.has(key):
			_personal_session[key] = data[key]
	_save_personal_session()
	_last_personal_error = ""
	personal_session_changed.emit(personal_state())
	return {"ok": true, "state": personal_state()}

func retry_guest_migration() -> Dictionary:
	if str(_personal_session.get("kind", "")) != "account":
		return {"ok": false, "error": "Для переноса гостевых данных нужен вход в аккаунт"}
	var guest_token := str(_personal_session.get("pending_guest_token", ""))
	if guest_token.is_empty():
		return {"ok": true, "migrated": false}
	var bearer := await _ensure_personal_token()
	if bearer.is_empty():
		return {"ok": false, "error": _last_personal_error if not _last_personal_error.is_empty() else "Сессия недоступна"}
	var response := await _request_json(
		"/v1/account/migrate-guest",
		HTTPClient.METHOD_POST,
		{"guest_token": guest_token},
		bearer
	)
	if not bool(response.get("ok", false)):
		return _personal_failure(response)
	_personal_session.erase("pending_guest_token")
	_save_personal_session()
	personal_session_changed.emit(personal_state())
	return {"ok": true, "migrated": true, "data": response.get("data", {})}

func logout_personal() -> Dictionary:
	if _personal_busy:
		return {"ok": false, "error": "Операция аккаунта уже выполняется"}
	_personal_busy = true
	var kind := str(_personal_session.get("kind", ""))
	var remote_revoked := false
	var warning := ""
	if kind == "account":
		var device_id := str(_personal_session.get("device_id", ""))
		var bearer := await _ensure_personal_token()
		if not bearer.is_empty() and not device_id.is_empty():
			var response := await _request_json(
				"/v1/account/devices/" + device_id.uri_encode(),
				HTTPClient.METHOD_DELETE,
				{},
				bearer
			)
			var response_data: Dictionary = response.get("data", {})
			remote_revoked = bool(response.get("ok", false)) and bool(response_data.get("revoked", false))
			if not remote_revoked:
				warning = "Серверную сессию не удалось отозвать; локальные токены удалены"
	elif kind == "guest":
		warning = "Гостевая сессия забыта на этом устройстве"
	_clear_personal_session()
	_personal_memory_cache.clear()
	_last_personal_error = warning
	_personal_busy = false
	personal_session_changed.emit(personal_state())
	personal_memory_changed.emit([])
	return {"ok": true, "remote_revoked": remote_revoked, "warning": warning}

func fetch_personal_memories() -> Dictionary:
	var bearer := await _ensure_personal_token()
	if bearer.is_empty():
		return {"ok": false, "error": _last_personal_error if not _last_personal_error.is_empty() else "Войди в аккаунт или продолжи как гость"}
	var cursor := 0
	var pages := 0
	var latest: Dictionary = {}
	while pages < 20:
		var response := await _request_json(
			"/v1/sync/pull?cursor=%d&limit=500" % cursor,
			HTTPClient.METHOD_GET,
			{},
			bearer
		)
		if not bool(response.get("ok", false)):
			return _personal_failure(response)
		var data: Dictionary = response.get("data", {})
		var changes: Array = data.get("changes", [])
		for raw in changes:
			if not raw is Dictionary:
				continue
			var item: Dictionary = raw
			if str(item.get("entity_type", "")) != "memory":
				continue
			var entity_id := str(item.get("entity_id", ""))
			if entity_id.is_empty():
				continue
			var previous = latest.get(entity_id, null)
			var previous_revision := -1
			if previous is Dictionary:
				var previous_dict: Dictionary = previous
				previous_revision = int(previous_dict.get("revision", 0))
			if previous == null or int(item.get("revision", 0)) >= previous_revision:
				latest[entity_id] = item.duplicate(true)
		cursor = int(data.get("cursor", cursor))
		pages += 1
		if not bool(data.get("has_more", false)):
			break
	var items: Array = []
	for entity_id in latest.keys():
		var item: Dictionary = latest[entity_id]
		if bool(item.get("deleted", false)):
			continue
		items.append(item)
	items.sort_custom(func(a, b): return int(a.get("updated_at", 0)) > int(b.get("updated_at", 0)))
	_personal_memory_cache = items.duplicate(true)
	_last_personal_error = ""
	personal_memory_changed.emit(personal_memory_cache())
	personal_session_changed.emit(personal_state())
	return {"ok": true, "items": personal_memory_cache()}

func delete_personal_memory(entity_id: String, revision: int, payload: Variant) -> Dictionary:
	if entity_id.strip_edges().is_empty() or revision < 0:
		return {"ok": false, "error": "Некорректная запись памяти"}
	var bearer := await _ensure_personal_token()
	if bearer.is_empty():
		return {"ok": false, "error": _last_personal_error if not _last_personal_error.is_empty() else "Сессия недоступна"}
	var response := await _request_json(
		"/v1/sync/push",
		HTTPClient.METHOD_POST,
		{
			"items": [{
				"entity_type": "memory",
				"entity_id": entity_id,
				"base_revision": revision,
				"payload": payload,
				"deleted": true
			}]
		},
		bearer
	)
	if not bool(response.get("ok", false)):
		return _personal_failure(response)
	var data: Dictionary = response.get("data", {})
	var results: Array = data.get("results", [])
	if results.is_empty() or not results[0] is Dictionary:
		return {"ok": false, "error": "Сервер не подтвердил удаление памяти"}
	var first: Dictionary = results[0]
	var status := str(first.get("status", ""))
	if status == "conflict":
		return {"ok": false, "conflict": true, "error": "Память изменилась на другом устройстве. Обнови список и повтори."}
	await fetch_personal_memories()
	return {"ok": true, "status": status}

func _ensure_personal_token() -> String:
	var kind := str(_personal_session.get("kind", ""))
	if kind == "guest":
		var guest_token := str(_personal_session.get("guest_token", ""))
		if guest_token.is_empty():
			_last_personal_error = "Гостевая сессия повреждена"
		return guest_token
	if kind != "account":
		_last_personal_error = "Личная сессия не активна"
		return ""
	if _access_needs_refresh():
		var refreshed := await refresh_personal_session()
		if not bool(refreshed.get("ok", false)):
			return ""
	var access_token := str(_personal_session.get("access_token", ""))
	if access_token.is_empty():
		_last_personal_error = "Сессия требует повторного входа"
	return access_token

func _access_needs_refresh() -> bool:
	if str(_personal_session.get("kind", "")) != "account":
		return false
	var expires_at := int(_personal_session.get("access_expires_at", 0))
	return expires_at <= int(Time.get_unix_time_from_system()) + 30 or str(_personal_session.get("access_token", "")).is_empty()

func _request_json(path: String, method: int, payload: Dictionary = {}, bearer := "") -> Dictionary:
	var request := HTTPRequest.new()
	request.timeout = PERSONAL_REQUEST_TIMEOUT
	add_child(request)
	var headers := PackedStringArray(["Accept: application/json"])
	var body := ""
	if method != HTTPClient.METHOD_GET and not payload.is_empty():
		headers.append("Content-Type: application/json")
		body = JSON.stringify(payload)
	if not bearer.is_empty():
		headers.append("Authorization: Bearer " + bearer)
	var err := request.request(personal_base_url() + path, headers, method, body)
	if err != OK:
		request.queue_free()
		return {"ok": false, "status": 0, "error": "Сервис аккаунта недоступен: " + error_string(err)}
	var completed: Array = await request.request_completed
	request.queue_free()
	var transport := int(completed[0])
	var status := int(completed[1])
	var raw: PackedByteArray = completed[3]
	var text := raw.get_string_from_utf8().strip_edges()
	var parsed: Variant = null
	if not text.is_empty():
		parsed = JSON.parse_string(text)
	if transport != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "status": status, "error": "Сервис аккаунта временно недоступен"}
	if status >= 200 and status < 300 and parsed is Dictionary:
		return {"ok": true, "status": status, "data": parsed}
	return {"ok": false, "status": status, "error": _response_error(parsed, text)}

func _response_error(parsed: Variant, fallback: String) -> String:
	if parsed is Dictionary:
		var data: Dictionary = parsed
		var detail = data.get("detail", "")
		if detail is String and not str(detail).strip_edges().is_empty():
			return str(detail)
		if detail is Dictionary:
			return JSON.stringify(detail)
		var error := str(data.get("error", "")).strip_edges()
		if not error.is_empty():
			return error
	return fallback.substr(0, 600) if not fallback.is_empty() else "Сервис аккаунта вернул ошибку"

func _personal_failure(response: Dictionary) -> Dictionary:
	_last_personal_error = str(response.get("error", "Неизвестная ошибка")).strip_edges()
	if _last_personal_error.is_empty():
		_last_personal_error = "Сервис аккаунта недоступен"
	personal_request_failed.emit(_last_personal_error)
	personal_session_changed.emit(personal_state())
	return {"ok": false, "status": int(response.get("status", 0)), "error": _last_personal_error}

func _platform_name() -> String:
	if OS.get_name() == "Android":
		return "android"
	if OS.get_name() == "Windows":
		return "windows"
	return OS.get_name().to_lower()

func _device_name() -> String:
	if OS.get_name() == "Android":
		return "AuroraFox Android"
	if OS.get_name() == "Windows":
		return "AuroraFox Windows"
	return "AuroraFox " + OS.get_name()

func _load_personal_session() -> void:
	_personal_session = {}
	if not FileAccess.file_exists(PERSONAL_SESSION_PATH):
		return
	var file := FileAccess.open(PERSONAL_SESSION_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if parsed is Dictionary:
		var session: Dictionary = parsed
		_personal_session = session.duplicate(true)

func _save_personal_session() -> void:
	var file := FileAccess.open(PERSONAL_SESSION_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(_personal_session))
	file.close()

func _clear_personal_session() -> void:
	_personal_session.clear()
	_save_personal_session()

func _style(fill: Color, border: Color = BORDER, radius := 14) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = radius
	style.corner_radius_top_right = radius
	style.corner_radius_bottom_left = radius
	style.corner_radius_bottom_right = radius
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 10
	style.content_margin_bottom = 10
	return style

func _premium_action(button: Button, caption: String) -> void:
	var settings := get_parent().get_node_or_null("SettingsOverlay")
	if settings != null and settings.has_method("apply_premium_action"):
		settings.call("apply_premium_action", button, caption)

func _button(text: String, accent := false) -> Button:
	var button := Button.new()
	button.text = text
	button.clip_text = false
	button.set_meta(&"api_action_label", true)
	button.custom_minimum_size.y = 40
	var border := Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.82) if accent else BORDER
	button.add_theme_stylebox_override("normal", _style(SURFACE, border, 11))
	button.add_theme_stylebox_override("hover", _style(Color(0.10, 0.11, 0.17, 1.0), border, 11))
	button.add_theme_stylebox_override("pressed", _style(Color(0.14, 0.10, 0.22, 1.0), border, 11))
	button.add_theme_color_override("font_color", WHITE)
	_premium_action(button, text)
	return button

var _api_create_button: Button
var _api_copy_button: Button
var _api_reveal_button: Button
var _api_revoke_confirm: ConfirmationDialog
var _api_pending_key_id := ""
var _api_revoke_epoch := 0
var _page_margin: MarginContainer
var _page_close: Button
var _inline_host: Control
var _inline_confirm: Callable

func _build_popup() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 112
	add_child(layer)
	var panel_style := _style(BG, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.62), 18)
	if _is_mobile_layout():
		var mobile := PopupPanel.new()
		mobile.size = Vector2i(720, 680)
		mobile.add_theme_stylebox_override("panel", panel_style)
		layer.add_child(mobile)
		popup = mobile
	else:
		popup = PersistentDialog.create(layer, "API и интеграции", Vector2i(720, 680), panel_style)

	popup.name = "ApiSettingsPopup"
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 22)
	popup.add_child(margin)
	_page_margin = margin

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	var title := Label.new()
	title.name = "ApiSettingsHeading"
	title.text = "API и интеграции"
	title.accessibility_name = title.text
	title.add_theme_font_size_override("font_size", 25)
	title.add_theme_color_override("font_color", WHITE)
	root.add_child(title)

	# The complete content scrolls at narrow/short sizes, while Close stays
	# visible below. Key actions and their labels are never compacted away.
	var content_scroll := ScrollContainer.new()
	content_scroll.name = "ApiSettingsContentScroll"
	content_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(content_scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	content_scroll.add_child(body)

	var description := Label.new()
	description.text = "Подключение других приложений к локальному TRENVOQ AI. Их оценки и диалоги могут использоваться для личного опыта. Внешние поставщики моделей настраиваются отдельно."
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.add_theme_color_override("font_color", Color("cbd4e8"))
	body.add_child(description)

	enabled_toggle = CheckButton.new()
	enabled_toggle.text = "Запускать локальный API вместе с TRENVOQ AI"
	enabled_toggle.button_pressed = manager.enabled
	enabled_toggle.disabled = OS.get_name() != "Windows"
	if enabled_toggle.disabled:
		enabled_toggle.tooltip_text = "Автозапуск локального API доступен только на Windows."
	enabled_toggle.toggled.connect(func(value: bool):
		if _surface_visible() and not enabled_toggle.disabled:
			_on_enabled_toggled(value)
		else:
			enabled_toggle.set_pressed_no_signal(manager.enabled))
	body.add_child(enabled_toggle)

	var endpoint_row := HBoxContainer.new()
	endpoint_row.add_theme_constant_override("separation", 8)
	body.add_child(endpoint_row)
	var endpoint_title := Label.new()
	endpoint_title.text = "Адрес"
	endpoint_title.custom_minimum_size.x = 80
	endpoint_row.add_child(endpoint_title)
	url_label = Label.new()
	url_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	url_label.add_theme_color_override("font_color", GREEN)
	endpoint_row.add_child(url_label)
	port_box = SpinBox.new()
	port_box.min_value = 1024
	port_box.max_value = 65535
	port_box.step = 1
	port_box.value = manager.port
	port_box.custom_minimum_size.x = 120
	port_box.value_changed.connect(func(value: float):
		if _surface_visible() and port_box.editable:
			_on_port_changed(value)
		else:
			port_box.set_value_no_signal(manager.port))
	endpoint_row.add_child(port_box)

	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 8)
	body.add_child(status_row)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.add_child(status_label)
	var refresh_status_button := _button("↻")
	refresh_status_button.name = "ApiStatusRefresh"
	refresh_status_button.remove_meta(&"api_action_label")
	refresh_status_button.add_theme_font_size_override("font_size", 16)
	refresh_status_button.custom_minimum_size = Vector2(25, 25)
	refresh_status_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for state in ["normal", "hover", "pressed"]:
		var compact := refresh_status_button.get_theme_stylebox(state).duplicate() as StyleBoxFlat
		compact.content_margin_left = 4
		compact.content_margin_right = 4
		compact.content_margin_top = 2
		compact.content_margin_bottom = 2
		refresh_status_button.add_theme_stylebox_override(state, compact)
	refresh_status_button.tooltip_text = "Проверить состояние API"
	refresh_status_button.accessibility_name = refresh_status_button.tooltip_text
	refresh_status_button.pressed.connect(func():
		if manager != null and _surface_visible():
			manager.refresh_status.call_deferred()
	)
	_premium_action(refresh_status_button, "Проверить состояние API")
	status_row.add_child(refresh_status_button)

	var note := Label.new()
	note.text = "Адрес 127.0.0.1 доступен только на этом компьютере. Подключение удалённых приложений — в разработке."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 12)
	note.add_theme_color_override("font_color", MUTED)
	body.add_child(note)
	body.add_child(HSeparator.new())

	var key_title := Label.new()
	key_title.text = "API-ключи"
	key_title.add_theme_font_size_override("font_size", 19)
	body.add_child(key_title)

	var create_row := HBoxContainer.new()
	create_row.add_theme_constant_override("separation", 8)
	body.add_child(create_row)
	key_name = LineEdit.new()
	key_name.placeholder_text = "Например: Telegram VoxLyra"
	key_name.text = "Моя интеграция"
	key_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_row.add_child(key_name)
	var create := _button("Создать ключ", true)
	create.pressed.connect(_create_key)
	_api_create_button = create
	create.disabled = true
	create_row.add_child(create)

	var token_row := HBoxContainer.new()
	token_row.add_theme_constant_override("separation", 8)
	body.add_child(token_row)
	token_output = LineEdit.new()
	token_output.placeholder_text = "Новый ключ появится здесь один раз"
	token_output.editable = false
	token_output.secret = true
	token_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	token_row.add_child(token_output)
	var copy := _button("Копировать")
	copy.pressed.connect(_copy_token)
	_api_copy_button = copy
	copy.disabled = true
	token_row.add_child(copy)
	_api_reveal_button = _button("Показать")
	_api_reveal_button.disabled = true
	_api_reveal_button.pressed.connect(func():
		if _surface_visible() and not _api_reveal_button.disabled and not token_output.text.is_empty():
			token_output.secret = not token_output.secret
			_set_reveal_action("Показать" if token_output.secret else "Скрыть"))
	token_row.add_child(_api_reveal_button)

	var scope_hint := Label.new()
	scope_hint.text = "Новый ключ разрешает чат, чтение списка моделей и разговоров, файлы, просмотр инструментов, оценки и чтение/запись памяти. Системные действия не разрешаются."
	scope_hint.tooltip_text = "chat, models.read, conversations.read, files, tools.read, feedback, memory.read, memory.write"
	scope_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	scope_hint.add_theme_font_size_override("font_size", 12)
	scope_hint.add_theme_color_override("font_color", MUTED)
	body.add_child(scope_hint)

	keys_box = VBoxContainer.new()
	keys_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	keys_box.add_theme_constant_override("separation", 6)
	body.add_child(keys_box)

	var close := _button("Закрыть")
	_page_close = close
	close.tooltip_text = "Закрыть API и интеграции"
	close.accessibility_name = close.tooltip_text
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	close.custom_minimum_size = Vector2(30, 30)
	close.pressed.connect(_close_popup)
	root.add_child(close)
	_api_revoke_confirm = ConfirmationDialog.new()
	_api_revoke_confirm.title = "Отзыв ключа"
	_api_revoke_confirm.ok_button_text = "Отозвать"
	_api_revoke_confirm.cancel_button_text = "Отмена"
	_api_revoke_confirm.confirmed.connect(_confirm_api_revoke)
	_api_revoke_confirm.canceled.connect(_cancel_standalone_api_revoke)
	_api_revoke_confirm.close_requested.connect(_cancel_standalone_api_revoke)
	popup.add_child(_api_revoke_confirm)
	popup.visibility_changed.connect(func():
		if not popup.visible and not is_instance_valid(_inline_host):
			_clear_api_token()
			_cancel_api_revoke()
			_api_revoke_confirm.hide())

func _inject_settings_button() -> void:
	var settings = get_parent().get_node_or_null("SettingsOverlay")
	if settings == null:
		return
	var settings_popup = settings.get("popup")
	if not settings_popup is Window:
		return
	if settings_popup.find_child("SettingsPages", true, false) != null:
		return
	var box := _find_main_vbox(settings_popup)
	if box == null:
		return
	var separator := HSeparator.new()
	var label := Label.new()
	label.text = "API и интеграции"
	label.add_theme_font_size_override("font_size", 20)
	var button := _button("Открыть API и интеграции", true)
	button.pressed.connect(show_api_settings)
	box.add_child(separator)
	box.add_child(label)
	box.add_child(button)
	var close_index := -1
	for i in range(box.get_child_count()):
		var child := box.get_child(i)
		if child is Button and str(child.text) == "Закрыть":
			close_index = i
			break
	if close_index >= 0:
		box.move_child(separator, close_index)
		box.move_child(label, close_index + 1)
		box.move_child(button, close_index + 2)

func _find_main_vbox(node: Node) -> VBoxContainer:
	for child in node.get_children():
		if child is VBoxContainer and child.get_child_count() >= 5:
			return child
		var found: VBoxContainer = _find_main_vbox(child)
		if found != null:
			return found
	return null

func mount_settings_page(host: Control, _settings_window: Window, confirm: Callable) -> bool:
	if popup == null or popup.visible or is_instance_valid(_inline_host) or not is_instance_valid(_page_margin) or not is_instance_valid(host) or not confirm.is_valid():
		return false
	_inline_host = host
	_inline_confirm = confirm
	_page_margin.reparent(host, false)
	_page_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page_close.hide()
	_refresh()
	if manager.enabled:
		manager.refresh_status.call_deferred()
	return true

func unmount_settings_page() -> void:
	if not is_instance_valid(_inline_host):
		return
	_clear_api_token()
	_cancel_api_revoke()
	_api_revoke_confirm.hide()
	_inline_host = null
	_inline_confirm = Callable()
	_page_margin.reparent(popup, false)
	_page_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page_close.show()

func _surface_visible() -> bool:
	if is_instance_valid(_inline_host):
		return _inline_host.is_visible_in_tree()
	return popup != null and popup.visible

func show_api_settings() -> void:
	if popup == null or is_instance_valid(_inline_host):
		return
	_refresh()
	if manager != null and manager.enabled:
		manager.refresh_status.call_deferred()
	PersistentDialog.open(popup, get_window(), Vector2i(720, 680), Vector2i(660, 540))

func _refresh() -> void:
	if manager == null or popup == null:
		return
	enabled_toggle.set_pressed_no_signal(manager.enabled)
	port_box.set_value_no_signal(manager.port)
	url_label.text = manager.base_url()
	_on_status_changed(manager.online, manager.last_status)
	_refresh_keys()

func _on_status_changed(is_online: bool, details: Dictionary) -> void:
	if status_label == null:
		return
	var autostart := "Автозапуск включён" if manager.enabled else "Автозапуск выключен"
	if is_online and details.get("agent_online") is bool:
		var bridge_state := "сообщает о связи с приложением, ответ не проверен" if details.agent_online == true else "связь с приложением не подтверждена; ответ не проверен"
		status_label.text = "Служба API отвечает • " + bridge_state + " • " + autostart
		# Health is reported by an endpoint, not an authenticated chat test.
		status_label.add_theme_color_override("font_color", WARNING)
	else:
		var state := str(details.get("state", details.get("status", "unchecked")))
		if state == "checking" and not is_online:
			status_label.text = "Проверка службы API…"
		elif state == "unchecked" and not is_online:
			status_label.text = "Состояние службы не проверено."
		else:
			status_label.text = "Ответ службы API не подтверждён."
		if OS.get_name() != "Windows" and state != "checking":
			status_label.text += " Встроенный запуск доступен только на Windows."
		status_label.text += " " + autostart + "."
		status_label.add_theme_color_override("font_color", MUTED if state == "unchecked" and not manager.enabled else WARNING)

func _on_enabled_toggled(value: bool) -> void:
	if manager != null:
		manager.set_enabled(value)
		_on_status_changed(manager.online, manager.last_status)

func _on_port_changed(value: float) -> void:
	if manager == null:
		return
	manager.set_port(int(value))
	url_label.text = manager.base_url()

func _copy_token() -> void:
	if _surface_visible() and token_output != null and not _api_copy_button.disabled and not token_output.text.is_empty():
		DisplayServer.clipboard_set(token_output.text)

func _set_reveal_action(caption: String) -> void:
	if _api_reveal_button == null: return
	if _api_reveal_button.has_meta(&"settings_action_label"):
		_premium_action(_api_reveal_button, caption)
	else:
		_api_reveal_button.text = caption

func _clear_api_token() -> void:
	if token_output != null:
		token_output.clear()
		token_output.secret = true
	if _api_copy_button != null:
		_api_copy_button.disabled = true
	if _api_reveal_button != null:
		_api_reveal_button.disabled = true
		_set_reveal_action("Показать")

func _close_popup() -> void:
	if is_instance_valid(_inline_host): return
	_clear_api_token()
	if popup != null:
		popup.hide()

func _create_key() -> void:
	if manager == null or key_name == null or _api_create_button == null or _api_create_button.disabled or not _surface_visible():
		return
	_clear_api_token()
	var name := key_name.text.strip_edges()
	if name.is_empty():
		name = "Интеграция TRENVOQ AI"
	var result := manager.create_key(name)
	if not result.get("ok", false) and status_label != null:
		status_label.text = "Не удалось создать ключ: " + str(result.get("error", "unknown"))
	_refresh_keys()

func _on_key_created(api_key: String, _info: Dictionary) -> void:
	if token_output == null or not _surface_visible():
		return
	token_output.text = api_key
	token_output.secret = true
	_api_copy_button.disabled = api_key.is_empty()
	_api_reveal_button.disabled = api_key.is_empty()
	_set_reveal_action("Показать")
	if status_label != null:
		status_label.text = "Ключ создан. Покажите или скопируйте его сейчас; после закрытия ключ исчезнет."

func _cancel_api_revoke() -> void:
	_api_pending_key_id = ""
	_api_revoke_epoch += 1

func _cancel_standalone_api_revoke() -> void:
	if not is_instance_valid(_inline_host):
		_cancel_api_revoke()

func _revoke_key(key_id: String, key_title := "") -> void:
	if manager == null or key_id.is_empty() or not _surface_visible() or not _api_pending_key_id.is_empty():
		return
	_clear_api_token()
	_api_pending_key_id = key_id
	_api_revoke_epoch += 1
	var ticket := _api_revoke_epoch
	var message := "Отозвать этот ключ? Приложения с ним утратят доступ.\n" + key_title
	if is_instance_valid(_inline_host):
		_inline_confirm.call("Отзыв ключа", message, func(): _confirm_api_revoke(ticket), func():
			if ticket == _api_revoke_epoch: _cancel_api_revoke(), "Отозвать")
	else:
		_api_revoke_confirm.dialog_text = message
		_api_revoke_confirm.popup_centered(Vector2i(380, 160))

func _confirm_api_revoke(ticket := -1) -> void:
	if is_instance_valid(_inline_host):
		if ticket != _api_revoke_epoch: return
	elif ticket != -1:
		return
	var key_id := _api_pending_key_id
	_cancel_api_revoke()
	if manager == null or key_id.is_empty() or not _surface_visible():
		return
	var result := manager.revoke_key(key_id)
	_refresh_keys()
	status_label.text = "Ключ отозван." if bool(result.get("ok", false)) else "Не удалось отозвать ключ: " + str(result.get("error", "ошибка"))

func _refresh_keys() -> void:
	if keys_box == null or manager == null:
		return
	if not _api_pending_key_id.is_empty():
		_cancel_api_revoke()
		if is_instance_valid(_api_revoke_confirm):
			_api_revoke_confirm.hide()
	for child in keys_box.get_children():
		keys_box.remove_child(child)
		child.queue_free()
	var result := manager.list_keys()
	if _api_create_button != null:
		_api_create_button.disabled = not bool(result.get("ok", false))
	if not result.get("ok", false):
		var label := Label.new()
		label.text = "Не удалось прочитать локальный список ключей. Создание ключа недоступно до успешной проверки."
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_color_override("font_color", MUTED)
		keys_box.add_child(label)
		return
	var data: Dictionary = result.get("data", {})
	var rows: Array = data.get("keys", [])
	for item in rows:
		if not item is Dictionary:
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		keys_box.add_child(row)
		var label := Label.new()
		label.text = "%s  •  %s" % [str(item.get("name", "Ключ")), ", ".join(PackedStringArray(item.get("scopes", [])))]
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(label)
		if not bool(item.get("revoked", false)):
			var revoke := _button("Отозвать")
			var key_id := str(item.get("id", ""))
			var key_title := str(item.get("name", "Ключ"))
			revoke.pressed.connect(func():
				if is_instance_valid(row) and row.get_parent() == keys_box:
					_revoke_key(key_id, key_title)
			)
			row.add_child(revoke)
