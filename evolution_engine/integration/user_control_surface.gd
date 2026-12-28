class_name AuroraEvolutionUserControlSurface
extends Node

signal action_finished(action: String, result: Dictionary)

const Brand = preload("res://ui/display_brand.gd")
const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
const MIN_MUTATIONS := 3
const MAX_MUTATIONS := 10

var runtime
var _pending_action := ""
var _pending_payload: Dictionary = {}
var _busy := false

var _layer: CanvasLayer
var _open_button: Button
var _popup: Window
var _confirmation: ConfirmationDialog
var _level_selector: OptionButton
var _goal_input: LineEdit
var _mode_selector: OptionButton
var _target_input: LineEdit
var _population_input: SpinBox
var _status_label: Label
var _result_view: RichTextLabel
var _apply_button: Button
var _run_button: Button
var _end_button: Button

func _ready() -> void:
	runtime = get_parent()
	_build_ui()
	call_deferred("refresh_status")

# Only relocates the existing launcher. Popup and confirmation handlers remain in this node.
func move_launcher_to(container: Container) -> Button:
	if not is_instance_valid(_open_button):
		return null
	_open_button.reparent(container, false)
	_open_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_open_button.custom_minimum_size.y = 36.0
	return _open_button

func show_center() -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	var wanted := Vector2i(
		mini(760, maxi(320, int(viewport_size.x) - 32)),
		mini(760, maxi(320, int(viewport_size.y) - 32))
	)
	refresh_status()
	if _popup is PopupPanel:
		_popup.size = wanted
		_popup.popup_centered()
	else:
		PersistentDialog.open(_popup, get_window(), wanted, Vector2i(320, 320))

func status() -> Dictionary:
	return {
		"ok": runtime != null,
		"busy": _busy,
		"pending_confirmation": not _pending_action.is_empty(),
		"pending_action": _pending_action,
		"runtime": _runtime_status()
	}

func request_session_level(level: int) -> Dictionary:
	if _busy:
		return _error("busy", "Сейчас выполняется другое действие")
	if level < AuroraEvolutionPolicy.LEVEL_ANALYSIS or level > AuroraEvolutionPolicy.LEVEL_VERIFIED_ACTIVATION:
		return _error("permission", "Уровень разрешения должен быть от 0 до 4")
	if level == AuroraEvolutionPolicy.LEVEL_ANALYSIS:
		return end_session_from_user()
	var label := _level_name(level)
	return _stage_confirmation(
		"session_level",
		{"level": level},
		"Разрешить %s только для текущей сессии?\n\nРазрешение не сохраняется после закрытия приложения. Уровни 2–4 включают управляемый режим и отключают прежнюю автоматическую активацию." % label
	)

func request_experiment(goal: String, mode: String, requested_target: String, requested_count: int) -> Dictionary:
	if _busy:
		return _error("busy", "Сейчас выполняется другое действие")
	var clean_goal := goal.strip_edges()
	var clean_mode := mode.strip_edges().to_lower()
	if clean_goal.is_empty():
		return _error("goal", "Укажите цель эксперимента")
	if clean_mode not in ["hot", "core"]:
		return _error("cycle_mode", "Выберите расширение или изменение ядра")
	if requested_count < MIN_MUTATIONS or requested_count > MAX_MUTATIONS:
		return _error("population", "Число вариантов должно быть от 3 до 10")
	var current := _runtime_status()
	if not bool(current.get("managed_session", false)) or int(current.get("session_permission_level", 0)) < AuroraEvolutionPolicy.LEVEL_SANDBOX_EXPERIMENT:
		return _error("permission", "Сначала подтвердите управляемую сессию уровня 2 или выше")
	return _stage_confirmation(
		"experiment",
		{
			"goal": clean_goal,
			"mode": clean_mode,
			"requested_target": requested_target.strip_edges(),
			"requested_count": requested_count
		},
		"Запустить изолированный %s-эксперимент с %d независимыми мутациями?\n\nЦель: %s\n\nНи один вариант не сможет публиковать выпуск. Победитель останется в защищённом процессе проверки." % [clean_mode, requested_count, clean_goal]
	)

func cancel_pending_action() -> Dictionary:
	var cancelled := _pending_action
	_clear_pending()
	if _confirmation != null:
		_confirmation.hide()
	return {"ok": true, "cancelled": cancelled, "executed": false}

func confirm_pending_action() -> Dictionary:
	if _busy:
		return _error("busy", "Сейчас выполняется другое действие")
	if _pending_action.is_empty():
		return _error("user_confirmation", "Нет действия, ожидающего подтверждения")
	var action := _pending_action
	var payload := _pending_payload.duplicate(true)
	_clear_pending()
	if _confirmation != null:
		_confirmation.hide()
	_set_busy(true)
	var result: Dictionary
	if action == "session_level":
		result = _apply_confirmed_level(int(payload.get("level", 0)))
	elif action == "experiment":
		result = await runtime.run_cycle_from_user(
			str(payload.get("goal", "")),
			str(payload.get("mode", "hot")),
			str(payload.get("requested_target", "")),
			int(payload.get("requested_count", 5)),
			true
		)
	else:
		result = _error("action", "Неизвестное ожидающее действие")
	_set_busy(false)
	_render_result(action, result)
	action_finished.emit(action, result)
	return result

func end_session_from_user() -> Dictionary:
	if _busy:
		return _error("busy", "Сейчас выполняется другое действие")
	if runtime == null:
		return _error("runtime", "Модуль развития ИИ недоступен")
	_clear_pending()
	var current := _runtime_status()
	var result: Dictionary
	if bool(current.get("managed_session", false)):
		result = runtime.end_managed_session()
	else:
		result = runtime.authorize_session_level(AuroraEvolutionPolicy.LEVEL_ANALYSIS, true)
	_render_result("end_session", result)
	action_finished.emit("end_session", result)
	return result

func refresh_status() -> Dictionary:
	var current := _runtime_status()
	if _status_label != null:
		_status_label.text = "Модуль: %s • Уровень %d — %s • Управляемая сессия: %s. Только на текущую сессию; публикация запрещена." % [
			"подключён" if bool(current.get("bound", false)) else "ожидание подключения",
			int(current.get("session_permission_level", 0)),
			_level_name(int(current.get("session_permission_level", 0))),
			"да" if bool(current.get("managed_session", false)) else "нет"
		]
	_update_actions(current)
	return current

func _apply_confirmed_level(level: int) -> Dictionary:
	if runtime == null:
		return _error("runtime", "Модуль развития ИИ недоступен")
	if level >= AuroraEvolutionPolicy.LEVEL_SANDBOX_EXPERIMENT:
		return runtime.begin_managed_session(level, true)
	return runtime.authorize_session_level(level, true)

func _stage_confirmation(action: String, payload: Dictionary, message: String) -> Dictionary:
	if runtime == null:
		return _error("runtime", "Модуль развития ИИ недоступен")
	_pending_action = action
	_pending_payload = payload.duplicate(true)
	_confirmation.dialog_text = message
	var viewport_size := Vector2(_popup.size) if is_instance_valid(_popup) and _popup.visible else get_viewport().get_visible_rect().size
	_confirmation.get_label().custom_minimum_size.x = minf(420, maxf(160, viewport_size.x - 64))
	_confirmation.popup_centered(Vector2i(
		mini(620, maxi(220, int(viewport_size.x) - 32)),
		mini(360, maxi(180, int(viewport_size.y) - 32))
	))
	return {"ok": false, "pending_confirmation": true, "action": action, "executed": false}

func _clear_pending() -> void:
	_pending_action = ""
	_pending_payload.clear()

func _runtime_status() -> Dictionary:
	if runtime == null or not runtime.has_method("status"):
		return {"ok": false, "bound": false, "session_permission_level": 0, "managed_session": false}
	var value = runtime.status()
	return value if value is Dictionary else {"ok": false, "bound": false}

func _set_busy(value: bool) -> void:
	_busy = value
	_update_actions(_runtime_status())

func _update_actions(current: Dictionary) -> void:
	if _apply_button != null:
		_apply_button.disabled = _busy or not bool(current.get("bound", false))
	if _run_button != null:
		_run_button.disabled = _busy or not bool(current.get("managed_session", false)) or int(current.get("session_permission_level", 0)) < AuroraEvolutionPolicy.LEVEL_SANDBOX_EXPERIMENT
	if _end_button != null:
		_end_button.disabled = _busy

func _render_result(action: String, result: Dictionary) -> void:
	refresh_status()
	if _result_view != null:
		_result_view.text = "%s\n%s" % [action, JSON.stringify(result, "  ")]

func _error(stage: String, message: String) -> Dictionary:
	var result := {"ok": false, "stage": stage, "error": message}
	if _status_label != null:
		_status_label.text = message
	return result

func _level_name(level: int) -> String:
	return {
		0: "Анализ",
		1: "Предложения",
		2: "Изолированные эксперименты",
		3: "Подготовка к проверке применения",
		4: "Проверенная активация"
	}.get(level, "Неизвестный уровень")

func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 121
	add_child(_layer)

	_open_button = Button.new()
	_open_button.name = "EvolutionLauncher"
	_open_button.text = "Развитие ИИ"
	_open_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_open_button.position = Vector2(-210, -64)
	_open_button.size = Vector2(194, 48)
	_open_button.pressed.connect(show_center)
	_layer.add_child(_open_button)

	var mobile := OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))
	if mobile:
		_popup = PopupPanel.new()
		_layer.add_child(_popup)
	else:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("100a1d")
		style.border_color = Color("6c4a92")
		style.set_border_width_all(1)
		style.set_corner_radius_all(0)
		_popup = PersistentDialog.create(_layer, "Развитие ИИ", Vector2i(760, 760), style)
	_popup.name = "EvolutionEngineWindow"
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 10)
	_popup.add_child(margin)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	margin.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)

	var title := Label.new()
	title.text = "Развитие ИИ • %s" % Brand.DISPLAY_NAME
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)
	var safety := Label.new()
	safety.text = "Разрешения только на текущую сессию. Каждый эксперимент требует подтверждения. Публикация запрещена; остановка, откат и защита обновлений обязательны."
	safety.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	safety.modulate = Color(0.82, 0.9, 1.0)
	box.add_child(safety)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status_label)

	_level_selector = OptionButton.new()
	_level_selector.tooltip_text = "Уровень разрешения на текущую сессию"
	for level in range(5):
		_level_selector.add_item("Уровень %d — %s" % [level, _level_name(level)], level)
	box.add_child(_level_selector)
	var level_actions := HFlowContainer.new()
	box.add_child(level_actions)
	_apply_button = Button.new()
	_apply_button.text = "Подтвердить уровень"
	_apply_button.pressed.connect(func(): request_session_level(_level_selector.get_selected_id()))
	level_actions.add_child(_apply_button)
	_end_button = Button.new()
	_end_button.text = "Завершить сессию (уровень 0)"
	_end_button.pressed.connect(end_session_from_user)
	level_actions.add_child(_end_button)

	box.add_child(HSeparator.new())
	_goal_input = LineEdit.new()
	_goal_input.placeholder_text = "Цель улучшения"
	box.add_child(_goal_input)
	_mode_selector = OptionButton.new()
	_mode_selector.add_item("Изолированное расширение", 0)
	_mode_selector.add_item("Изменение ядра — проверка Windows", 1)
	box.add_child(_mode_selector)
	_target_input = LineEdit.new()
	_target_input.placeholder_text = "Цель ядра (необязательно)"
	box.add_child(_target_input)
	_population_input = SpinBox.new()
	_population_input.min_value = MIN_MUTATIONS
	_population_input.max_value = MAX_MUTATIONS
	_population_input.step = 1
	_population_input.value = 5
	var population_row := HBoxContainer.new()
	var population_label := Label.new()
	population_label.text = "Число вариантов (3–10)"
	population_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	population_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	population_row.add_child(population_label)
	population_row.add_child(_population_input)
	box.add_child(population_row)
	_run_button = Button.new()
	_run_button.text = "Подтвердить и запустить эксперимент"
	_run_button.pressed.connect(func():
		request_experiment(
			_goal_input.text,
			"hot" if _mode_selector.selected == 0 else "core",
			_target_input.text,
			int(_population_input.value)
		)
	)
	_run_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_run_button.clip_text = false
	box.add_child(_run_button)

	_result_view = RichTextLabel.new()
	_result_view.custom_minimum_size.y = 160
	_result_view.selection_enabled = true
	var details := Button.new()
	details.text = "Подробности результата"
	details.toggle_mode = true
	details.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	details.toggled.connect(func(expanded): _result_view.visible = expanded)
	box.add_child(details)
	_result_view.hide()
	box.add_child(_result_view)
	var close := Button.new()
	close.name = "EvolutionClose"
	close.text = "←"
	close.tooltip_text = "Закрыть"
	close.custom_minimum_size = Vector2(32, 30)
	close.size_flags_horizontal = Control.SIZE_SHRINK_END
	close.pressed.connect(func(): _popup.hide())
	box.add_child(close)

	_confirmation = ConfirmationDialog.new()
	_confirmation.title = "Подтверждение развития ИИ"
	_confirmation.dialog_autowrap = true
	_confirmation.ok_button_text = "Подтвердить"
	_confirmation.cancel_button_text = "Отмена"
	_confirmation.confirmed.connect(_on_confirmation_confirmed)
	_confirmation.canceled.connect(cancel_pending_action)
	if mobile:
		_layer.add_child(_confirmation)
	else:
		_confirmation.transient = true
		_confirmation.exclusive = true
		_popup.add_child(_confirmation)

func _on_confirmation_confirmed() -> void:
	await confirm_pending_action()
