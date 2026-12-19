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
	_refresh_extensions()
	_sync_autonomy_status()
	_fit_popup()
	if popup is PopupPanel:
		popup.popup_centered()
	else:
		PersistentDialog.open(popup, get_window(), popup.size, Vector2i(640, 520),
			OS.get_name() == "Windows" and not OS.has_feature("editor"))

func _fit_popup() -> void:
	var viewport := get_viewport().get_visible_rect().size
	var gap := 28.0 if OS.get_name() == "Android" else 48.0
	popup.size = Vector2i(
		maxi(360, mini(860, int(viewport.x - gap))),
		maxi(520, mini(800, int(viewport.y - gap)))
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
	style.set_corner_radius_all(18)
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
		popup.title = "Центр самообучения"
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

	var header := HBoxContainer.new()
	box.add_child(header)
	var title := Label.new()
	title.text = "Центр самообучения"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.add_theme_font_size_override("font_size", 26)
	header.add_child(title)
	var close := Button.new()
	close.name = "SelfImprovementCloseButton"
	close.text = "Закрыть"
	close.pressed.connect(func(): popup.hide())
	_apply_main_button(close)
	header.add_child(close)

	var autonomous := Label.new()
	autonomous.text = "%s создаёт отдельные варианты для проверки и отбрасывает те, что не прошли обязательные тесты." % Brand.DISPLAY_NAME
	autonomous.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(autonomous)

	var safety := Label.new()
	safety.text = "Непрошедшая тесты мутация не активируется. Проверки выполняются в предусмотренном для платформы изолированном контуре; рабочая версия и возможность отката сохраняются."
	safety.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	safety.modulate = Color(0.82, 0.88, 0.95)
	box.add_child(safety)

	goal_input = TextEdit.new()
	goal_input.placeholder_text = "Необязательно: цель для внеочередной проверки улучшений. Пустое поле оставляет выбор цели автономному контуру."
	goal_input.custom_minimum_size.y = 92
	goal_input.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.add_child(goal_input)

	var actions := HFlowContainer.new()
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	box.add_child(actions)
	tournament_button = Button.new()
	tournament_button.text = "Запустить внеочередную проверку"
	tournament_button.pressed.connect(_run_tournament_now)
	_apply_main_button(tournament_button)
	actions.add_child(tournament_button)

	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_font_size_override("font_size", 17)
	box.add_child(status_label)

	proposal_view = RichTextLabel.new()
	proposal_view.bbcode_enabled = false
	proposal_view.custom_minimum_size.y = 250
	proposal_view.fit_content = false
	proposal_view.selection_enabled = true
	box.add_child(proposal_view)

	box.add_child(HSeparator.new())
	var ext_title := Label.new()
	ext_title.text = "Проверенные runtime-расширения"
	ext_title.add_theme_font_size_override("font_size", 20)
	box.add_child(ext_title)
	var ext_hint := Label.new()
	ext_hint.text = "Здесь показаны сохранённые победители. Любое расширение можно вручную отключить или удалить для отката."
	ext_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(ext_hint)
	extension_list = VBoxContainer.new()
	extension_list.add_theme_constant_override("separation", 9)
	box.add_child(extension_list)


func _run_tournament_now() -> void:
	if busy:
		return
	var improver := _improver()
	var coordinator := _coordinator()
	if improver == null or coordinator == null:
		status_label.text = "Автономный контур ещё не подключён."
		return
	if OS.get_name() not in ["Windows", "Android"]:
		status_label.text = "Автоматический турнир мутаций поддерживается в Windows и Android сборках %s." % Brand.DISPLAY_NAME
		return
	var master := coordinator.master_ticket()
	if master < 0:
		status_label.text = "Автономность остановлена. Включите её в настройках."
		return
	_set_busy(true)
	proposal_view.clear()
	var custom_goal := goal_input.text.strip_edges()
	if custom_goal.is_empty():
		status_label.text = "Запускаю внеочередной полный автономный цикл…"
		var cycle: Dictionary = await coordinator.run_autonomous_cycle()
		_render_cycle(cycle)
		_add_history("manual_autonomous_cycle", bool(cycle.get("ok", false)), _compact(cycle))
	else:
		var population := clampi(int(coordinator.mutation_population_size), SelfImprover.MIN_MUTATIONS, SelfImprover.MAX_MUTATIONS)
		status_label.text = "Запускаю турнир из %d+ разных мутаций для заданной цели…" % population
		var tournament: Dictionary = await improver.run_mutation_tournament(custom_goal, population)
		if not coordinator.master_ticket_valid(master):
			tournament = {"ok": false, "error": "Автономность остановлена. Результат не активирован."}
		elif tournament.get("ok", false):
			var manager := _extensions()
			if manager == null:
				tournament = {"ok": false, "error": "RuntimeExtensionManager не подключён", "tournament": tournament}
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
	status_label.text = "Эволюция: создаю %d независимых мутаций. Цель: %s" % [requested, goal]
	proposal_view.text = "Турнир запущен\nЦель: %s\nПлан: 3–10 мутаций → отдельный тест каждой → соревнование → повторный тест победителя → автоматическая активация.\n" % goal
	_add_history("population_started", true, {"goal": goal, "requested": requested, "platform": OS.get_name()})

func _on_mutation_candidate_completed(candidate: Dictionary) -> void:
	tournament_completed += 1
	if bool(candidate.get("verified", false)):
		tournament_verified += 1
	status_label.text = "Эволюция: проверено %d/%d, прошли тесты %d. Последняя: %s — %s" % [
		tournament_completed,
		maxi(tournament_requested, tournament_completed),
		tournament_verified,
		str(candidate.get("mutation_tag", "mutation")),
		"допущена" if bool(candidate.get("verified", false)) else "выбыла"
	]
	proposal_view.append_text("\n%s | %s | verified=%s | score=%.2f\n%s\n" % [
		str(candidate.get("mutation_tag", "mutation")),
		str(candidate.get("strategy", "")),
		str(candidate.get("verified", false)),
		float(candidate.get("score", 0.0)),
		str(candidate.get("reason", "")).substr(0, 700)
	])

func _on_mutation_tournament_completed(result: Dictionary) -> void:
	_render_tournament(result)
	_add_history("tournament", bool(result.get("ok", false)), _compact(result))

func _on_improvement_stage(stage: String, details: Dictionary) -> void:
	status_label.text = {
		"mutation_population": "Эволюция: создаю разные мутации…",
		"candidate_test": "Эволюция: запускаю отдельный тест очередной мутации…",
		"runtime_contract_test": "Эволюция: компилирую мутацию и проверяю её runtime-контракт/self-test…",
		"workspace": "Эволюция: создаю отдельную песочницу…",
		"import": "Эволюция: копирую AuroraFox в песочницу…",
		"candidate": "Эволюция: вношу мутацию только в рабочую копию…",
		"godot_test": "Эволюция: Godot 4.7.1 тестирует полную копию…",
		"competition": "Эволюция: прошедшие мутации соревнуются…",
		"winner_final_test": "Эволюция: победитель проходит финальный повторный тест…"
	}.get(stage, "Эволюция: " + stage)
	if not details.is_empty():
		status_label.tooltip_text = JSON.stringify(details)

func _on_autonomous_cycle_completed(report: Dictionary) -> void:
	_render_cycle(report)
	_add_history("autonomous_cycle", bool(report.get("ok", false)), _compact(report))
	_refresh_extensions()

func _on_autonomous_cycle_failed(report: Dictionary) -> void:
	status_label.text = "Автономный цикл не применил изменение: %s" % str(report.get("error", report.get("stage", "проверка совместимости")))
	proposal_view.text = JSON.stringify(_compact(report), "  ")
	_add_history("autonomous_cycle_failed", false, _compact(report))

func _render_tournament(result: Dictionary) -> void:
	if result.is_empty():
		return
	var ok := bool(result.get("ok", false))
	var applied := bool(result.get("mutation_applied", result.get("staged", false)))
	var winner_value = result.get("winner", {})
	var winner: Dictionary = winner_value if winner_value is Dictionary else {}
	if ok:
		status_label.text = "Турнир завершён: %d мутаций, тесты прошли %d. Победитель %s. %s" % [
			int(result.get("population_size", 0)),
			int(result.get("verified_count", 0)),
			str(winner.get("mutation_tag", winner.get("path", "winner"))),
			"Победитель активирован автоматически." if applied else "Победитель проверен и подготовлен к автоматической активации."
		]
	else:
		status_label.text = "Турнир отклонён — обновление не применено: %s" % str(result.get("error", "не прошёл обязательные тесты"))
	var lines: Array[String] = []
	lines.append("Результат турнира")
	lines.append("platform=%s ok=%s population=%s verified=%s" % [str(result.get("platform", OS.get_name())), str(ok), str(result.get("population_size", 0)), str(result.get("verified_count", 0))])
	if not winner.is_empty():
		lines.append("Победитель: %s" % str(winner.get("path", "")))
		lines.append("Стратегия: %s" % str(winner.get("strategy", "")))
		lines.append("Итоговый score: %.2f" % float(winner.get("score", 0.0)))
		lines.append("Причина: %s" % str(winner.get("reason", "")))
	lines.append("\nТаблица соревнования:")
	for item in result.get("scoreboard", []):
		if item is Dictionary:
			lines.append("%s | %.2f | base %.2f | judge %.2f | %s" % [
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
	status_label.text = "Автономный цикл завершён. Обучение=%s, турнир=%s, обновление=%s" % [
		str(report.get("research_attempted", false)),
		str(report.get("mutation_attempted", false)),
		str(report.get("mutation_applied", false))
	]
	proposal_view.text = JSON.stringify(_compact(report), "  ")

func _refresh_extensions() -> void:
	if extension_list == null:
		return
	for child in extension_list.get_children():
		child.queue_free()
	var manager := _extensions()
	if manager == null:
		var missing := Label.new()
		missing.text = "Менеджер runtime-расширений не подключён."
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
		label.text = "%s • %s%s" % [
			str(item.get("name", item.get("id", "extension"))),
			"активно" if bool(item.get("active", false)) else "выключено",
			" • " + ", ".join(tool_names) if not tool_names.is_empty() else ""
		]
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		content.add_child(label)
		var actions := HFlowContainer.new()
		actions.add_theme_constant_override("h_separation", 8)
		actions.add_theme_constant_override("v_separation", 8)
		content.add_child(actions)
		var id := str(item.get("id", ""))
		var toggle := Button.new()
		toggle.text = "Отключить" if bool(item.get("active", false)) else "Включить"
		toggle.pressed.connect(func(): _toggle_extension(id))
		_apply_main_button(toggle)
		actions.add_child(toggle)
		var remove := Button.new()
		remove.text = "Удалить"
		remove.pressed.connect(func(): _remove_extension(id))
		_apply_main_button(remove, true)
		actions.add_child(remove)

func _toggle_extension(id: String) -> void:
	var manager := _extensions()
	if manager == null:
		return
	var was_active := manager.active_instances.has(id)
	var result := manager.deactivate(id) if was_active else manager.enable(id)
	if result.get("ok", false):
		status_label.text = "Расширение отключено вручную." if was_active else "Расширение включено вручную."
	else:
		status_label.text = "Не удалось изменить расширение: %s" % str(result.get("error", "unknown"))
	_add_history("deactivate" if was_active else "enable", bool(result.get("ok", false)), {"id": id, "error": result.get("error", "")})
	_refresh_extensions()

func _remove_extension(id: String) -> void:
	var manager := _extensions()
	if manager == null:
		return
	var result := manager.remove_extension(id)
	if result.get("ok", false):
		status_label.text = "Расширение удалено вручную."
	else:
		status_label.text = "Не удалось удалить расширение: %s" % str(result.get("error", "unknown"))
	_add_history("remove", bool(result.get("ok", false)), {"id": id, "error": result.get("error", "")})
	_refresh_extensions()

func _sync_autonomy_status() -> void:
	var coordinator := _coordinator()
	if coordinator == null:
		status_label.text = "Автономный координатор ещё не подключён."
		return
	var platform_note := ""
	if OS.get_name() == "Windows":
		platform_note = "runtime-contract + полная sandbox-проверка Godot 4.7.1"
	elif OS.get_name() == "Android":
		platform_note = "встроенная GDScript compile/manifest/self-test проверка"
	else:
		platform_note = "горячая эволюция на этой платформе отключена"
	status_label.text = "Автономность=%s • цикл каждые %.0f с • турнир %d–10 мутаций • %s" % [
		str(coordinator.autonomous_enabled),
		float(coordinator.cycle_interval_seconds),
		maxi(SelfImprover.MIN_MUTATIONS, int(coordinator.mutation_population_size)),
		platform_note
	]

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

func _add_history(kind: String, ok: bool, details: Dictionary) -> void:
	history.push_front({"time": Time.get_datetime_string_from_system(true), "kind": kind, "ok": ok, "details": details})
	var cap := OwnerResourcePolicy.value("improvement_ui_history_items")
	if cap > 0 and history.size() > cap:
		history.resize(cap)
	_save_history()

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
