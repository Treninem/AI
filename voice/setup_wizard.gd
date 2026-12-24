class_name AuroraVoiceSetupWizard
extends Node

const STATE_PATH := "user://aurora_voice_setup_state.json"
const DEAD_SETUP_POLLS_LIMIT := 3

const PersistentDialog = preload("res://scripts/trenvoq_persistent_dialog.gd")
var popup: Window
var progress: ProgressBar
var stage_label: Label
var detail_label: Label
var install_button: Button
var advanced_button: Button
var setup_pid := 0
var poll_timer := 0.0
var _setup_dead_polls := 0
var _setup_state_path := ""
var _setup_ui_epoch := 0
var shown := false
var xtts_file_dialog: FileDialog
var xtts_agreement: ConfirmationDialog
var pending_xtts_wav := ""

func _ready() -> void:
	if OS.get_name() != "Windows": return
	_build_ui()
	set_process(true)
	AuroraVoice.backend_status.connect(_on_backend_status)

func _process(delta: float) -> void:
	if OS.get_name() != "Windows": return
	if setup_pid > 0:
		poll_timer -= delta
		if poll_timer <= 0.0:
			poll_timer = 0.35
			_read_real_state()

# Voice setup is optional and must not interrupt an ordinary text request.
func show_setup() -> void:
	if popup == null:
		return
	shown = true
	_setup_ui_epoch += 1
	PersistentDialog.open(popup, get_window(), Vector2i(650, 440), Vector2i(450, 340))

# The wizard is an embedded Window on ordinary desktops. If its host is
# resized while the wizard remains open, keep the full action row inside the
# host. Native windows keep their own placement/size.
func _refit_open_embedded_popup() -> void:
	if not is_instance_valid(popup) or not popup.visible or not popup.is_embedded():
		return
	var host := get_window()
	if host == null:
		return
	var room := (host.size - Vector2i(40, 40)).max(Vector2i.ONE)
	popup.size = Vector2i(650, 440).min(room)
	popup.position = (host.size - popup.size) / 2

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 90
	add_child(layer)
	var theme := preload("res://ui/themes/AuroraFoxTheme.tres")
	popup = PersistentDialog.create(layer, "Подготовка голосового модуля", Vector2i(650, 440), theme.get_stylebox(&"panel", &"PopupPanel") as StyleBoxFlat)
	popup.visibility_changed.connect(func(): _setup_ui_epoch += 1)
	var host := get_window()
	if not host.size_changed.is_connected(_refit_open_embedded_popup):
		host.size_changed.connect(_refit_open_embedded_popup)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 24)
	popup.add_child(margin)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 12)
	margin.add_child(layout)
	var scroll := ScrollContainer.new()
	scroll.name = "VoiceSetupTextScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 12)
	scroll.add_child(box)
	var title := Label.new()
	title.text = "Подготовка голосового модуля TRENVOQ AI"
	title.add_theme_font_size_override("font_size", 24)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	var description := Label.new()
	description.text = "Голосовые функции необязательны. Компоненты устанавливаются локально по вашему выбору. Полоса показывает реальный прогресс."
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(description)
	stage_label = Label.new()
	stage_label.text = "Голосовой модуль ещё не готов"
	stage_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stage_label.add_theme_font_size_override("font_size", 18)
	box.add_child(stage_label)
	progress = ProgressBar.new()
	progress.min_value = 0
	progress.max_value = 100
	progress.value = 0
	progress.show_percentage = true
	progress.custom_minimum_size.y = 28
	box.add_child(progress)
	detail_label = Label.new()
	detail_label.text = "Базовый профиль: VAD, активация по фразе «Эй, помощник», Whisper STT и локальный Silero TTS. XTTS-v2 включается отдельно и только после явного принятия его лицензии."
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(detail_label)

	var advanced_info := Label.new()
	advanced_info.text = "XTTS-v2 использует выбранный WAV как образец голоса. Используй только запись, на которую у тебя есть право."
	advanced_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	advanced_info.modulate = Color(0.82, 0.86, 0.94)
	box.add_child(advanced_info)

	# Flow actions preserve real label width under desktop theme normalization
	# and wrap instead of disappearing at the minimum desktop window size.
	var row := HFlowContainer.new()
	row.name = "VoiceSetupActions"
	row.alignment = FlowContainer.ALIGNMENT_END
	row.add_theme_constant_override("h_separation", 10)
	row.add_theme_constant_override("v_separation", 8)
	layout.add_child(row)
	var later := Button.new()
	later.name = "VoiceSetupLater"
	later.text = "Позже"
	later.clip_text = false
	later.custom_minimum_size.y = 40
	later.pressed.connect(func(): popup.hide())
	row.add_child(later)
	advanced_button = Button.new()
	advanced_button.name = "VoiceSetupAdvanced"
	advanced_button.text = "XTTS-v2 по WAV"
	advanced_button.clip_text = false
	advanced_button.custom_minimum_size.y = 40
	advanced_button.pressed.connect(_open_xtts_file)
	row.add_child(advanced_button)
	install_button = Button.new()
	install_button.name = "VoiceSetupInstall"
	install_button.text = "Подготовить базовый голос"
	install_button.clip_text = false
	install_button.custom_minimum_size.y = 40
	install_button.pressed.connect(func(): _start_install("", false))
	row.add_child(install_button)

	xtts_file_dialog = FileDialog.new()
	xtts_file_dialog.title = "Выбери WAV-образец голоса для XTTS-v2"
	xtts_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	xtts_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	xtts_file_dialog.use_native_dialog = true
	xtts_file_dialog.filters = PackedStringArray(["*.wav ; WAV audio"])
	xtts_file_dialog.file_selected.connect(_on_xtts_wav_selected)
	layer.add_child(xtts_file_dialog)

	xtts_agreement = ConfirmationDialog.new()
	xtts_agreement.title = "XTTS-v2: лицензия и права на голос"
	xtts_agreement.dialog_text = "XTTS-v2 распространяется по Coqui Public Model License (CPML) и требует явного принятия условий. Подтверждая, ты принимаешь CPML/TOS и подтверждаешь право использовать выбранную запись как образец голоса. TRENVOQ AI сохранит подтверждение локально."
	xtts_agreement.get_ok_button().text = "Принимаю и установить"
	xtts_agreement.confirmed.connect(_confirm_xtts_install)
	layer.add_child(xtts_agreement)

func _open_xtts_file() -> void:
	if setup_pid > 0: return
	xtts_file_dialog.popup_centered_ratio(0.88)

func _on_xtts_wav_selected(path: String) -> void:
	pending_xtts_wav = path
	if pending_xtts_wav.is_empty(): return
	xtts_agreement.popup_centered(Vector2i(620, 270))

func _confirm_xtts_install() -> void:
	if pending_xtts_wav.is_empty(): return
	_start_install(pending_xtts_wav, true)

# Separate seams for a synthetic, no-installer liveness fixture.
func _setup_process_running(pid:int) -> bool:
	return OS.is_process_running(pid)

func _launch_setup_process(args:PackedStringArray) -> int:
	return OS.create_process("powershell.exe",args,false)

func _start_ready_backend() -> void:
	AuroraVoice.bridge.call("_start_backend_if_installed")

func _start_install(xtts_wav: String = "", enable_xtts := false) -> void:
	if setup_pid > 0:
		return
	# Any explicit retry, even a failed launch, supersedes a prior auto-close.
	_setup_ui_epoch += 1
	var installer := _installer_path()
	if installer.is_empty():
		stage_label.text = "Установщик не найден"
		detail_label.text = "Запусти voice/install_voice.ps1 из исходного проекта или пересобери Windows-пакет."
		return
	# Each explicit attempt owns a fresh state path; never consume stale terminal
	# records from an older process. Leave existing user records untouched.
	var attempt_path := STATE_PATH.trim_suffix(".json") + "-" + str(Time.get_ticks_usec()) + "-" + Crypto.new().generate_random_bytes(12).hex_encode() + ".json"
	var state_abs := ProjectSettings.globalize_path(attempt_path)
	if FileAccess.file_exists(attempt_path) or DirAccess.dir_exists_absolute(state_abs):
		stage_label.text = "Не удалось создать путь состояния установки"
		return
	var args := PackedStringArray([
		"-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
		"-File", installer, "-StateFile", state_abs
	])
	if enable_xtts:
		args.append("-EnableXtts")
		args.append("-AcceptXttsCpml")
		args.append("-XttsSpeakerWav")
		args.append(xtts_wav)
	setup_pid = _launch_setup_process(args)
	if setup_pid <= 0:
		stage_label.text = "Не удалось запустить установщик"
		return
	_setup_state_path = attempt_path
	_setup_dead_polls = 0
	poll_timer = 0.0
	progress.value = 0.0
	install_button.disabled = true
	advanced_button.disabled = true
	stage_label.text = "Запуск установки…"
	detail_label.text = "Ожидаю первый реальный этап."

func _read_attempt_state() -> Dictionary:
	if _setup_state_path.is_empty(): return {}
	var f := FileAccess.open(_setup_state_path,FileAccess.READ)
	if f == null: return {}
	if f.get_length()>65536:
		f.close()
		return {}
	var parser := JSON.new()
	var parse_error := parser.parse(f.get_as_text())
	f.close()
	if parse_error != OK: return {}
	var data:Variant = parser.data
	if not data is Dictionary: return {}
	var stage:Variant = data.get("stage")
	var message:Variant = data.get("message")
	var percent:Variant = data.get("progress")
	if not stage is String or not message is String or not (percent is float or percent is int):
		return {}
	if not is_finite(float(percent)) or float(percent)<0.0 or float(percent)>100.0:
		return {}
	if stage=="ready" and float(percent)!=100.0:
		return {}
	return data

func _read_real_state() -> void:
	if setup_pid <= 0: return
	var data := _read_attempt_state()
	if not data.is_empty():
		var stage := str(data.stage)
		progress.value = int(data.progress)
		stage_label.text = _stage_title(stage)
		detail_label.text = str(data.message)
		# A valid terminal record wins even if the process has already exited.
		if stage == "ready" or stage == "error":
			setup_pid = 0
			_setup_dead_polls = 0
			install_button.disabled = false
			advanced_button.disabled = false
			if stage == "ready":
				var ready_popup := popup
				var ready_epoch := _setup_ui_epoch
				var was_visible := is_instance_valid(ready_popup) and ready_popup.visible
				_start_ready_backend()
				stage_label.text = "Голосовой модуль проверен. Запускаю backend…"
				await get_tree().create_timer(1.5).timeout
				if was_visible and is_instance_valid(ready_popup) and popup == ready_popup and ready_popup.visible and _setup_ui_epoch == ready_epoch and setup_pid <= 0:
					ready_popup.hide()
			return
	# Missing/transient corrupt/intermediate file while live is not a failure.
	# Wait for bounded terminal write settling only after observed process exit.
	if _setup_process_running(setup_pid):
		_setup_dead_polls = 0
		return
	_setup_dead_polls += 1
	if _setup_dead_polls < DEAD_SETUP_POLLS_LIMIT:
		return
	setup_pid = 0
	_setup_dead_polls = 0
	install_button.disabled = false
	advanced_button.disabled = false
	stage_label.text = "Установщик завершился без результата"
	detail_label.text = "Подготовка не подтверждена. Повторите попытку."

func _stage_title(stage: String) -> String:
	return {
		"components":"Проверка компонентов",
		"dependencies":"Подготовка зависимостей",
		"ffmpeg":"Подготовка FFmpeg для XTTS",
		"xtts_dependencies":"Подготовка XTTS-v2",
		"wake_word":"Подготовка голосовой активации",
		"stt_model":"Подготовка распознавания речи",
		"tts_model":"Подготовка базового голоса",
		"xtts_model":"Проверка XTTS-v2",
		"microphone":"Проверка микрофона",
		"ready":"Голосовой модуль проверен",
		"error":"Ошибка подготовки"
	}.get(stage, "Подготовка голосового модуля")

func _runtime_ready_on_disk() -> bool:
	for root in _voice_roots():
		var portable := root.path_join("AuroraVoiceBackend/AuroraVoiceBackend.exe")
		var python_runtime := root.path_join(".venv/Scripts/pythonw.exe")
		var server := root.path_join("python/aurora_voice_server.py")
		var wake := root.path_join("models/vosk-model-small-ru-0.22")
		if FileAccess.file_exists(portable) and DirAccess.dir_exists_absolute(wake): return true
		if FileAccess.file_exists(python_runtime) and FileAccess.file_exists(server) and DirAccess.dir_exists_absolute(wake): return true
	return false

func _installer_path() -> String:
	for root in _voice_roots():
		var path := root.path_join("install_voice.ps1")
		if FileAccess.file_exists(path): return path
	return ""

func _voice_roots() -> Array[String]:
	return [
		OS.get_executable_path().get_base_dir().path_join("voice"),
		ProjectSettings.globalize_path("res://voice")
	]

func _on_backend_status(ready: bool, _info: Dictionary) -> void:
	# A backend connection is not proof that the current installer completed.
	if ready and setup_pid <= 0 and is_instance_valid(popup) and popup.visible:
		progress.value = 100
		stage_label.text = "Голосовой backend подключён"
		detail_label.text = "Локальный voice backend отвечает на health-проверку."
