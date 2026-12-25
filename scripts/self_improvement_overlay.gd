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
var extension_list: VBoxContainer
var _content: VBoxContainer
var _standalone_scroll: ScrollContainer
var _standalone_header: HBoxContainer
var _automatic_status_target: Label
var _history_summary: Label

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
	if _content.get_parent() != _standalone_scroll:
		_content.reparent(_standalone_scroll, false)
	_standalone_header.show()
	_refresh_extensions()
	if not busy: _sync_autonomy_status()
	_refresh_history_summary()
	_fit_popup()
	if popup is PopupPanel:
		popup.popup_centered()
	else:
		PersistentDialog.open(popup, get_window(), popup.size, Vector2i(360, 360), false)

func show_inline(host: VBoxContainer) -> void:
	if not is_instance_valid(host) or not is_instance_valid(_content):
		return
	popup.hide()
	if _content.get_parent() != host:
		_content.reparent(host, false)
	_standalone_header.hide()
	_refresh_extensions()
	if not busy: _sync_autonomy_status()
	_refresh_history_summary()

func _set_status(message: String) -> void:
	status_label.text = message
	status_label.tooltip_text = ""
	if is_instance_valid(_automatic_status_target):
		_automatic_status_target.text = message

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
		if not improver.improvement_stage.is_connected(_on_improvement_stage):
			improver.improvement_stage.connect(_on_improvement_stage)
		if not improver.mutation_population_started.is_connected(_on_mutation_population_started):
			improver.mutation_population_started.connect(_on_mutation_population_started)
		if not improver.mutation_candidate_completed.is_connected(_on_mutation_candidate_completed):
			improver.mutation_candidate_completed.connect(_on_mutation_candidate_completed)
		if not improver.mutation_tournament_completed.is_connected(_on_mutation_tournament_completed):
			improver.mutation_tournament_completed.connect(_on_mutation_tournament_completed)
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
		background.add_theme_stylebox_override("panel", _panel_style())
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

	var autonomous := Label.new()
	autonomous.text = "Укажите, что нужно улучшить."
	autonomous.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(autonomous)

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
	tournament_button = Button.new()
	tournament_button.text = "Запустить проверку"
	tournament_button.pressed.connect(_run_tournament_now)
	tournament_button.tooltip_text = "Запустить проверку заданной цели."
	_apply_main_button(tournament_button)
	actions.add_child(tournament_button)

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


func _run_tournament_now() -> void:
	if busy: return
	if goal_input.text.strip_edges().is_empty():
		_set_status("Введите цель улучшения.")
		return
	await _run_improvement(false, goal_input.text.strip_edges())

func run_automatic_now(target: Label) -> void:
	if not is_instance_valid(target): return
	if busy:
		target.text = "Проверка уже выполняется."
		return
	_automatic_status_target = target
	await _run_improvement(true, "")
	_automatic_status_target = null

func _run_improvement(automatic: bool, custom_goal: String) -> void:
	if busy:
		return
	var improver := _improver()
	var coordinator := _coordinator()
	if improver == null or coordinator == null:
		_set_status("Модуль развития пока недоступен.")
		return
	if coordinator._cycle_running:
		_set_status("Проверка уже выполняется.")
		return
	if OS.get_name() not in ["Windows", "Android"]:
		_set_status("Проверка улучшений доступна в Windows и Android.")
		return
	var master := coordinator.master_ticket()
	if master < 0:
		_set_status("Развитие остановлено. Включите его в настройках.")
		return
	_set_busy(true)
	proposal_view.clear()
	if automatic:
		_set_status("Запускаю автоматическую проверку…")
		var cycle: Dictionary = await coordinator.run_autonomous_cycle()
		_render_cycle(cycle)
		_add_history("manual_autonomous_cycle", bool(cycle.get("ok", false)), _compact(cycle))
	else:
		var population := clampi(int(coordinator.mutation_population_size), SelfImprover.MIN_MUTATIONS, SelfImprover.MAX_MUTATIONS)
		_set_status("Проверяю варианты улучшения для заданной цели…")
		var tournament: Dictionary = await improver.run_mutation_tournament(custom_goal, population)
		if not coordinator.master_ticket_valid(master):
			tournament = {"ok": false, "error": "Автономность остановлена. Результат не активирован."}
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
	_set_status("Подготавливаю %d вариантов. Цель: %s" % [requested, goal])
	proposal_view.text = "Проверка началась\nЦель: %s\nКаждый вариант проверяется отдельно, затем лучший проходит повторную проверку.\n" % goal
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

func _on_autonomous_cycle_completed(report: Dictionary) -> void:
	_render_cycle(report)
	_add_history("autonomous_cycle", bool(report.get("ok", false)), _compact(report))
	_refresh_extensions()

func _on_autonomous_cycle_failed(report: Dictionary) -> void:
	_set_status("Автоматическая проверка не применила изменение. См. диагностику.")
	proposal_view.text = JSON.stringify(_compact(report), "  ")
	_add_history("autonomous_cycle_failed", false, _compact(report))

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

func _render_cycle(report: Dictionary) -> void:
	if report.is_empty():
		return
	var tournament = report.get("tournament", {})
	if tournament is Dictionary and not tournament.is_empty():
		var view: Dictionary = tournament.duplicate(true)
		view["mutation_applied"] = bool(report.get("mutation_applied", false))
		if report.get("activation", {}) is Dictionary:
			view["activation"] = report.get("activation", {})
		_render_tournament(view)
		return
	_set_status("Автоматическая проверка завершена. Исследование: %s; проверка: %s; улучшение: %s." % [
		"запускалось" if bool(report.get("research_attempted", false)) else "не запускалось",
		"запускалась" if bool(report.get("mutation_attempted", false)) else "не запускалась",
		"применено" if bool(report.get("mutation_applied", false)) else "не применено"
	])
	proposal_view.text = JSON.stringify(_compact(report), "  ")

func _refresh_extensions() -> void:
	if extension_list == null:
		return
	for child in extension_list.get_children():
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
		toggle.pressed.connect(func(): _toggle_extension(id))
		_apply_main_button(toggle)
		actions.add_child(toggle)
		var remove := Button.new()
		remove.icon = preload("res://assets/ui/icon_delete.svg")
		remove.tooltip_text = "Удалить улучшение"
		remove.expand_icon = true
		remove.add_theme_constant_override("icon_max_width", 19)
		remove.pressed.connect(func(): _confirm_remove_extension(id, display_name))
		_apply_main_button(remove, true)
		remove.custom_minimum_size = Vector2(25, 25)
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

func _confirm_remove_extension(id: String, display_name := "") -> void:
	var confirm := ConfirmationDialog.new()
	confirm.title = "Удалить улучшение?"
	confirm.dialog_text = "Удалить улучшение «%s»? Его изменения могут быть отменены." % (display_name if not display_name.is_empty() else id)
	confirm.ok_button_text = "Удалить"
	confirm.cancel_button_text = "Отмена"
	confirm.transient = true
	confirm.exclusive = true
	var parent := _content.get_window()
	if parent == null: return
	parent.add_child(confirm)
	confirm.confirmed.connect(func(): _remove_extension(id); confirm.queue_free(), CONNECT_ONE_SHOT)
	confirm.canceled.connect(confirm.queue_free, CONNECT_ONE_SHOT)
	confirm.close_requested.connect(confirm.queue_free, CONNECT_ONE_SHOT)
	confirm.popup_centered(Vector2i(maxi(280, mini(420, parent.size.x - 20)), 160))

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
		return
	if OS.get_name() not in ["Windows", "Android"]:
		_set_status("Проверка улучшений доступна в Windows и Android.")
	else:
		_set_status("Развитие включено. Укажите цель." if coordinator.autonomous_enabled else "Развитие выключено.")

func _set_busy(value: bool) -> void:
	busy = value
	tournament_button.disabled = value

func _improver() -> SelfImprover:
	var main := get_parent()
	if main == null:
		return null
	var value = main.get("improver")
	return value as SelfImprover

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

func _refresh_history_summary() -> void:
	if not is_instance_valid(_history_summary): return
	var labels := {"manual_autonomous_cycle":"Автоматическая проверка", "manual_tournament":"Ручная проверка", "tournament":"Сравнение вариантов", "autonomous_cycle":"Автоматическая проверка", "autonomous_cycle_failed":"Автоматическая проверка", "enable":"Включение улучшения", "deactivate":"Отключение улучшения", "remove":"Удаление улучшения", "population_started":"Начало проверки"}
	var lines: Array[String] = ["История улучшений"]
	for row in history.slice(0, 5):
		if row is Dictionary:
			var label := str(labels.get(str(row.get("kind", "")), "Проверка"))
			lines.append("%s — %s" % [label, "выполнено" if bool(row.get("ok", false)) else "не выполнено"])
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
