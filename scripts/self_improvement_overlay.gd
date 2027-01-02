class_name SelfImprovementOverlay
extends Node

const Brand = preload("res://ui/display_brand.gd")
const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")

const HISTORY_PATH := "user://self_improvement_history.json"
const HISTORY_LIMIT := 100

var popup: Window
var goal_input: TextEdit
var status_label: Label
var proposal_view: RichTextLabel
var tournament_button: Button
var _mutation_play: Button
var _mutation_pause: Button
var _mutation_stop: Button
var _mutation_status_label: Label
var extension_list: VBoxContainer
var _content: VBoxContainer
var _standalone_scroll: ScrollContainer
var _standalone_header: HBoxContainer
var _automatic_last_status := ""
var _manual_status_is_idle := true
var _manual_auto_inflight := false
var _manual_auto_signal_seen := false
var _manual_tournament_inflight := false
var _history_summary: Label
var _extension_list_epoch := 0
var _extension_remove_epoch := 0
var _extension_remove_id := ""
var _extension_remove_snapshot: Dictionary = {}
var _extension_remove_manager: RuntimeExtensionManager
var _extension_remove_card: PanelContainer

var history: Array = []
var busy := false
var tournament_requested := 0
var tournament_completed := 0
var tournament_verified := 0

func _ready() -> void:
	_load_history()
	_build_ui()
	call_deferred("_connect_signals")

func show_center() -> void:
	cancel_extension_removal()
	if _content.get_parent() != _standalone_scroll:
		_content.reparent(_standalone_scroll, false)
	_standalone_header.show()
	_refresh_extensions()
	if not busy and not _is_mutation_active() and _manual_status_is_idle: _sync_autonomy_status()
	_refresh_history_summary()
	_fit_popup()
	if popup is PopupPanel:
		popup.popup_centered()
	else:
		PersistentDialog.open(popup, get_window(), popup.size, Vector2i(360, 360), false)

func show_inline(host: VBoxContainer) -> void:
	if not is_instance_valid(host) or not is_instance_valid(_content):
		return
	cancel_extension_removal()
	popup.hide()
	if _content.get_parent() != host:
		_content.reparent(host, false)
	_standalone_header.hide()
	_refresh_extensions()
	if not busy and not _is_mutation_active() and _manual_status_is_idle: _sync_autonomy_status()
	_refresh_history_summary()

func _set_status(message: String) -> void:
	_manual_status_is_idle = false
	status_label.text = message
	status_label.tooltip_text = ""

func _fit_popup() -> void:
	var viewport := get_viewport().get_visible_rect().size
	var gap := 28.0 if OS.get_name() == "Android" else 48.0
	popup.size = Vector2i(
		maxi(360, mini(860, int(viewport.x - gap))),
		maxi(360, mini(800, int(viewport.y - gap)))
	)

func _apply_main_button(button: Button, danger := false) -> void:
	var main := get_parent()
	if main != null and main.has_method("_apply_button"):
		main.call("_apply_button", button, false, danger, false)

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.022, 0.027, 0.048, 0.995)
	style.border_color = Color(0.42, 0.55, 0.94, 0.78)
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	style.shadow_color = Color(0, 0, 0, 0.72)
	style.shadow_size = 18
	return style

func _connect_signals() -> void:
	var improver := _improver()
	if improver != null:
		if not improver.mutation_control_changed.is_connected(_refresh_mutation_controls):
			improver.mutation_control_changed.connect(_refresh_mutation_controls)
		_refresh_mutation_controls(improver.mutation_status())
		if not improver.improvement_stage.is_connected(_on_improvement_stage):
			improver.improvement_stage.connect(_on_improvement_stage)
		if not improver.mutation_population_started.is_connected(_on_mutation_population_started):
			improver.mutation_population_started.connect(_on_mutation_population_started)
		if not improver.mutation_candidate_completed.is_connected(_on_mutation_candidate_completed):
			improver.mutation_candidate_completed.connect(_on_mutation_candidate_completed)
		if not improver.mutation_tournament_completed.is_connected(_on_mutation_tournament_completed):
			improver.mutation_tournament_completed.connect(_on_mutation_tournament_completed)
	var core := _core_pipeline()
	if core != null and not core.mutation_control_changed.is_connected(_refresh_mutation_controls):
		core.mutation_control_changed.connect(_refresh_mutation_controls)
	_refresh_mutation_controls({})
	var coordinator := _coordinator()
	if coordinator != null:
		if not coordinator.autonomous_cycle_completed.is_connected(_on_autonomous_cycle_completed):
			coordinator.autonomous_cycle_completed.connect(_on_autonomous_cycle_completed)
		if not coordinator.autonomous_cycle_failed.is_connected(_on_autonomous_cycle_failed):
			coordinator.autonomous_cycle_failed.connect(_on_autonomous_cycle_failed)

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child(layer)
	var mobile := OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))
	popup = PopupPanel.new() if mobile else Window.new()
	popup.name = "SelfImprovementPopup"
	popup.size = Vector2i(860, 800)
	popup.visible = false
	if popup is PopupPanel:
		popup.add_theme_stylebox_override("panel", _panel_style())
	else:
		popup.title = "Ручное улучшение"
		popup.borderless = true
		popup.close_requested.connect(func(): popup.hide())
	layer.add_child(popup)
	if not popup is PopupPanel:
		var background := Panel.new()
		background.name = "SelfImprovementWindowBackground"
		background.add_to_group("desktop_popup_background")
		background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		background.mouse_filter = Control.MOUSE_FILTER_IGNORE
		background.add_theme_stylebox_override("panel", PersistentDialog.window_background_style(_panel_style()))
		popup.add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 22)
	popup.add_child(margin)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	margin.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 12)
	scroll.add_child(box)
	_content = box
	_standalone_scroll = scroll
	_content.visibility_changed.connect(func():
		if not _extension_surface_visible(): cancel_extension_removal())
	popup.visibility_changed.connect(func():
		if not popup.visible and _content.get_parent() == _standalone_scroll:
			cancel_extension_removal())

	var header := HBoxContainer.new()
	_standalone_header = header
	box.add_child(header)
	var title := Label.new()
	title.text = "Ручное улучшение"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.add_theme_font_size_override("font_size", 26)
	header.add_child(title)
	var close := Button.new()
	close.name = "SelfImprovementCloseButton"
	close.text = "←"
	close.tooltip_text = "Вернуться"
	close.custom_minimum_size = Vector2(32, 30)
	close.pressed.connect(func(): popup.hide())
	_apply_main_button(close)
	header.add_child(close)
	close.custom_minimum_size = Vector2(32, 30)

	var safety := Label.new()
	safety.text = "Изменения применяются только после проверок. Откат сохраняется."
	safety.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	safety.modulate = Color(0.82, 0.88, 0.95)
	box.add_child(safety)

	goal_input = TextEdit.new()
	goal_input.placeholder_text = "Цель улучшения"
	goal_input.custom_minimum_size.y = 56
	goal_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.add_child(goal_input)

	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	box.add_child(actions)
	_mutation_play = _mutation_button(actions, "MutationPlay", "Пуск", "Запустить или продолжить мутации", load("res://assets/ui/trenvoq_kit/icon_mutation_play.svg") as Texture2D, _on_mutation_play)
	tournament_button = _mutation_play
	_mutation_pause = _mutation_button(actions, "MutationPause", "Пауза", "Приостановить на безопасном этапе", load("res://assets/ui/trenvoq_kit/icon_mutation_pause.svg") as Texture2D, _on_mutation_pause)
	_mutation_stop = _mutation_button(actions, "MutationStop", "Стоп", "Остановить и не применять результаты", preload("res://assets/ui/trenvoq_kit/icon_composer_stop.png"), _on_mutation_stop)
	_mutation_status_label = Label.new()
	_mutation_status_label.name = "MutationControlStatus"
	_mutation_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_mutation_status_label)

	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_font_size_override("font_size", 17)
	box.add_child(status_label)

	proposal_view = RichTextLabel.new()
	proposal_view.bbcode_enabled = false
	proposal_view.custom_minimum_size.y = 180
	proposal_view.fit_content = false
	proposal_view.selection_enabled = true
	var details := Button.new()
	details.text = "Техническая диагностика"
	details.toggle_mode = true
	details.size_flags_horizontal = Control.SIZE_SHRINK_END
	details.toggled.connect(func(expanded): proposal_view.visible = expanded)
	box.add_child(details)
	proposal_view.hide()
	box.add_child(proposal_view)

	box.add_child(HSeparator.new())
	var ext_title := Label.new()
	ext_title.text = "Проверенные расширения"
	ext_title.add_theme_font_size_override("font_size", 20)
	box.add_child(ext_title)
	var ext_hint := Label.new()
	ext_hint.text = "Изменение можно отключить или удалить для отката."
	ext_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(ext_hint)
	extension_list = VBoxContainer.new()
	extension_list.add_theme_constant_override("separation", 9)
	box.add_child(extension_list)
	_history_summary = Label.new()
	_history_summary.name = "SelfImprovementHistorySummary"
	_history_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_history_summary)
	_refresh_history_summary()


func _mutation_sources() -> Array:
	var sources: Array = []
	for source in [_improver(), _core_pipeline()]:
		if is_instance_valid(source): sources.append(source)
	return sources

func _is_mutation_active() -> bool:
	for source in _mutation_sources():
		if bool(source.mutation_status().get("active", false)): return true
	return false

# Keep the visible glyph, rather than the source PNG/SVG canvas, at one
# logical size. This also gives Button a real, small intrinsic minimum.
static func player_icon(texture: Texture2D, glyph_size := 18) -> Texture2D:
	if texture == null: return null
	var image := texture.get_image()
	if image == null or image.is_empty(): return texture
	var bounds := image.get_used_rect()
	if bounds.size.x <= 0 or bounds.size.y <= 0: return texture
	var glyph := image.get_region(bounds)
	var scale := float(glyph_size) / float(maxi(bounds.size.x, bounds.size.y))
	glyph.resize(maxi(1, roundi(bounds.size.x * scale)), maxi(1, roundi(bounds.size.y * scale)), Image.INTERPOLATE_LANCZOS)
	var normalized := Image.create_empty(glyph_size, glyph_size, false, Image.FORMAT_RGBA8)
	glyph.convert(Image.FORMAT_RGBA8)
	normalized.blit_rect(glyph, Rect2i(Vector2i.ZERO, glyph.get_size()), (Vector2i(glyph_size, glyph_size) - glyph.get_size()) / 2)
	return ImageTexture.create_from_image(normalized)

# Compact desktop Settings actions share one subdued 1px contour.
# Keep hover/press/focus clearly distinguishable, including danger colors.
static func compact_action_border(color: Color, state: String) -> Color:
	var opacity := 0.46
	match state:
		"hover": opacity = 0.76
		"pressed", "hover_pressed": opacity = 0.86
		"disabled": opacity = 0.42
		"focus": opacity = 1.0
	return Color(color.r, color.g, color.b, color.a * opacity)

static func style_player_control(button: Button, texture: Texture2D, caption: String, hint: String) -> void:
	# Owned style: generic Settings icon conversion and popup flow normalization
	# must not recompute the minimum from the original 64/256-pixel textures.
	button.set_meta(&"settings_compact", true)
	button.set_meta(&"trenvoq_player_control", true)
	button.accessibility_name = caption if not caption.is_empty() else hint
	button.text = caption
	button.tooltip_text = hint
	var desktop := OS.get_name() != "Android" and not bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false))
	var glyph_size := 16 if desktop and caption.is_empty() else 18
	button.icon = player_icon(texture, glyph_size)
	button.expand_icon = false
	button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT if not caption.is_empty() else HORIZONTAL_ALIGNMENT_CENTER
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT if not caption.is_empty() else HORIZONTAL_ALIGNMENT_CENTER
	button.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.clip_text = false
	button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	button.custom_minimum_size = Vector2(64, 30) if desktop and not caption.is_empty() else (Vector2(24, 24) if desktop else (Vector2(84, 30) if not caption.is_empty() else Vector2(28, 28)))
	button.add_theme_constant_override("icon_max_width", glyph_size)
	var gap := 3 if desktop else 4
	button.add_theme_constant_override("h_separation", gap)
	button.add_theme_font_size_override("font_size", 14)
	var margin_left := 6.0 if not caption.is_empty() else (3.0 if desktop else 4.0)
	var margin_right := margin_left
	if desktop and not caption.is_empty():
		# The same condensed face used by Settings also fits when the row is
		# opened on its own. Center the real glyph+label group, not just text.
		var face: Font = preload("res://assets/fonts/settings/SofiaSansCondensed-700.ttf")
		button.add_theme_font_override("font", face)
		var label_width := ceilf(face.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14).x)
		var remaining := 64.0 - float(glyph_size + gap) - label_width
		margin_left = maxf(2.0, floorf(remaining / 2.0))
		margin_right = maxf(2.0, remaining - margin_left)
	var fills := {"normal": Color("#281a3a"), "hover": Color("#3d2656"), "pressed": Color("#50306e"), "hover_pressed": Color("#58367a"), "disabled": Color("#1c1725"), "focus": Color.TRANSPARENT}
	for state in fills:
		var frame := StyleBoxFlat.new()
		frame.bg_color = fills[state]
		var border := Color("#cd9aff") if state == "focus" else (Color("#4b405e") if state == "disabled" else Color("#72529b"))
		frame.border_color = compact_action_border(border, state) if desktop else border
		frame.set_border_width_all(1)
		frame.set_corner_radius_all(7)
		frame.content_margin_left = margin_left
		frame.content_margin_right = margin_right
		frame.content_margin_top = 3 if desktop and caption.is_empty() else 4
		frame.content_margin_bottom = 3 if desktop and caption.is_empty() else 4
		button.add_theme_stylebox_override(state, frame)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, Color("#f4edf9"))
	button.add_theme_color_override("font_disabled_color", Color("#ac9dbd"))
	button.add_theme_color_override("icon_disabled_color", Color(0.65, 0.62, 0.69, 0.65))

# Present only the known program-generated goal templates. Persist the original
# goal untouched for the actual mutation, audit/history and compatibility.
static func display_goal(raw: String) -> String:
	const FAILURE := "Снизить повторяемость последней подтвержденной ошибки AuroraFox без изменения существующего ядра:"
	if raw.begins_with(FAILURE):
		var detail := raw.trim_prefix(FAILURE).strip_edges()
		# Legacy producer serializes a dictionary and may truncate it at 500
		# characters; recognize its specific generated schema, not arbitrary JSON.
		var truncated := detail.length() == 500 and detail.begins_with('{"active":') and detail.contains('"note"')
		var parsed: Variant = JSON.parse_string(detail) if detail.ends_with("}") and not truncated else null
		var schema: bool = parsed is Dictionary and parsed.has("note") and parsed.has("task") and parsed.has("time")
		if schema or truncated:
			if schema and str(parsed.get("note", "")) == "Direct chat model error: Core request cancelled":
				return "Снизить повторяемость ошибки при отмене запроса локального ядра TRENVOQ AI."
			return "Снизить повторяемость последней ошибки TRENVOQ AI без изменения ядра."
	for prefix in ["Восстановить совместимость компонентов AuroraFox: ", "Восстановить интеграцию обязательных инструментов AuroraFox: "]:
		if raw.begins_with(prefix):
			return prefix.replace("AuroraFox", Brand.DISPLAY_NAME) + raw.trim_prefix(prefix)
	var latency_prefix := "Снизить задержку ответа AuroraFox ниже "
	var latency_suffix := " сек без ухудшения качества"
	if raw.begins_with(latency_prefix) and raw.ends_with(latency_suffix) and raw.trim_prefix(latency_prefix).trim_suffix(latency_suffix).is_valid_float():
		return raw.replace(latency_prefix, "Снизить задержку ответа TRENVOQ AI ниже ")
	if raw == "Улучшить точность и полезность ответов AuroraFox небольшим совместимым расширением, сохранив текущие API и поведение старых модулей":
		return raw.replace("AuroraFox", Brand.DISPLAY_NAME)
	if raw == "Повысить устойчивость, качество рассуждений и полезность AuroraFox без регрессий":
		return raw.replace("AuroraFox", Brand.DISPLAY_NAME)
	return raw

func _mutation_button(host: Container, stable_name: String, caption: String, hint: String, texture: Texture2D, action: Callable) -> Button:
	var button := Button.new()
	button.name = stable_name
	_apply_main_button(button)
	# The three mutation actions are icon-only; preserve the former caption in
	# Settings search and the exact operation description for hover/accessibility.
	style_player_control(button, texture, "", hint)
	button.set_meta(&"settings_search_caption", caption + " " + hint)
	if OS.get_name() == "Android" or bool(ProjectSettings.get_setting("aurorafox/testing/mobile_preview", false)):
		button.custom_minimum_size = Vector2(44, 44) # Keep the existing safe mobile target height.
	button.pressed.connect(action)
	host.add_child(button)
	return button

# Expose the producer's actual stage. Unknown/new stages remain explicitly
# unknown; a count is a count, never an invented progress percentage.
func _mutation_stage_text(stage: String) -> String:
	match stage:
		"starting", "external_start", "mutation_population": return "Подготовка"
		"proposal", "before_proposal": return "Создание варианта"
		"proposal_received", "proposal_result", "after_proposal": return "Получен вариант"
		"candidate_test", "runtime_contract_test", "candidate_verification", "after_verification": return "Проверка варианта"
		"workspace", "workspace_create_result": return "Изолированная копия"
		"import", "workspace_import_project_result": return "Импорт копии"
		"candidate", "workspace_write_result", "workspace_read_result": return "Изменение только в копии"
		"godot_test", "workspace_test_result", "before_benchmark": return "Тестирование копии"
		"candidate_checked", "candidate_review", "after_review": return "Результат проверки варианта"
		"competition", "judge_result": return "Сравнение вариантов"
		"winner_final_test", "winner_final_verification", "winner_final_review", "after_independent_verification": return "Повторная проверка победителя"
		"before_staging", "stage_written", "stage_checked", "winner_staged", "winner_pending_store", "before_verified_result", "before_store", "handoff_store": return "Подготовка проверенного результата"
		"result_ready": return "Результат готов к решению о применении"
		"before_availability", "after_availability": return "Проверка доступности ядра"
		"before_model": return "Запрос к локальной модели"
		"after_model": return "Ответ локальной модели получен"
		"before_tool", "after_tool": return "Действие в тестовой копии"
		"handoff_verification", "handoff_review": return "Проверка перед передачей результата"
		"after_apply", "after_editor_apply": return "Проверка результата применения"
		_: return "Точный этап не сообщён"

func _refresh_mutation_controls(_state: Dictionary) -> void:
	if not is_instance_valid(_mutation_status_label):
		return
	var any_active := false
	var any_paused := false
	var any_running_active := false
	var any_unstopped := false
	var any_stopping := false
	var lines: Array[String] = []
	for source in _mutation_sources():
		var state: Dictionary = source.mutation_status()
		var active := bool(state.get("active", false))
		var mode := str(state.get("mode", "running"))
		var waiting := bool(state.get("waiting_at_boundary", false))
		any_active = any_active or active
		any_paused = any_paused or (active and mode == "paused")
		any_running_active = any_running_active or (active and mode == "running")
		any_unstopped = any_unstopped or mode != "stopped"
		any_stopping = any_stopping or (active and mode == "stopped")
		if not active and mode == "running": continue
		var status := "Мутаций нет"
		if active:
			status = "Мутация выполняется"
			if mode == "paused":
				status = "На паузе" if waiting else "Пауза после текущего действия"
			elif mode == "stopped":
				status = "Остановка: ожидаю завершения текущего действия"
			var goal := display_goal(str(state.get("goal", "")).strip_edges())
			status += "\nЦель: " + (goal if not goal.is_empty() else "не указана")
			if str(state.get("origin", "")) == "evolution":
				status += " (эволюция)"
			status += "\nЭтап: " + _mutation_stage_text(str(state.get("stage", "")))
			var requested := int(state.get("requested", 0))
			if requested > 0:
				status += "\nЦель по вариантам: %d • Проверено: %d • Прошли: %d" % [requested, int(state.get("completed", 0)), int(state.get("verified", 0))]
			else:
				status += "\nКоличество вариантов ещё не определено."
		elif mode == "stopped":
			status = "Мутации остановлены"
		elif mode == "paused":
			status = "Мутации приостановлены"
		lines.append(("Ядро: " if source is CoreImprovementPipeline else "Улучшения: ") + status)
	_mutation_play.disabled = any_stopping or (any_active and not any_paused) or (busy and not any_active)
	_mutation_pause.disabled = not any_running_active
	_mutation_stop.disabled = not any_unstopped
	_mutation_status_label.text = "Мутации • В разработке\n" + ("Мутаций нет" if lines.is_empty() else "\n".join(lines))

func _on_mutation_play() -> void:
	var improver := _improver()
	if improver != null and improver._signed_update_busy():
		_set_status("Сначала завершите обновление. Мутация не запущена.")
		return
	var was_active := _is_mutation_active()
	for source in _mutation_sources(): source.resume_mutations()
	if not was_active and improver != null and improver.mutation_admission_open():
		await _run_tournament_now()

func _on_mutation_pause() -> void:
	for source in _mutation_sources(): source.pause_mutations()

func _on_mutation_stop() -> void:
	for source in _mutation_sources(): source.stop_mutations()

func _run_tournament_now() -> void:
	if busy: return
	if goal_input.text.strip_edges().is_empty():
		_set_status("Введите цель улучшения.")
		return
	await _run_improvement(false, goal_input.text.strip_edges())

# Separate live automatic-cycle status from the manual mutation and extension
# inventory. Merely having no installed extensions does not mean idle/busy.
func automatic_check_busy() -> bool:
	var coordinator := _coordinator()
	return busy or (coordinator != null and coordinator._cycle_running)

func automatic_check_text() -> String:
	var coordinator := _coordinator()
	if coordinator == null:
		return "Модуль развития пока недоступен."
	if coordinator._cycle_running or _manual_auto_inflight:
		return "Автоматическая проверка выполняется."
	if busy:
		return "Выполняется ручная проверка."
	if not _automatic_last_status.is_empty():
		return _automatic_last_status
	for row in history:
		if row is Dictionary and str(row.get("kind", "")) in ["autonomous_cycle", "autonomous_cycle_failed", "manual_autonomous_cycle"]:
			var details = row.get("details", {})
			if details is Dictionary:
				return "Последняя проверка: " + _cycle_status_text(details)
	return "Автоматическая проверка не выполняется."

func run_automatic_now(target: Label) -> void:
	if not is_instance_valid(target): return
	if automatic_check_busy():
		target.text = automatic_check_text()
		return
	await _run_improvement(true, "")
	if is_instance_valid(target):
		target.text = automatic_check_text()

func _improvement_platform_supported() -> bool:
	return OS.get_name() in ["Windows", "Android"]

func _request_status(automatic: bool, message: String) -> void:
	_set_status(message)
	if automatic:
		_automatic_last_status = message

func _run_improvement(automatic: bool, custom_goal: String) -> void:
	if busy:
		return
	var improver := _improver()
	var coordinator := _coordinator()
	if improver == null or coordinator == null:
		_request_status(automatic, "Модуль развития пока недоступен.")
		return
	if coordinator._cycle_running:
		_request_status(automatic, "Автоматическая проверка выполняется.")
		return
	if not _improvement_platform_supported():
		_request_status(automatic, "Проверка улучшений доступна в Windows и Android.")
		return
	var master := coordinator.master_ticket()
	if master < 0:
		_request_status(automatic, "Развитие остановлено. Включите его в настройках.")
		return
	_set_busy(true)
	proposal_view.clear()
	if automatic:
		_manual_auto_inflight = true
		_manual_auto_signal_seen = false
		_set_status("Запускаю автоматическую проверку…")
		var cycle: Dictionary = await coordinator.run_autonomous_cycle()
		# Coordinator emits the terminal signal before returning. Only early
		# rejections without a signal need the fallback terminal record.
		if not _manual_auto_signal_seen:
			_record_automatic_result(cycle)
		_manual_auto_inflight = false
	else:
		var population := clampi(int(coordinator.mutation_population_size), SelfImprover.MIN_MUTATIONS, SelfImprover.MAX_MUTATIONS)
		_set_status("Проверяю варианты улучшения для заданной цели…")
		_manual_tournament_inflight = true
		var tournament: Dictionary = await improver.run_mutation_tournament(custom_goal, population)
		_manual_tournament_inflight = false
		if not coordinator.master_ticket_valid(master):
			tournament = {"ok": false, "stage": "master_stop", "error": "Автономность остановлена. Результат не активирован."}
		elif tournament.get("ok", false) and not improver.mutation_result_allowed(tournament):
			tournament = {"ok": false, "stage": "mutation_stopped", "error": "Мутация остановлена или приостановлена. Результат не активирован."}
		elif tournament.get("ok", false):
			var manager := _extensions()
			if manager == null:
				tournament = {"ok": false, "error": "Модуль применения улучшений не подключён", "tournament": tournament}
			else:
				var activation := manager.activate_staged(str(tournament.get("stage_path", "")), str(tournament.get("sha256", "")))
				tournament["activation"] = activation
				tournament["mutation_applied"] = bool(activation.get("ok", false))
		_render_tournament(tournament)
		_add_history("manual_tournament", bool(tournament.get("ok", false)), _compact(tournament))
	_refresh_extensions()
	_set_busy(false)

func _on_mutation_population_started(goal: String, requested: int) -> void:
	tournament_requested = requested
	tournament_completed = 0
	tournament_verified = 0
	var goal_text := display_goal(goal)
	_set_status("Подготавливаю %d вариантов. Цель: %s" % [requested, goal_text])
	proposal_view.text = "Проверка началась\nЦель: %s\nКаждый вариант проверяется отдельно, затем лучший проходит повторную проверку.\n" % goal_text
	_add_history("population_started", true, {"goal": goal, "requested": requested, "platform": OS.get_name()})

func _on_mutation_candidate_completed(candidate: Dictionary) -> void:
	tournament_completed += 1
	if bool(candidate.get("verified", false)):
		tournament_verified += 1
	_set_status("Проверено %d из %d; прошли проверку: %d." % [
		tournament_completed, maxi(tournament_requested, tournament_completed), tournament_verified
	])
	proposal_view.append_text("\n%s | %s | проверка: %s | оценка: %.2f\n%s\n" % [
		str(candidate.get("mutation_tag", "mutation")),
		str(candidate.get("strategy", "")),
		"пройдена" if bool(candidate.get("verified", false)) else "не пройдена",
		float(candidate.get("score", 0.0)),
		str(candidate.get("reason", "")).substr(0, 700)
	])

func _on_mutation_tournament_completed(result: Dictionary) -> void:
	# Owned manual and automatic callers still have to decide activation.
	# Their final outcome is recorded once, after that decision.
	var coordinator := _coordinator()
	if _manual_tournament_inflight or (coordinator != null and coordinator._cycle_running):
		return
	_render_tournament(result)
	_add_history("tournament", bool(result.get("ok", false)), _compact(result))

func _on_improvement_stage(stage: String, details: Dictionary) -> void:
	_set_status({
		"mutation_population": "Подготавливаю варианты улучшения…",
		"candidate_test": "Проверяю очередной вариант…",
		"runtime_contract_test": "Проверяю совместимость изменения…",
		"workspace": "Создаю изолированную копию…",
		"import": "Копирую TRENVOQ AI для проверки…",
		"candidate": "Вношу изменение только в тестовую копию…",
		"godot_test": "Проверяю тестовую копию приложения…",
		"competition": "Сравниваю прошедшие проверку варианты…",
		"winner_final_test": "Повторно проверяю лучший вариант…"
	}.get(stage, "Выполняется проверка улучшения…"))
	if not details.is_empty():
		proposal_view.append_text("\n" + JSON.stringify(_compact(details), "  "))

func _record_automatic_result(report: Dictionary) -> void:
	if _manual_auto_inflight:
		if _manual_auto_signal_seen: return
		_manual_auto_signal_seen = true
	var kind := "manual_autonomous_cycle" if _manual_auto_inflight else ("autonomous_cycle" if bool(report.get("ok", false)) else "autonomous_cycle_failed")
	_automatic_last_status = _cycle_status_text(report)
	_render_cycle(report)
	_add_history(kind, bool(report.get("ok", false)), _compact(report))
	_refresh_extensions()

func _on_autonomous_cycle_completed(report: Dictionary) -> void:
	_record_automatic_result(report)

func _on_autonomous_cycle_failed(report: Dictionary) -> void:
	_record_automatic_result(report)

func _render_tournament(result: Dictionary) -> void:
	if result.is_empty():
		return
	var ok := bool(result.get("ok", false))
	var applied := bool(result.get("mutation_applied", false))
	var winner_value = result.get("winner", {})
	var winner: Dictionary = winner_value if winner_value is Dictionary else {}
	if ok:
		_set_status("Проверено вариантов: %d. Прошли проверку: %d. %s" % [
			int(result.get("population_size", 0)),
			int(result.get("verified_count", 0)),
			"Применено." if applied else ("Проверен, но не применён: ошибка активации." if result.get("activation", {}) is Dictionary and not result.get("activation", {}).is_empty() and not bool(result.get("activation", {}).get("ok", false)) else "Подготовлено, не применено.")
		])
	else:
		_set_status("Проверка не пройдена; улучшение не применено.")
	var lines: Array[String] = []
	lines.append("Результат проверки")
	if not ok: lines.append("Причина: " + str(result.get("error", "не прошёл обязательные тесты")))
	lines.append("Платформа: %s • результат: %s • вариантов: %s • проверено: %s" % [str(result.get("platform", OS.get_name())), ("успех" if ok else "ошибка"), str(result.get("population_size", 0)), str(result.get("verified_count", 0))])
	if not winner.is_empty():
		lines.append("Победитель: %s" % str(winner.get("path", "")))
		lines.append("Стратегия: %s" % str(winner.get("strategy", "")))
		lines.append("Итоговая оценка: %.2f" % float(winner.get("score", 0.0)))
		lines.append("Причина: %s" % str(winner.get("reason", "")))
	lines.append("\nСравнение вариантов:")
	for item in result.get("scoreboard", []):
		if item is Dictionary:
			lines.append("%s | %.2f | базовая %.2f | проверка %.2f | %s" % [
				str(item.get("mutation_tag", "mutation")),
				float(item.get("score", 0.0)),
				float(item.get("base_score", 0.0)),
				float(item.get("judge_score", 0.0)),
				str(item.get("strategy", ""))
			])
	proposal_view.text = "\n".join(lines)

func _cycle_status_text(report: Dictionary) -> String:
	if not bool(report.get("ok", false)):
		if str(report.get("stage", "")) == "master_stop":
			return "Автоматическая проверка остановлена. Улучшение не применено."
		if str(report.get("stage", "")) == "compatibility":
			return "Автоматическая проверка не прошла проверку совместимости. Улучшение не применено."
		return "Автоматическая проверка не выполнена. Улучшение не применено."
	var tournament = report.get("tournament", {})
	if tournament is Dictionary and not tournament.is_empty():
		var final_view: Dictionary = tournament.duplicate()
		if report.get("activation") is Dictionary:
			final_view["activation"] = report["activation"]
		return "Автоматическая проверка: " + _tournament_status_text(final_view, bool(report.get("mutation_applied", false)))
	return "Автоматическая проверка завершена. Исследование: %s; проверка изменений: %s; улучшение: %s." % [
		"запускалось" if bool(report.get("research_attempted", false)) else "не запускалось",
		"запускалась, результат не получен" if bool(report.get("mutation_attempted", false)) else "не запускалась",
		"применено" if bool(report.get("mutation_applied", false)) else "не применено"
	]

func _tournament_status_text(result: Dictionary, applied: bool) -> String:
	if not bool(result.get("ok", false)):
		var message := "Проверка завершена: приоритет у обновления." if str(result.get("stage", "")) == "mutation_update_pending" else ("Проверка остановлена." if str(result.get("stage", "")) in ["mutation_stopped", "master_stop"] else "Проверка не пройдена.")
		if result.has("population_size") and result.has("verified_count"):
			message += " Вариантов: %d; прошли проверку: %d." % [int(result["population_size"]), int(result["verified_count"])]
		return message + " Улучшение не применено."
	var activation = result.get("activation", {})
	var outcome := "улучшение применено" if applied else ("ошибка активации, улучшение не применено" if activation is Dictionary and not activation.is_empty() and not bool(activation.get("ok", false)) else "улучшение не применено")
	return "Вариантов: %d; прошли проверку: %d; %s." % [
		int(result.get("population_size", 0)), int(result.get("verified_count", 0)),
		outcome
	]

func _render_cycle(report: Dictionary) -> void:
	if report.is_empty():
		_set_status("Автоматическая проверка: результат не получен.")
		return
	var tournament = report.get("tournament", {})
	if bool(report.get("ok", false)) and tournament is Dictionary and not tournament.is_empty():
		var view: Dictionary = tournament.duplicate(true)
		view["mutation_applied"] = bool(report.get("mutation_applied", false))
		if report.get("activation", {}) is Dictionary:
			view["activation"] = report.get("activation", {})
		_render_tournament(view)
	else:
		proposal_view.text = JSON.stringify(_compact(report), "  ")
	_set_status(_cycle_status_text(report))

func _refresh_extensions() -> void:
	if extension_list == null:
		return
	cancel_extension_removal()
	_extension_list_epoch += 1
	var row_epoch := _extension_list_epoch
	for child in extension_list.get_children():
		child.hide()
		child.queue_free()
	var manager := _extensions()
	if manager == null:
		var missing := Label.new()
		missing.text = "Список улучшений недоступен."
		extension_list.add_child(missing)
		return
	var items := manager.list_extensions()
	if items.is_empty():
		var empty := Label.new()
		empty.text = "Проверенных расширений пока нет."
		extension_list.add_child(empty)
		return
	for item in items:
		var card := PanelContainer.new()
		extension_list.add_child(card)
		var content := VBoxContainer.new()
		content.add_theme_constant_override("separation", 7)
		card.add_child(content)
		var label := Label.new()
		var tool_names: PackedStringArray = PackedStringArray(item.get("tools", []))
		label.text = "%s • %s" % [
			str(item.get("name", item.get("id", "Улучшение"))),
			"активно" if bool(item.get("active", false)) else "выключено"
		]
		if not tool_names.is_empty(): label.tooltip_text = "Инструменты: " + ", ".join(tool_names)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		content.add_child(label)
		var actions := HFlowContainer.new()
		actions.add_theme_constant_override("h_separation", 8)
		actions.add_theme_constant_override("v_separation", 8)
		content.add_child(actions)
		var id := str(item.get("id", ""))
		var display_name := str(item.get("name", id))
		var toggle := Button.new()
		toggle.text = "Отключить" if bool(item.get("active", false)) else "Включить"
		toggle.pressed.connect(func():
			if row_epoch == _extension_list_epoch and _extension_surface_visible() and _extension_remove_id.is_empty(): _toggle_extension(id))
		_apply_main_button(toggle)
		actions.add_child(toggle)
		var remove := Button.new()
		remove.icon = preload("res://assets/ui/icon_delete.svg")
		remove.name = "RemoveRuntimeExtension"
		remove.text = "Удалить"
		remove.tooltip_text = "Удалить улучшение"
		remove.expand_icon = true
		remove.add_theme_constant_override("icon_max_width", 19)
		remove.pressed.connect(func():
			if row_epoch == _extension_list_epoch: _confirm_remove_extension(id, display_name))
		_apply_main_button(remove, true)
		remove.custom_minimum_size = Vector2(90, 30)
		remove.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		toggle.custom_minimum_size.y = 25
		actions.add_child(remove)

func _toggle_extension(id: String) -> void:
	var manager := _extensions()
	if manager == null:
		return
	var was_active := manager.active_instances.has(id)
	var result := manager.deactivate(id) if was_active else manager.enable(id)
	if result.get("ok", false):
		_set_status("Улучшение отключено." if was_active else "Улучшение включено.")
	else:
		_set_status("Не удалось изменить улучшение. См. диагностику.")
		proposal_view.text = JSON.stringify(_compact(result), "  ")
	_add_history("deactivate" if was_active else "enable", bool(result.get("ok", false)), {"id": id, "error": result.get("error", "")})
	_refresh_extensions()

func _extension_surface_visible() -> bool:
	if not is_instance_valid(_content) or not _content.is_visible_in_tree():
		return false
	var window := _content.get_window()
	return is_instance_valid(window) and window.visible

func _extension_snapshot(manager: RuntimeExtensionManager, id: String) -> Dictionary:
	if not is_instance_valid(manager): return {}
	for item in manager.list_extensions():
		if str(item.get("id", "")) == id: return item.duplicate(true)
	return {}

# Invalidate before any deferred tree changes, even when called via visibility_changed.
func cancel_extension_removal() -> bool:
	if _extension_remove_id.is_empty(): return false
	_extension_remove_epoch += 1
	_extension_remove_id = ""
	_extension_remove_snapshot = {}
	_extension_remove_manager = null
	var card := _extension_remove_card
	_extension_remove_card = null
	if is_instance_valid(card): card.queue_free()
	_restore_extension_list.call_deferred(_extension_remove_epoch)
	return true

func _restore_extension_list(epoch: int) -> void:
	if epoch == _extension_remove_epoch and _extension_remove_id.is_empty() and is_instance_valid(extension_list):
		extension_list.show()

func _confirm_remove_extension(id: String, _display_name := "") -> void:
	if not _extension_surface_visible() or not _extension_remove_id.is_empty() or id.is_empty():
		return
	var manager := _extensions()
	var snapshot := _extension_snapshot(manager, id)
	if snapshot.is_empty(): return
	_extension_remove_epoch += 1
	var ticket := _extension_remove_epoch
	_extension_remove_id = id
	_extension_remove_snapshot = snapshot
	_extension_remove_manager = manager
	var card := PanelContainer.new()
	card.name = "RuntimeExtensionRemoveConfirmation"
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#181022")
	style.border_color = Color("#8961b4")
	style.set_border_width_all(1)
	style.set_corner_radius_all(0)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	card.add_theme_stylebox_override("panel", style)
	_content.add_child(card)
	_content.move_child(card, extension_list.get_index())
	_extension_remove_card = card
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	card.add_child(box)
	var title := Label.new()
	title.text = "Удалить улучшение?"
	title.add_theme_font_size_override("font_size", 18)
	box.add_child(title)
	var message := Label.new()
	message.text = "Удалить улучшение «%s»? Его инструменты будут отключены, а сохранённый модуль удалён." % str(snapshot.get("name", id))
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(message)
	var actions := HFlowContainer.new()
	box.add_child(actions)
	var cancel := Button.new()
	cancel.name = "CancelRuntimeExtensionRemoval"
	cancel.text = "Отмена"
	_apply_main_button(cancel)
	cancel.custom_minimum_size = Vector2(105, 34)
	actions.add_child(cancel)
	cancel.pressed.connect(func():
		if ticket == _extension_remove_epoch: cancel_extension_removal())
	var confirm := Button.new()
	confirm.name = "ConfirmRuntimeExtensionRemoval"
	confirm.text = "Удалить"
	confirm.icon = preload("res://assets/ui/icon_delete.svg")
	_apply_main_button(confirm, true)
	confirm.custom_minimum_size = Vector2(105, 34)
	actions.add_child(confirm)
	confirm.pressed.connect(func(): _accept_extension_removal(ticket))
	extension_list.hide()
	cancel.grab_focus()
	_focus_extension_removal.call_deferred(ticket, cancel)

func _focus_extension_removal(ticket: int, cancel: Button) -> void:
	if ticket != _extension_remove_epoch or not _extension_surface_visible() or not is_instance_valid(cancel):
		return
	var ancestor := cancel.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(cancel)
			break
		ancestor = ancestor.get_parent()

func _accept_extension_removal(ticket: int) -> void:
	if ticket != _extension_remove_epoch or _extension_remove_id.is_empty() or not _extension_surface_visible():
		return
	var id := _extension_remove_id
	var manager := _extensions()
	var unchanged := is_instance_valid(manager) and manager == _extension_remove_manager and _extension_snapshot(manager, id) == _extension_remove_snapshot
	cancel_extension_removal()
	if not unchanged:
		_set_status("Улучшение изменилось. Проверьте его и подтвердите удаление заново.")
		_refresh_extensions()
		return
	_remove_extension(id)

func _remove_extension(id: String) -> void:
	var manager := _extensions()
	if manager == null:
		return
	var result := manager.remove_extension(id)
	if result.get("ok", false):
		_set_status("Улучшение удалено.")
	else:
		_set_status("Не удалось удалить улучшение. См. диагностику.")
		proposal_view.text = JSON.stringify(_compact(result), "  ")
	_add_history("remove", bool(result.get("ok", false)), {"id": id, "error": result.get("error", "")})
	_refresh_extensions()

func _sync_autonomy_status() -> void:
	var coordinator := _coordinator()
	if coordinator == null:
		_set_status("Развитие пока недоступно.")
		_manual_status_is_idle = true
		return
	if OS.get_name() not in ["Windows", "Android"]:
		_set_status("Проверка улучшений доступна в Windows и Android.")
	else:
		_set_status("Развитие включено. Укажите цель." if coordinator.autonomous_enabled else "Развитие выключено.")
	_manual_status_is_idle = true

func _set_busy(value: bool) -> void:
	busy = value
	var improver := _improver()
	if improver != null:
		_refresh_mutation_controls(improver.mutation_status())
	else:
		tournament_button.disabled = value

func _improver() -> SelfImprover:
	var main := get_parent()
	if main == null:
		return null
	var value = main.get("improver")
	return value as SelfImprover

func _core_pipeline() -> CoreImprovementPipeline:
	var main := get_parent()
	return main.get_node_or_null("CoreImprovementPipeline") as CoreImprovementPipeline if main != null else null

func _extensions() -> RuntimeExtensionManager:
	var main := get_parent()
	if main == null:
		return null
	return main.get_node_or_null("RuntimeExtensions") as RuntimeExtensionManager

func _coordinator() -> AuroraAutonomousCoordinator:
	var main := get_parent()
	if main == null:
		return null
	return main.get_node_or_null("AutonomousCoordinator") as AuroraAutonomousCoordinator

func _compact(value: Variant) -> Variant:
	if value is Dictionary:
		var out: Dictionary = value.duplicate(true)
		for key in out.keys():
			if key in ["content", "proposal"]:
				var text := str(out[key])
				out[key] = OwnerResourcePolicy.clip(text, "improvement_ui_detail_chars")
		return out
	if value is Array:
		var arr: Array = value
		return arr.slice(0, OwnerResourcePolicy.count(arr.size(), "improvement_ui_detail_items"))
	return value

func _history_timestamp(row: Dictionary) -> String:
	var stamp := str(row.get("time", ""))
	# Existing history stores UTC ISO datetime; do not silently relabel as local.
	if stamp.length() == 19 and stamp.substr(10, 1) == "T":
		return stamp.replace("T", " ") + " UTC"
	return "Дата неизвестна"

func _history_outcome(row: Dictionary) -> String:
	var kind := str(row.get("kind", ""))
	var value = row.get("details", {})
	var details: Dictionary = value if value is Dictionary else {}
	if kind == "population_started":
		return "начата, запрошено вариантов: %d" % int(details.get("requested", 0))
	if kind in ["manual_autonomous_cycle", "autonomous_cycle", "autonomous_cycle_failed"]:
		return _cycle_status_text(details).trim_prefix("Автоматическая проверка ").trim_prefix("Автоматическая проверка: ")
	if kind in ["manual_tournament", "tournament"]:
		return _tournament_status_text(details, bool(details.get("mutation_applied", false)))
	return "выполнено" if bool(row.get("ok", false)) else "не выполнено"

func _legacy_history_duplicate(newer: Dictionary, older: Dictionary) -> bool:
	# Only collapse the known adjacent same-second manual-auto/signal duplicate
	# with identical report; never delete or rewrite historical storage.
	return str(newer.get("kind", "")) == "manual_autonomous_cycle" and str(older.get("kind", "")) in ["autonomous_cycle", "autonomous_cycle_failed"] and not str(newer.get("time", "")).is_empty() and newer.get("time") == older.get("time") and newer.get("details") == older.get("details") and newer.get("ok") == older.get("ok")

func _refresh_history_summary() -> void:
	if not is_instance_valid(_history_summary): return
	var labels := {"manual_autonomous_cycle":"Автоматическая проверка", "manual_tournament":"Ручная проверка", "tournament":"Сравнение вариантов", "autonomous_cycle":"Автоматическая проверка", "autonomous_cycle_failed":"Автоматическая проверка", "enable":"Включение улучшения", "deactivate":"Отключение улучшения", "remove":"Удаление улучшения", "population_started":"Начало проверки"}
	var lines: Array[String] = ["История улучшений"]
	var previous: Dictionary = {}
	for row in history:
		if not row is Dictionary: continue
		var duplicate := _legacy_history_duplicate(previous, row)
		previous = row
		if duplicate: continue
		var label := str(labels.get(str(row.get("kind", "")), "Проверка"))
		var details = row.get("details", {})
		var goal := ""
		if details is Dictionary and details.get("goal") is String:
			goal = display_goal(str(details.get("goal"))).replace("\n", " ").replace("\r", " ").strip_edges()
			if goal.length() > 96: goal = goal.left(96) + "…"
		lines.append("%s • %s — %s%s" % [_history_timestamp(row), label, _history_outcome(row), (" • Цель: " + goal) if not goal.is_empty() else ""])
		if lines.size() >= 6: break
	if lines.size() == 1: lines.append("Проверок пока нет.")
	_history_summary.text = "\n".join(lines)

func _add_history(kind: String, ok: bool, details: Dictionary) -> void:
	history.push_front({"time": Time.get_datetime_string_from_system(true), "kind": kind, "ok": ok, "details": details})
	var cap := OwnerResourcePolicy.value("improvement_ui_history_items")
	if cap > 0 and history.size() > cap:
		history.resize(cap)
	_save_history()
	_refresh_history_summary()

func _load_history() -> void:
	var f := FileAccess.open(HISTORY_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if parsed is Dictionary and parsed.get("history", []) is Array:
		history = parsed.get("history", [])

func _save_history() -> void:
	var f := FileAccess.open(HISTORY_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"history": history}, "  "))
		f.close()
