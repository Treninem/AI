extends Node
## A helper response is only a local reference for the owner. This surface has
## no access to chats, models, learning, or account/sync APIs.

const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
const MAX_REFERENCE_CHARS := 16000
const MAX_NOTE_CHARS := 4000

var window: Window
var reference_edit: TextEdit
var note_edit: TextEdit
var export_button: Button
var path_picker: FileDialog
var status_label: Label
var _reviewed := CheckBox.new()
var _approved_snapshot := ""
var _page_margin: MarginContainer
var _close_button: Button
var _inline_host: Control

func mount_inline(host: Control, settings_window: Window) -> bool:
	if window == null: _build()
	if window.visible or is_instance_valid(_inline_host): return false
	_inline_host = host
	_clear()
	_page_margin.reparent(host, false)
	_page_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_close_button.hide()
	var main := get_parent().get_parent()
	var settings := main.get_node_or_null("SettingsOverlay") if main != null else null
	if settings != null and settings.has_method("apply_premium_action"):
		settings.call("apply_premium_action", export_button, "Сохранить только заметку (.txt)")
	path_picker.reparent(settings_window, false)
	return true

func unmount_inline() -> void:
	if not is_instance_valid(_inline_host): return
	_inline_host = null
	_clear()
	path_picker.hide()
	path_picker.reparent(window, false)
	_page_margin.reparent(window, false)
	_page_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_close_button.show()

func _surface_visible() -> bool:
	if is_instance_valid(_inline_host): return _inline_host.is_visible_in_tree()
	return window != null and window.visible

func show_draft(reference_output: String = "") -> void:
	if window == null:
		_build()
	if is_instance_valid(_inline_host): return
	if not reference_output.is_empty() and not window.visible:
		reference_edit.text = reference_output.left(MAX_REFERENCE_CHARS)
	PersistentDialog.open(window, get_window(), Vector2i(640, 560), Vector2i(540, 500))

func _build() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color("100a1d")
	style.border_color = Color("6c4a92")
	style.set_border_width_all(1)
	style.set_corner_radius_all(16)
	window = PersistentDialog.create(self, "Черновик заметки из помощника", Vector2i(640, 560), style)
	window.name = "HelperReviewDraftWindow"
	var margin := MarginContainer.new()
	_page_margin = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["top", "bottom", "left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	window.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "Черновик заметки из помощника"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := Button.new()
	_close_button = close
	close.text = "×"
	close.tooltip_text = "Закрыть черновик"
	close.accessibility_name = close.tooltip_text
	close.custom_minimum_size = Vector2(30,30)
	close.pressed.connect(window.hide)
	header.add_child(close)
	var instructions := Label.new()
	instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	instructions.text = "Вставьте только нужный ответ. Напишите проверенную заметку отдельно, без переписки и личных данных. Ничего не импортируется и не отправляется автоматически."
	column.add_child(instructions)
	reference_edit = _editor("HelperReviewReference", "Ответ помощника для сверки (не сохраняется)")
	column.add_child(reference_edit)
	reference_edit.text_changed.connect(_bound_reference)
	reference_edit.text_set.connect(_bound_reference)
	note_edit = _editor("HelperReviewNote", "Проверенная заметка, которую вы хотите сохранить")
	column.add_child(note_edit)
	_reviewed.text = "Я проверил заметку и убрал личные данные"
	_reviewed.toggled.connect(func(_value: bool): _refresh_gate())
	column.add_child(_reviewed)
	export_button = Button.new()
	export_button.name = "HelperReviewExport"
	export_button.text = "Сохранить только заметку (.txt)"
	export_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	export_button.pressed.connect(_pick_destination)
	column.add_child(export_button)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(status_label)
	path_picker = FileDialog.new()
	path_picker.title = "Сохранить проверенную заметку локально"
	path_picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	path_picker.access = FileDialog.ACCESS_FILESYSTEM
	path_picker.filters = PackedStringArray(["*.txt ; Текст"])
	path_picker.current_file = "trusted-note.txt"
	path_picker.transient = true
	path_picker.exclusive = true
	path_picker.file_selected.connect(_save_selected)
	path_picker.canceled.connect(func(): _approved_snapshot = "")
	window.add_child(path_picker)
	window.visibility_changed.connect(func():
		if not window.visible:
			_clear()
	)
	note_edit.text_changed.connect(_note_edited)
	note_edit.text_set.connect(_note_edited)
	_refresh_gate()

func _editor(control_name: String, hint: String) -> TextEdit:
	var field := TextEdit.new()
	field.name = control_name
	field.custom_minimum_size.y = 95
	field.size_flags_vertical = Control.SIZE_EXPAND_FILL
	field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	field.placeholder_text = hint
	field.accessibility_name = hint
	return field

func _bound_reference() -> void:
	if reference_edit.text.length() > MAX_REFERENCE_CHARS:
		reference_edit.text = reference_edit.text.left(MAX_REFERENCE_CHARS)

func _note_edited() -> void:
	_reviewed.set_pressed_no_signal(false)
	_approved_snapshot = ""
	_refresh_gate()

func _refresh_gate() -> void:
	export_button.disabled = not _reviewed.button_pressed or note_edit.text.strip_edges().is_empty() or note_edit.text.length() > MAX_NOTE_CHARS

func _pick_destination() -> void:
	if not _surface_visible() or export_button.disabled or not _reviewed.button_pressed or path_picker.visible:
		return
	_approved_snapshot = note_edit.text.strip_edges()
	path_picker.popup_centered_ratio(0.82)

func _save_selected(path: String) -> void:
	var note := _approved_snapshot
	_approved_snapshot = ""
	if not _surface_visible() or note.is_empty() or note.length() > MAX_NOTE_CHARS or not _reviewed.button_pressed or note != note_edit.text.strip_edges():
		return
	if path.get_extension().to_lower() != "txt" or FileAccess.file_exists(path):
		status_label.text = "Укажите новый файл .txt. Существующий файл не изменён."
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		status_label.text = "Не удалось создать файл. Проверьте доступ к папке."
		return
	file.store_string(note + "\n")
	file.flush()
	status_label.text = "Сохранена только проверенная заметка." if file.get_error() == OK else "Не удалось записать заметку полностью."
	file.close()

func _clear() -> void:
	_approved_snapshot = ""
	reference_edit.clear()
	note_edit.clear()
	_reviewed.set_pressed_no_signal(false)
	status_label.text = ""
	_refresh_gate()
