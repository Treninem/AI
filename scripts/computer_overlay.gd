extends Node

var computer := ComputerClient.new()
var enabled := false
var auto_execute := false
var main: Control
var status_label: Label
var setup_button: Button
var enabled_toggle: CheckButton
var auto_toggle: CheckButton
const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
var popup: Window
var setup_busy := false
var _setup_pid := 0
var _health_pending := false
var _health_revision := 0
var _health_status_text := "Проверяю службу…"
var _health_status_color := Color("b9c7dc")
var _last_health_rendered := ""
var _page_margin: MarginContainer
var _page_close: Button
var _inline_host: Control

func _ready() -> void:
	add_child(computer)
	await get_tree().create_timer(0.7).timeout
	main = get_parent() as Control
	if main == null:
		return
	_build_panel()
	_sync_computer_permission()
	await _refresh_health()

func _style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 12
	style.corner_radius_top_right = 12
	style.corner_radius_bottom_left = 12
	style.corner_radius_bottom_right = 12
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style

func _premium_action(button: Button, caption: String) -> void:
	var settings := get_parent().get_node_or_null("SettingsOverlay")
	if settings != null and settings.has_method("apply_premium_action"):
		settings.call("apply_premium_action", button, caption)

func _set_setup_action(caption: String) -> void:
	if setup_button.has_meta(&"settings_action_label"):
		_premium_action(setup_button, caption)
	else:
		setup_button.text = caption

func _apply_button(button: Button, active := false) -> void:
	var border := Color(0.32, 0.37, 0.50, 0.58)
	if active:
		border = Color(0.39, 1.0, 0.62, 0.72)
	button.add_theme_stylebox_override("normal", _style(Color(0.055, 0.066, 0.10, 0.96), border))
	button.add_theme_stylebox_override("hover", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.38, 0.83, 1.0, 0.82)))
	button.add_theme_stylebox_override("pressed", _style(Color(0.13, 0.12, 0.19, 1.0), Color(0.66, 0.54, 1.0, 0.86)))
	button.add_theme_stylebox_override("focus", _style(Color(0.10, 0.12, 0.18, 1.0), Color(0.66, 0.54, 1.0, 0.86)))
	button.add_theme_color_override("font_color", Color("eef5ff"))
	button.add_theme_font_size_override("font_size", 14)
	button.expand_icon = true
	button.clip_text = true

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.022, 0.028, 0.05, 0.995)
	style.border_color = Color(0.34, 0.68, 0.94, 0.78)
	style.set_border_width_all(1)
	style.set_corner_radius_all(18)
	style.shadow_color = Color(0, 0, 0, 0.72)
	style.shadow_size = 18
	return style

func _build_panel() -> void:
	popup = PersistentDialog.create(main, "Компьютерный режим", Vector2i(590, 470), _panel_style())
	popup.name = "ComputerAgentPopup"

	var margin := MarginContainer.new()
	_page_margin = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 22)
	popup.add_child(margin)

	var root_box := VBoxContainer.new()
	root_box.name = "ComputerAgentRoot"
	root_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_theme_constant_override("separation", 12)
	margin.add_child(root_box)

	# Keep page identity visible independently of the permission/status scroll.
	# Stable semantic identity also survives the popup-to-inline reparent.
	var title := Label.new()
	title.name = "ComputerAgentHeading"
	title.text = "Компьютерный режим"
	title.accessibility_name = title.text
	title.add_theme_font_size_override("font_size", 24)
	root_box.add_child(title)

	# PopupPanel derives its native minimum size from direct content. Autowrapped
	# labels can report a very tall minimum before the embedded subwindow has a
	# stable width, which previously expanded this 470 px panel above 7,000 px.
	# A ScrollContainer makes the viewport the size authority while keeping every
	# permission/status control reachable on short windows.
	var scroll := ScrollContainer.new()
	scroll.name = "ComputerAgentScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	root_box.add_child(scroll)

	var box := VBoxContainer.new()
	box.name = "ComputerAgentContent"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 12)
	scroll.add_child(box)

	var hint := Label.new()
	hint.text = "Режим выключен, пока вы явно не разрешите доступ к компьютеру."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", Color("b9c7dc"))
	box.add_child(hint)

	enabled_toggle = CheckButton.new()
	enabled_toggle.name = "ComputerAgentToggle"
	enabled_toggle.text = "Разрешить экран, мышь и клавиатуру"
	enabled_toggle.button_pressed = enabled
	enabled_toggle.clip_text = false
	enabled_toggle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	enabled_toggle.custom_minimum_size.y = 34
	enabled_toggle.toggled.connect(func(value):
		if not _surface_visible() or enabled_toggle.disabled:
			_refresh_control_state()
			return
		enabled = value
		_sync_computer_permission()
		_refresh_control_state()
		if not setup_busy and _setup_pid <= 0 and status_label != null and status_label.text == _last_health_rendered:
			_render_health_status()
	)
	box.add_child(enabled_toggle)

	auto_toggle = CheckButton.new()
	auto_toggle.name = "ComputerAgentAuto"
	auto_toggle.text = "Автопродолжение безопасной цепочки"
	auto_toggle.tooltip_text = "Продолжать разрешённую безопасную цепочку без подтверждения каждого шага"
	auto_toggle.button_pressed = auto_execute
	auto_toggle.clip_text = false
	auto_toggle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	auto_toggle.custom_minimum_size.y = 34
	auto_toggle.toggled.connect(func(value):
		if not _surface_visible() or auto_toggle.disabled or not enabled:
			_refresh_control_state()
			return
		auto_execute = value
		_refresh_control_state()
	)
	box.add_child(auto_toggle)
	var auto_hint := Label.new()
	auto_hint.text = "Работает только при разрешённом доступе. Общая остановка действует всегда."
	auto_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	auto_hint.add_theme_font_size_override("font_size", 12)
	auto_hint.add_theme_color_override("font_color", Color("9fabc0"))
	box.add_child(auto_hint)

	status_label = Label.new()
	status_label.name = "ComputerAgentStatus"
	_render_health_status()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(status_label)

	setup_button = Button.new()
	setup_button.name = "ComputerAgentSetup"
	setup_button.text = "Подготовить компьютерный режим"
	setup_button.tooltip_text = "Установить локальную службу компьютерного режима"
	setup_button.custom_minimum_size.y = 34
	setup_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	setup_button.pressed.connect(func():
		if _surface_visible() and setup_button.is_visible_in_tree() and not setup_button.disabled:
			_setup_runtime()
	)
	setup_button.visible = false
	_apply_button(setup_button, false)
	_premium_action(setup_button, setup_button.text)
	setup_button.clip_text = false
	box.add_child(setup_button)

	# Keep the primary dismissal action outside the scrolling body. It must stay
	# pointer-accessible even when compact windows require the content to scroll.
	var close := Button.new()
	close.name = "ComputerAgentDone"
	close.text = "Закрыть"
	_page_close = close
	close.accessibility_name = "Закрыть компьютерный режим"
	close.tooltip_text = close.accessibility_name
	close.custom_minimum_size = Vector2(30, 30)
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	close.pressed.connect(func(): popup.hide())
	_apply_button(close, false)
	close.clip_text = false
	root_box.add_child(close)
	_refresh_control_state()

# Retain a single set of live controls and async status across navigation.
func mount_settings_page(host: Control, _settings_window: Window, _confirm: Callable) -> bool:
	if not _desktop_panel_available() or popup == null or popup.visible or is_instance_valid(_inline_host) or not is_instance_valid(_page_margin) or not is_instance_valid(host):
		return false
	_inline_host = host
	_page_margin.reparent(host, false)
	_page_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_page_close.hide()
	_refresh_control_state()
	_refresh_health()
	return true

func unmount_settings_page() -> void:
	if not is_instance_valid(_inline_host): return
	_inline_host = null
	_page_margin.reparent(popup, false)
	_page_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page_close.show()

func _surface_visible() -> bool:
	if is_instance_valid(_inline_host):
		return _inline_host.is_visible_in_tree()
	return popup != null and popup.visible

func _desktop_panel_available() -> bool:
	return OS.get_name() == "Windows" or bool(ProjectSettings.get_setting("aurorafox/testing/desktop_preview", false))

func show_computer_panel() -> void:
	if not _desktop_panel_available() or popup == null or is_instance_valid(_inline_host):
		return
	_refresh_control_state()
	_fit_popup()
	PersistentDialog.open(popup, get_window(), popup.size, Vector2i(420, 400))
	_refresh_health()

func _fit_popup() -> void:
	var viewport := get_viewport().get_visible_rect().size
	popup.size = Vector2i(
		maxi(360, mini(590, int(viewport.x - 40.0))),
		maxi(420, mini(470, int(viewport.y - 40.0)))
	)

func _sync_computer_permission() -> void:
	# ComputerClient in the reliability lane owns the process-wide permission.
	# Keep feature detection so this UI branch remains parse/runtime-compatible
	# until that lane is merged into main.
	if computer != null and computer.has_method("set_computer_control_enabled"):
		computer.call("set_computer_control_enabled", enabled)

func _computer_primitives_ready() -> bool:
	if main == null:
		return false
	var registry = main.get("tools")
	if not registry is ToolRegistry:
		return false
	for tool_name in ["computer_action", "computer_screenshot", "computer_windows"]:
		if not registry.tools.has(tool_name):
			return false
	return true

func _refresh_control_state() -> void:
	if enabled_toggle != null:
		enabled_toggle.set_pressed_no_signal(enabled)
	if auto_toggle != null:
		auto_toggle.set_pressed_no_signal(auto_execute)
		auto_toggle.disabled = not enabled

# Permission and the service's independently verified health are different states.
# Do not present an unavailable service as a failure of a deliberately disabled mode.
func _set_status_caption(message: String) -> void:
	if status_label == null:
		return
	status_label.text = message
	status_label.accessibility_name = message

func _render_health_status() -> void:
	if status_label == null:
		return
	var prefix := "" if enabled else "Компьютерный режим выключен. "
	_last_health_rendered = prefix + _health_status_text
	_set_status_caption(_last_health_rendered)
	status_label.add_theme_color_override("font_color", _health_status_color if enabled else Color("b9c7dc"))

func _set_health_status(message: String, color: Color) -> void:
	_health_status_text = message
	_health_status_color = color
	_render_health_status()

func _refresh_health(setup_owned := false) -> bool:
	if (setup_busy and not setup_owned) or _setup_pid > 0 or _health_pending:
		return false
	_health_pending = true
	var revision := _health_revision
	_set_health_status("Проверяю службу…", Color("b9c7dc"))
	if setup_button != null:
		setup_button.disabled = true
	var health := await computer.health()
	_health_pending = false
	if revision != _health_revision or (setup_busy and not setup_owned) or _setup_pid > 0:
		# A health result begun before preparation cannot describe its outcome.
		if not setup_busy and _setup_pid <= 0:
			call_deferred("_refresh_health")
		return false
	var replied: bool = health.get("ok", false) is bool and health.get("ok", false)
	var support = health.get("computer_supported")
	var unsupported: bool = replied and support is bool and not support
	var service = health.get("service")
	var platform = health.get("platform")
	var ok: bool = platform is String and platform == "windows" and replied and support is bool and support and service is String and service == "aurorafox_computer_primitives"
	var primitives_ready := _computer_primitives_ready()
	if unsupported:
		_set_health_status("Компьютерный режим недоступен на этой платформе.", Color("b9c7dc"))
	elif ok and primitives_ready:
		_set_health_status("Служба отвечает. Управление компьютером ещё не проверено.", Color("b9c7dc"))
	elif ok:
		_set_health_status("Служба отвечает; безопасное управление пока недоступно.", Color("ffbd75"))
	elif replied:
		_set_health_status("Ответ службы не подтверждён. Чат доступен отдельно.", Color("ffbd75"))
	else:
		_set_health_status("Служба не отвечает. Чат доступен отдельно.", Color("ffbd75"))
	if setup_button != null:
		setup_button.disabled = setup_owned
		setup_button.visible = not ok and not unsupported and _setup_supported() and not computer.installer_path().is_empty()
	return true

# Native calls isolated for deterministic lifecycle tests. Production behavior unchanged.
func _setup_supported() -> bool:
	return OS.get_name() == "Windows"

func _installer_running(pid: int) -> bool:
	return OS.is_process_running(pid)

func _launch_installer(args: PackedStringArray) -> int:
	return OS.create_process("powershell.exe", args, false)

func _setup_wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout

func _setup_runtime() -> void:
	if setup_busy or _health_pending or not _setup_supported():
		return
	if _setup_pid > 0:
		_health_revision += 1
		if _installer_running(_setup_pid):
			_set_status_caption("Предыдущая установка ещё выполняется. Новый запуск заблокирован.")
			return
		await _finish_setup()
		return
	var installer := computer.installer_path()
	if installer.is_empty():
		if status_label != null:
			_set_status_caption("Установщик компьютерного режима не найден в текущей сборке.")
		return
	_health_revision += 1
	setup_busy = true
	setup_button.disabled = true
	_set_setup_action("Подготовка…")
	var args := PackedStringArray([
		"-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", installer
	])
	var pid := _launch_installer(args)
	_setup_pid = pid
	if pid <= 0:
		setup_busy = false
		setup_button.disabled = false
		_set_setup_action("Повторить подготовку")
		_set_status_caption("Не удалось запустить подготовку компьютерного режима.")
		return

	# Do not restart the sidecar or offer a second installer while the owned
	# launch is still running. No process is force-killed here.
	var wait_count := 0
	while _installer_running(_setup_pid):
		await _setup_wait(3.0)
		wait_count += 1
		if wait_count == 120 and _installer_running(_setup_pid):
			setup_busy = false
			setup_button.disabled = false
			_set_setup_action("Проверить установку")
			_set_status_caption("Установка ещё не завершена. Повторный запуск заблокирован.")
			return
	await _finish_setup()

func _finish_setup() -> void:
	# One setup attempt owns the restart + health check even if a previously
	# timed-out process has just exited. A new click must not start another.
	_health_revision += 1
	setup_busy = true
	setup_button.disabled = true
	_set_setup_action("Проверяем службу…")
	_set_status_caption("Подготовка завершилась. Проверяем службу…")
	_setup_pid = 0
	if computer.runtime_is_installed():
		computer.restart_backend()
		await _setup_wait(0.8)
	var refreshed := await _refresh_health(true)
	setup_busy = false
	setup_button.disabled = false
	_set_setup_action("Повторить подготовку")
	if refreshed and setup_button.visible:
		_set_status_caption("Процесс установки завершился; работоспособность службы не подтверждена.")

func _agent_core() -> AgentCore:
	if main == null:
		return null
	var candidate = main.get("agent")
	return candidate as AgentCore if candidate is AgentCore else null

func _local_ai() -> AIClient:
	if main == null:
		return null
	var candidate = main.get("ai")
	return candidate as AIClient if candidate is AIClient else null

func execute_goal(goal: String, max_steps: int = 30) -> Dictionary:
	if not enabled:
		return {"ok": false, "error": "Компьютерный режим выключен пользователем"}
	var clean_goal := goal.strip_edges()
	if clean_goal.is_empty():
		return {"ok": false, "error": "empty_goal"}
	if not _computer_primitives_ready():
		if status_label != null:
			_set_status_caption("Выполнение заблокировано: защищённые Computer-примитивы ядра TRENVOQ AI ещё не доступны.")
		return {
			"ok": false,
			"error": "protected_computer_primitives_unavailable",
			"planning_owner": "aurorafox_core",
			"service_side_planning": false,
		}
	var core := _agent_core()
	if core == null:
		return {"ok": false, "error": "aurorafox_core_unavailable"}
	_sync_computer_permission()
	if status_label != null:
		_set_status_caption("Ядро TRENVOQ AI планирует и выполняет компьютерную задачу…")
	var bounded_steps := clampi(max_steps, 1, 100)
	var confirmation_rule := (
		"Продолжай безопасную цепочку без отдельного подтверждения каждого шага, но соблюдай все permission/master-stop ограничения."
		if auto_execute else
		"Не продолжай неоднозначное, потенциально опасное или необратимое действие без подтверждения пользователя."
	)
	var task := """Выполни текущую задачу пользователя на компьютере: %s
Планирование выполняй только собственным AuroraFox Core. Не используй sidecar/service-side AI planning. Используй доступные Computer primitives через ToolRegistry. Максимум логических шагов: %d. %s""" % [clean_goal, bounded_steps, confirmation_rule]
	var response := await core.run_task(task, [])
	var ok := not response.begins_with("Ошибка модели:") and not response.begins_with("__AURORA_WORK_CONTROL__:")
	if status_label != null:
		_set_status_caption("Ядро TRENVOQ AI ответило; итог действий не подтверждён." if ok else "Ядро TRENVOQ AI остановило компьютерную задачу.")
	return {
		"ok": false,
		"error": "action_outcome_unverified" if ok else "core_task_failed",
		"status": "UNVERIFIED",
		"verified": false,
		"response": response,
		"planning_owner": "aurorafox_core",
		"service_side_planning": false,
	}

func preview_next_action(goal: String) -> Dictionary:
	var clean_goal := goal.strip_edges()
	if clean_goal.is_empty():
		return {"ok": false, "error": "empty_goal"}
	var local_ai := _local_ai()
	if local_ai == null:
		return {"ok": false, "error": "aurorafox_core_unavailable"}
	var result := await local_ai.chat([
		{
			"role": "system",
			"content": "Ты локальный AuroraFox Core. Составь только краткий план следующего компьютерного действия. Ничего не выполняй, не вызывай инструменты и не выдавай JSON tool-call. Учитывай, что Computer Agent — только исполнитель проверенных primitives."
		},
		{"role": "user", "content": clean_goal},
	])
	if not result.get("ok", false):
		return {"ok": false, "error": str(result.get("error", "core_preview_failed"))}
	return {
		"ok": true,
		"plan": str(result.get("content", "")),
		"planning_owner": "aurorafox_core",
		"executed": false,
	}
