class_name AuroraUpdateOverlay
extends Node

var layer: CanvasLayer
var popup: PopupPanel
var status_label: Label
var details_label: Label
var apply_button: Button
var auto_check_box: CheckBox
var auto_download_box: CheckBox
var interval: SpinBox
var _last_settings_warning := ""

func _ready() -> void:
	if OS.get_name() not in ["Windows", "Android"]:
		return
	_build_ui()
	AuroraUpdate.update_check_started.connect(_on_check_started)
	AuroraUpdate.update_available.connect(_on_update_available)
	AuroraUpdate.no_update.connect(_on_no_update)
	AuroraUpdate.download_started.connect(_on_download_started)
	AuroraUpdate.update_ready.connect(_on_update_ready)
	AuroraUpdate.update_error.connect(_on_update_error)
	AuroraUpdate.update_offer_changed.connect(_on_component_offer_changed)
	AuroraUpdate.update_applying.connect(_on_update_applying)
	AuroraUpdate.settings_changed.connect(_sync_settings)
	_sync_settings(AuroraUpdate.get_settings())

func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.022, 0.027, 0.048, 0.995) if OS.get_name()=="Android" else Color("#10091c")
	style.border_color = Color(0.37, 0.63, 0.94, 0.72) if OS.get_name()=="Android" else Color("#8961b4")
	style.set_border_width_all(1)
	style.set_corner_radius_all(18)
	style.shadow_color = Color(0, 0, 0, 0.72)
	style.shadow_size = 18
	return style

func _build_ui() -> void:
	layer = CanvasLayer.new()
	layer.layer = 75
	add_child(layer)

	popup = PopupPanel.new()
	popup.name = "UpdatePopup"
	if OS.get_name()!="Android":
		popup.wrap_controls = false
	popup.size = Vector2i(620, 500)
	popup.add_theme_stylebox_override("panel", _panel_style())
	layer.add_child(popup)

	var margin := MarginContainer.new()
	margin.name = "UpdateViewport"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT if OS.get_name()=="Android" else Control.PRESET_TOP_LEFT)
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	popup.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)

	var title := Label.new()
	title.text = "Обновления TRENVOQ AI"
	title.add_theme_font_size_override("font_size", 24)
	box.add_child(title)

	var version := Label.new()
	version.text = "Текущая версия: %s" % AuroraUpdate.current_version
	box.add_child(version)

	status_label = Label.new()
	status_label.text = "Автоматические обновления готовы"
	status_label.add_theme_font_size_override("font_size", 17)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(status_label)

	var body := box
	if OS.get_name()!="Android":
		var scroll:=ScrollContainer.new()
		scroll.name="UpdateDetailsScroll"
		scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO
		scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
		box.add_child(scroll)
		body=VBoxContainer.new()
		body.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		body.add_theme_constant_override("separation",8)
		scroll.add_child(body)
	details_label = Label.new()
	details_label.text = "Stable-канал. Пакеты проверяются перед установкой."
	details_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(details_label)

	body.add_child(HSeparator.new())

	auto_check_box = CheckBox.new()
	auto_check_box.text = "Автоматически проверять обновления"
	auto_check_box.toggled.connect(func(v): AuroraUpdate.set_auto_check(v))
	body.add_child(auto_check_box)

	auto_download_box = CheckBox.new()
	auto_download_box.text = "Автоматически загружать найденные обновления"
	auto_download_box.toggled.connect(func(v): AuroraUpdate.set_auto_download(v))
	body.add_child(auto_download_box)
	auto_download_box.visible = not AuroraUpdate.uses_manual_component_updates()

	var interval_row := HBoxContainer.new()
	interval_row.add_theme_constant_override("separation", 8)
	body.add_child(interval_row)
	var interval_label := Label.new()
	interval_label.text = "Интервал проверки, минут:"
	interval_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	interval_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	interval_row.add_child(interval_label)
	interval = SpinBox.new()
	interval.min_value = 1
	interval.max_value = 10080
	interval.step = 1
	interval.custom_minimum_size.x = 110
	interval.value_changed.connect(func(v): AuroraUpdate.set_check_interval_minutes(int(v)))
	interval_row.add_child(interval)

	var hint := Label.new()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if OS.get_name() == "Android":
		hint.text = "Android показывает системное подтверждение установки APK. TRENVOQ AI проверяет пакет, но не обходит подтверждение ОС."
	else:
		hint.text = "Windows устанавливает обновление отдельной программой после закрытия TRENVOQ AI и сохраняет возможность возврата при неудачном старте."
	body.add_child(hint)

	var actions := HFlowContainer.new()
	actions.alignment = FlowContainer.ALIGNMENT_END
	actions.add_theme_constant_override("h_separation", 8)
	actions.add_theme_constant_override("v_separation", 8)
	box.add_child(actions)
	var check_button := Button.new()
	check_button.text = "Проверить сейчас"
	check_button.pressed.connect(func(): AuroraUpdate.check_for_updates(true))
	actions.add_child(check_button)
	apply_button = Button.new()
	apply_button.text = "Установить обновление"
	apply_button.disabled = true
	apply_button.pressed.connect(_apply_or_download)
	actions.add_child(apply_button)
	if OS.get_name()!="Android":
		get_viewport().size_changed.connect(func(): if popup.visible: _fit_popup_after_layout.call_deferred())
		margin.minimum_size_changed.connect(func(): if popup.visible: _fit_popup_after_layout.call_deferred())

func show_updates() -> void:
	if popup == null:
		return
	_fit_popup()
	if OS.get_name()=="Android":
		popup.popup_centered()
	else:
		popup.popup(_desktop_popup_bounds())
		_fit_popup_after_layout.call_deferred()

func _fit_popup_after_layout() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if popup.visible:
		_fit_popup()

func _desktop_popup_bounds() -> Rect2i:
	var viewport:=Rect2i(get_viewport().get_visible_rect())
	var dimensions:=Vector2i(mini(620, maxi(320,viewport.size.x-24)),mini(500,maxi(280,viewport.size.y-24)))
	return Rect2i(viewport.position+(viewport.size-dimensions)/2, dimensions)

func _fit_popup() -> void:
	var viewport := get_viewport().get_visible_rect().size
	if OS.get_name()=="Android":
		popup.size = Vector2i(maxi(340, mini(620, int(viewport.x - 36.0))),maxi(460, mini(500, int(viewport.y - 36.0))))
	else:
		var bounds:=_desktop_popup_bounds()
		popup.size=bounds.size
		popup.position=bounds.position
		var content := popup.get_node_or_null("UpdateViewport") as MarginContainer
		if content != null:
			content.position=Vector2(12,12)
			content.size=Vector2(bounds.size)-Vector2(24,24)

func _sync_settings(value: Dictionary) -> void:
	if auto_check_box == null:
		return
	auto_check_box.set_pressed_no_signal(bool(value.get("auto_check", true)))
	auto_download_box.set_pressed_no_signal(bool(value.get("auto_download", true)))
	interval.set_value_no_signal(float(value.get("check_interval_minutes", 60)))
	var warning := str(value.get("_storage_warning", ""))
	if not warning.is_empty():
		status_label.text = warning
	elif not _last_settings_warning.is_empty() and status_label.text == _last_settings_warning:
		status_label.text = "Настройки обновления сохранены."
	_last_settings_warning = warning

func _on_check_started() -> void:
	status_label.text = "Проверяю обновления…"
	details_label.text = "Проверяется подписанный stable-релиз."

func _on_update_available(info: Dictionary) -> void:
	var version := str(info.get("version", ""))
	status_label.text = "Доступна версия %s" % version
	details_label.text = str(info.get("notes", "Обновление готово к загрузке."))
	apply_button.disabled = false
	apply_button.text = "Загрузить обновление"
	if bool(info.get("mandatory", false)):
		show_updates()

func _on_no_update(version: String) -> void:
	status_label.text = "Установлена актуальная версия %s" % version
	details_label.text = "Новых stable-релизов нет."
	apply_button.disabled = true

func _on_download_started(info: Dictionary) -> void:
	status_label.text = "Загружаю TRENVOQ AI %s…" % str(info.get("version", ""))
	details_label.text = "После загрузки пакет будет проверен перед установкой."
	apply_button.disabled = true

func _on_update_ready(info: Dictionary, _path: String) -> void:
	if OS.get_name() == "Windows" and AuroraUpdate.is_sidebar_update_busy():
		return
	status_label.text = "Обновление проверено и готово"
	details_label.text = "Версия %s загружена. Можно установить сейчас." % str(info.get("version", ""))
	apply_button.disabled = false
	apply_button.text = "Установить сейчас"
	show_updates()

func _on_component_offer_changed() -> void:
	if AuroraUpdate.uses_manual_component_updates() and not AuroraUpdate.has_sidebar_update_offer():
		apply_button.disabled = true

func _on_update_error(message: String) -> void:
	status_label.text = "Обновление не выполнено"
	details_label.text = message
	apply_button.disabled = AuroraUpdate.latest_info.is_empty()

func _on_update_applying(info: Dictionary) -> void:
	status_label.text = "Устанавливаю TRENVOQ AI %s…" % str(info.get("version", ""))
	apply_button.disabled = true

func _apply_or_download() -> void:
	var main := get_parent()
	if OS.get_name()=="Windows" and main != null and main.has_method("can_auto_apply_update") and not bool(main.call("can_auto_apply_update")):
		status_label.text = "Завершите текущие действия и черновики перед обновлением."
		return
	if AuroraUpdate.uses_manual_component_updates():
		await AuroraUpdate.install_sidebar_update()
		return
	if AuroraUpdate.downloaded_path.is_empty():
		var download_result := await AuroraUpdate.download_update(true, false)
		if not download_result.get("ok", false):
			return
	var result := AuroraUpdate.apply_downloaded_update()
	if OS.get_name() == "Android" and bool(result.get("requires_permission", false)):
		status_label.text = "Нужно разрешение Android"
		details_label.text = str(result.get("message", "Разрешите установку из TRENVOQ AI, затем нажмите «Установить сейчас» ещё раз."))
		apply_button.disabled = false
		apply_button.text = "Установить сейчас"
