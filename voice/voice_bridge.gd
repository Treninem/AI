class_name AuroraVoiceBridge
extends Node

signal backend_ready(info: Dictionary)
signal backend_lost
signal wake_detected(text: String)
signal transcript_ready(text: String)
signal barge_in
signal user_speech_started
signal user_speech_finished
signal backend_event(event: Dictionary)
signal voice_error(message: String)
signal capture_error(message: String)

const HTTP_BASE := "http://127.0.0.1:8765"
const WS_URL := "ws://127.0.0.1:8765/ws"

var socket := WebSocketPeer.new()
var backend_pid := 0
var connected := false
var _retry := 0.0
var _stopping := false
var _sidecar_requested := false
var _sidecar_ready := false
var _launch_attempted := false
var _mode_payload: Dictionary = {}
var _capture_session := ""
var _retiring_session := ""
var _capture_protocol_ready := false
var _capture_ack_pending := ""
var _capture_ack: Dictionary = {}
var _capture_ack_session := ""
var _capture_ack_mode := ""
var _capture_ack_invalid := false
var _capture_transport_epoch := 0
var _capture_transition := false
var _capture_uncertain := false
var _capture_revision := 0
var _sidecar_waiters := 0
var android_runtime := AndroidLocalRuntime.new()
var android_mic: AuroraAndroidMicMonitor

func _ready() -> void:
	add_child(android_runtime)
	set_process(true)
	if OS.get_name() == "Android":
		android_mic = AuroraAndroidMicMonitor.new()
		add_child(android_mic)
		android_mic.wake_detected.connect(func(text):
			wake_detected.emit(str(text))
			backend_event.emit({"event":"wake_detected", "text":str(text), "runtime":"android-native"})
		)
		android_mic.transcript_ready.connect(func(text): transcript_ready.emit(str(text)))
		android_mic.barge_in.connect(func(text):
			barge_in.emit()
			transcript_ready.emit(str(text))
		)
		android_mic.user_speech_started.connect(func(): user_speech_started.emit())
		android_mic.user_speech_finished.connect(func(): user_speech_finished.emit())
		await get_tree().process_frame
		backend_ready.emit({"runtime":"android-native", "capabilities":android_runtime.capabilities()})

func _exit_tree() -> void:
	_stopping = true
	if socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		socket.close()
	# Only a PID returned by our own create_process() calls is eligible.
	# An already running service on the voice port is never shut down here.
	if backend_pid > 0 and OS.is_process_running(backend_pid):
		OS.kill(backend_pid)
	backend_pid = 0

func request_sidecar() -> void:
	if not _supports_windows_sidecar() or _stopping or _sidecar_requested:
		return
	_sidecar_requested = true
	_connect_ws()

func _supports_windows_sidecar() -> bool:
	return OS.get_name() == "Windows"

func _process(delta: float) -> void:
	if not _supports_windows_sidecar() or not _sidecar_requested: return
	socket.poll()
	var state := socket.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not connected: connected = true
		while socket.get_available_packet_count() > 0:
			_handle_packet(socket.get_packet().get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED:
		if connected:
			connected = false
			_sidecar_ready = false
			_capture_protocol_ready = false
			_capture_transport_epoch += 1
			if not _capture_ack_pending.is_empty():
				_capture_ack_invalid = true
			if not _capture_session.is_empty(): _retiring_session = _capture_session
			if not _capture_session.is_empty() or _capture_transition:
				_capture_uncertain = true
			_capture_session = ""
			_capture_revision += 1
			_mode_payload = {"mode":"off"}
			backend_lost.emit()
			_launch_attempted = false
			# Idle shutdown must not be interpreted as a request to relaunch.
			# An opted-in mic or a pending explicit voice action may reconnect.
			if _sidecar_waiters == 0 and not _persistent_listening_requested():
				_sidecar_requested = false
				return
		# Try an existing service first. An owned process may still be
		# draining its connections after an idle shutdown.
		if not _stopping and not _launch_attempted and not _owned_process_running():
			_launch_attempted = true
			_start_backend_if_installed()
		if not _stopping:
			_retry -= delta
			if _retry <= 0.0:
				_retry = 1.0
				_connect_ws()

func _persistent_listening_requested() -> bool:
	return str(_mode_payload.get("mode", "off")) in ["wake_word", "continuous"]

func _owned_process_running() -> bool:
	return backend_pid > 0 and OS.is_process_running(backend_pid)

## File Intelligence calls the local STT endpoint for media attachments.
## This does not open the microphone or change the saved listening mode.
func prepare_file_transcription() -> bool:
	if not _supports_windows_sidecar():
		return false
	return await _ensure_sidecar_ready()

func _ensure_sidecar_ready() -> bool:
	_sidecar_waiters += 1
	request_sidecar()
	var deadline := Time.get_ticks_msec() + 45000
	while not _sidecar_ready and _sidecar_requested and not _stopping and Time.get_ticks_msec() < deadline:
		if _launch_attempted and not _owned_process_running() and socket.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			break
		await get_tree().process_frame
	_sidecar_waiters -= 1
	if not _sidecar_ready and _sidecar_waiters == 0 and not _persistent_listening_requested():
		# A later explicit use may retry after a transient startup failure.
		_sidecar_requested = false
		_launch_attempted = false
	return _sidecar_ready

func _start_backend_if_installed() -> void:
	if backend_pid > 0 and OS.is_process_running(backend_pid):
		return
	backend_pid = 0
	OS.set_environment("AURORAFOX_USER_DIR", ProjectSettings.globalize_path("user://"))
	var exe_dir := OS.get_executable_path().get_base_dir()
	var packaged_root := exe_dir.path_join("voice")
	var source_root := ProjectSettings.globalize_path("res://voice")
	var roots: Array[String] = [packaged_root, source_root]

	# Explicit repair selects the verified managed environment on the next
	# launch. Do not silently fall back to possibly damaged portable or other root.
	for root in roots:
		var marker := root.path_join("runtime_repair_managed.ok")
		if FileAccess.file_exists(marker) and FileAccess.get_file_as_string(marker).strip_edges() == "managed-v1":
			_start_python_backend(root)
			return
		if _xtts_enabled(root):
			_start_python_backend(root)
			return

	# Default release path: portable base voice backend, no system Python needed.
	_configure_runtime_environment(packaged_root)
	var portable := packaged_root.path_join("AuroraVoiceBackend/AuroraVoiceBackend.exe")
	if FileAccess.file_exists(portable):
		backend_pid = OS.create_process(portable, PackedStringArray(["--desktop-idle"]), false)
		if backend_pid > 0: return

	# Development / emergency / advanced-voice fallback: managed Python 3.11.
	for root in roots:
		if _start_python_backend(root):
			return

func _start_python_backend(root: String) -> bool:
	var server := root.path_join("python/aurora_voice_server.py")
	if not FileAccess.file_exists(server): return false
	var pythonw := root.path_join(".venv/Scripts/pythonw.exe")
	var python := root.path_join(".venv/Scripts/python.exe")
	var executable := pythonw if FileAccess.file_exists(pythonw) else python
	if not FileAccess.file_exists(executable): return false
	_configure_runtime_environment(root)
	backend_pid = OS.create_process(executable, PackedStringArray([server, "--desktop-idle"]), false)
	return backend_pid > 0

func _xtts_enabled(root: String) -> bool:
	var config_path := root.path_join("config/voice_config.json")
	var file := FileAccess.open(config_path, FileAccess.READ)
	if file == null: return false
	var data = JSON.parse_string(file.get_as_text())
	if not data is Dictionary: return false
	var xtts = data.get("xtts", {})
	return xtts is Dictionary and bool(xtts.get("enabled", false))

func _configure_runtime_environment(runtime_root: String) -> void:
	_export_owner_resource_limits()
	_configure_model_cache(runtime_root)
	var ffmpeg_bin := runtime_root.path_join("runtime/ffmpeg/bin")
	if FileAccess.file_exists(ffmpeg_bin.path_join("ffmpeg.exe")):
		OS.set_environment("AURORAFOX_FFMPEG_BIN", ffmpeg_bin)
	var cpml_marker := runtime_root.path_join("runtime/xtts_cpml_accepted.txt")
	if FileAccess.file_exists(cpml_marker):
		OS.set_environment("COQUI_TOS_AGREED", "1")

func _export_owner_resource_limits() -> void:
	for suffix in ["TTS_INPUT_CHARS", "CACHE_BYTES", "MIC_QUEUE_CHUNKS", "PATH_CHARS", "STFT_N_FFT", "STFT_HOP_LENGTH"]:
		OS.set_environment("AURORAFOX_VOICE_" + suffix, str(OwnerResourcePolicy.value("voice_" + suffix.to_lower())))

func _configure_model_cache(runtime_root: String) -> void:
	OS.set_environment("HF_HOME", runtime_root.path_join("models/cache/huggingface"))
	OS.set_environment("HUGGINGFACE_HUB_CACHE", runtime_root.path_join("models/cache/huggingface/hub"))
	OS.set_environment("TORCH_HOME", runtime_root.path_join("models/cache/torch"))

func _connect_ws() -> void:
	if socket.get_ready_state() in [WebSocketPeer.STATE_OPEN, WebSocketPeer.STATE_CONNECTING]: return
	socket = WebSocketPeer.new()
	var err := socket.connect_to_url(WS_URL)
	if err != OK: _retry = 1.0

func _capture_packet(data: Dictionary) -> bool:
	var event_name = data.get("event")
	return event_name is String and event_name in ["wake_detected", "transcript", "barge_in", "user_speech_started", "user_speech_finished"]

func _capture_packet_allowed(data: Dictionary) -> bool:
	if _capture_transition or _capture_uncertain or _capture_session.is_empty():
		return false
	if not data.get("session_id") is String or data.get("session_id") != _capture_session:
		return false
	if data.get("event") in ["wake_detected", "transcript"] and not data.get("text") is String:
		return false
	return true

func _handle_packet(text: String) -> void:
	var data = JSON.parse_string(text)
	if not data is Dictionary or not data.get("event") is String: return
	var event_name: String = data.event
	if event_name == "mode_result":
		if _capture_ack_pending.is_empty() or not data.get("request_id") is String or data.request_id != _capture_ack_pending:
			return
		# One exact typed receipt per operation. An invalid or conflicting matching
		# receipt cannot be turned into success by a later receipt in the same batch.
		if not data.get("session_id") is String or data.session_id != _capture_ack_session or not data.get("mode") is String or data.mode != _capture_ack_mode or not data.get("ok") is bool:
			_capture_ack_invalid = true
			return
		var receipt := {"request_id":data.request_id, "session_id":data.session_id, "mode":data.mode, "ok":data.ok}
		if _capture_ack_invalid:
			return
		if not _capture_ack.is_empty() and _capture_ack != receipt:
			_capture_ack_invalid = true
			return
		_capture_ack = receipt
		return
	var capture := _capture_packet(data)
	if capture and not _capture_packet_allowed(data):
		return
	# Known local protocol diagnostics only. A packet cannot grant capture.
	if not capture and event_name not in ["backend_ready", "microphone_error", "stt_error", "pong"]:
		return
	var snapshot: Dictionary = data.duplicate(true)
	var revision := _capture_revision
	backend_event.emit(data)
	if capture and (revision != _capture_revision or not _capture_packet_allowed(snapshot)):
		return
	match event_name:
		"backend_ready":
			_sidecar_ready = true
			var protocol = snapshot.get("capture_protocol")
			_capture_protocol_ready = (protocol is int or protocol is float) and protocol == 1
			# Do not replay saved continuous/wake on reconnect.
			backend_ready.emit(snapshot)
		"microphone_error", "stt_error":
			var message := str(snapshot.get("message", "Ошибка голосового модуля"))
			voice_error.emit(message)
			if event_name == "microphone_error" and not _capture_session.is_empty() and snapshot.get("session_id") == _capture_session:
				capture_error.emit(message)
		"wake_detected": wake_detected.emit(str(snapshot.text))
		"transcript": transcript_ready.emit(str(snapshot.text))
		"barge_in": barge_in.emit()
		"user_speech_started": user_speech_started.emit()
		"user_speech_finished": user_speech_finished.emit()

func capture_available_for_new_session() -> bool:
	return not _capture_transition and not _capture_uncertain and _capture_session.is_empty()

func capture_stop_needs_confirmation() -> bool:
	return _capture_uncertain

func _capture_command(mode: String, session_id: String, device: Variant, options: Dictionary) -> Dictionary:
	if not _sidecar_ready or not _capture_protocol_ready or _stopping or not _capture_ack_pending.is_empty():
		return {}
	var transport_epoch := _capture_transport_epoch
	var request_id := Crypto.new().generate_random_bytes(16).hex_encode()
	_capture_ack_pending = request_id
	_capture_ack_session = session_id
	_capture_ack_mode = mode
	_capture_ack_invalid = false
	_capture_ack = {}
	var body := options.duplicate(true)
	body.merge({"mode":mode, "device":device, "session_id":session_id, "request_id":request_id}, true)
	_mode_payload = body.duplicate(true)
	send_command("set_mode", body)
	var deadline := Time.get_ticks_msec() + 20000
	while _capture_ack.is_empty() and not _capture_ack_invalid and _sidecar_ready and _capture_protocol_ready and transport_epoch == _capture_transport_epoch and not _stopping and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	var result := _capture_ack.duplicate(true) if not _capture_ack_invalid and _sidecar_ready and _capture_protocol_ready and transport_epoch == _capture_transport_epoch and not _stopping else {}
	_capture_ack_pending = ""
	_capture_ack_session = ""
	_capture_ack_mode = ""
	_capture_ack_invalid = false
	_capture_ack = {}
	return result

func _capture_ack_success(ack: Dictionary, mode: String, session: String) -> bool:
	return ack.get("ok") is bool and ack.ok and ack.get("mode") is String and ack.mode == mode and ack.get("session_id") is String and ack.session_id == session

func start_capture(device: Variant = null, options: Dictionary = {}) -> bool:
	if not capture_available_for_new_session():
		voice_error.emit("Предыдущий сеанс микрофона ещё не завершён.")
		return false
	_capture_transition = true
	_capture_revision += 1
	var my_revision := _capture_revision
	if OS.get_name() == "Android":
		# Android monitor has its own generation guard; device qualification separate.
		if android_mic != null and my_revision == _capture_revision:
			android_mic.set_mode("continuous", float(options.get("sensitivity", 0.5)), bool(options.get("noise_suppression", true)))
			_capture_session = "android-native"
		_capture_transition = false
		return not _capture_session.is_empty()
	if not await _ensure_sidecar_ready() or my_revision != _capture_revision or not _capture_protocol_ready:
		_capture_transition = false
		return false
	var session := Crypto.new().generate_random_bytes(16).hex_encode()
	var ack := await _capture_command("continuous", session, device, options)
	if my_revision == _capture_revision and _capture_ack_success(ack, "continuous", session):
		_capture_session = session
		_capture_transition = false
		return true
	# Timeout or competing stop: logically fence now, request actual stop, never
	# admit a second capture until its matching off acknowledgement is confirmed.
	_capture_session = ""
	_retiring_session = session
	var stopped := await _capture_command("off", session, null, {})
	_capture_uncertain = not (_capture_ack_success(stopped, "off", session))
	_capture_transition = false
	if not _capture_uncertain: _retiring_session = ""
	if _capture_uncertain:
		voice_error.emit("Не подтверждена остановка микрофона. Новый сеанс заблокирован.")
	return false

func stop_capture() -> bool:
	_capture_revision += 1
	var session := _capture_session if not _capture_session.is_empty() else _retiring_session
	_capture_session = ""
	_retiring_session = session
	if OS.get_name() == "Android":
		if android_mic != null: android_mic.set_mode("off", 0.5, true)
		_capture_transition = false
		return true
	if _capture_transition:
		# start_capture observes revision and owns off cleanup.
		return false
	if session.is_empty() and not _capture_uncertain:
		_mode_payload = {"mode":"off"}
		return true
	if not _sidecar_ready or not _capture_protocol_ready or session.is_empty():
		_capture_uncertain = true
		voice_error.emit("Не подтверждена остановка микрофона.")
		return false
	_capture_transition = true
	var stopped := await _capture_command("off", session, null, {})
	_capture_uncertain = not (_capture_ack_success(stopped, "off", session))
	_capture_transition = false
	if not _capture_uncertain: _retiring_session = ""
	if _capture_uncertain: voice_error.emit("Не подтверждена остановка микрофона.")
	return not _capture_uncertain

func send_command(command: String, data: Dictionary = {}) -> void:
	if not _supports_windows_sidecar() or socket.get_ready_state() != WebSocketPeer.STATE_OPEN: return
	var payload := data.duplicate(true)
	payload["command"] = command
	socket.send_text(JSON.stringify(payload))

func set_mode(mode: String, _device: Variant = null, _options: Dictionary = {}) -> void:
	# Saved legacy preferences remain, but only explicit owner actions start capture.
	if mode == "off" or mode == "push_to_talk":
		await stop_capture()

func set_tts_state(playing: bool, spoken_text := "") -> void:
	if OS.get_name() == "Windows":
		send_command("tts_state", {"playing": playing, "text": spoken_text})

func health() -> Dictionary:
	if OS.get_name() == "Android":
		return {"ok": android_runtime.is_available(), "runtime": "android-native", "capabilities": android_runtime.capabilities()}
	return await _json_request("/health", HTTPClient.METHOD_GET, {})

func verify_voice_module() -> Dictionary:
	if OS.get_name() == "Android":
		return {"ok":false,"error":"Проверка установки доступна в Windows."}
	if not await _ensure_sidecar_ready():
		return {"ok":false,"error":"Не удалось подключить голосовой модуль."}
	var result := await _json_request("/setup_probe", HTTPClient.METHOD_POST, {}, 90.0)
	if result.get("ok") != true or result.get("backend") != "AuroraVoice" or result.get("probe") != "tts_v1":
		if int(result.get("http",0)) == 404:
			return {"ok":false,"restart_required":true,"error":"Работает прежний голосовой модуль. Перезапустите приложение и повторите проверку."}
		return {"ok":false,"error":str(result.get("error","Синтез речи не подтверждён."))}
	var root := OS.get_executable_path().get_base_dir().path_join("voice")
	var marker := root.path_join("runtime_repair_managed.ok")
	if (FileAccess.file_exists(marker) or _xtts_enabled(root)) and result.get("runtime_kind") != "managed":
		return {"ok":false,"restart_required":true,"error":"Работает прежний голосовой модуль. Перезапустите приложение и повторите проверку."}
	return result

func devices() -> Dictionary:
	if OS.get_name() != "Windows": return {"ok": true, "devices": []}
	return await _json_request("/devices", HTTPClient.METHOD_GET, {})

func synthesize(text: String, emotion: String, intensity: float, options: Dictionary = {}) -> Dictionary:
	if OS.get_name() == "Android":
		return android_runtime.synthesize_speech(text, float(options.get("speed", 1.0)), emotion, intensity)
	var body := options.duplicate(true)
	body.merge({"text": text, "emotion": emotion, "intensity": intensity}, true)
	return await _json_request("/say", HTTPClient.METHOD_POST, body, 240.0)

func transcribe_file(path: String) -> Dictionary:
	if OS.get_name() == "Android":
		return android_runtime.transcribe("", ProjectSettings.globalize_path(path), "ru")
	return await _json_request("/stt_path", HTTPClient.METHOD_POST, {"path": ProjectSettings.globalize_path(path)}, 300.0)

func get_phrase(category: String) -> String:
	if OS.get_name() == "Android": return ""
	var result := await _json_request("/phrase/" + category.uri_encode(), HTTPClient.METHOD_GET, {})
	return str(result.get("text", "")) if result.get("ok", false) else ""

func clear_cache() -> Dictionary:
	if OS.get_name() == "Android": return android_runtime.clear_voice_cache()
	return await _json_request("/cache/clear", HTTPClient.METHOD_POST, {})

func _json_request(path: String, method: HTTPClient.Method, payload: Dictionary, timeout := 30.0) -> Dictionary:
	if not _supports_windows_sidecar():
		return {"ok": false, "error": "Голосовой модуль пока недоступен на этой платформе.", "reason": "unsupported_platform"}
	if path == "/health" or path.begins_with("/phrase/"):
		if not _sidecar_ready:
			return {"ok": false, "standby": true, "error": "Голосовой модуль ожидает использования."}
	elif not await _ensure_sidecar_ready():
		return {"ok": false, "error": "Не удалось запустить локальный голосовой модуль."}
	var req := HTTPRequest.new()
	req.timeout = timeout
	# Local control replies must never be redirected to another endpoint.
	req.max_redirects = 0
	# Speech text and metadata are JSON, not audio bytes. Bound unsolicited replies.
	req.body_size_limit = 8 * 1024 * 1024 if path in ["/say", "/stt_path"] else 1024 * 1024
	add_child(req)
	var headers := PackedStringArray(["Content-Type: application/json"])
	var body := "" if payload.is_empty() else JSON.stringify(payload)
	var err := req.request(HTTP_BASE + path, headers, method, body)
	if err != OK:
		req.queue_free()
		return {"ok": false, "error": "Не удалось отправить запрос голосовому модулю."}
	var result: Array = await req.request_completed
	req.queue_free()
	var code := int(result[1])
	if int(result[0]) != HTTPRequest.RESULT_SUCCESS:
		var message := "Ответ голосового модуля не получен полностью."
		if int(result[0]) == HTTPRequest.RESULT_TIMEOUT:
			message = "Голосовой модуль не ответил вовремя."
		if method == HTTPClient.METHOD_POST:
			message += " Результат действия не подтверждён."
		return {"ok": false, "http": code, "error": message}
	if code < 200 or code >= 300:
		return {"ok": false, "http": code, "error": "Голосовой модуль не выполнил запрос (код %d)." % code}
	var raw := (result[3] as PackedByteArray).get_string_from_utf8()
	var parser := JSON.new()
	if raw.is_empty() or parser.parse(raw) != OK or not parser.data is Dictionary:
		return {"ok": false, "http": code, "error": "Некорректный ответ голосового модуля."}
	var parsed: Dictionary = parser.data
	if not parsed.get("ok") is bool:
		return {"ok": false, "http": code, "error": "Голосовой модуль не подтвердил результат."}
	if not parsed.ok:
		return {"ok": false, "http": code, "error": _voice_failure_message(path, parsed)}
	if not _voice_result_valid(path, parsed):
		return {"ok": false, "http": code, "error": "Голосовой модуль вернул неполные или некорректные данные."}
	return parsed

func _voice_failure_message(path: String, data: Dictionary) -> String:
	# Keep the server's defined, user-facing setup reasons; never expose raw HTTP
	# bodies or arbitrary diagnostic text from another listener.
	if path == "/setup_probe":
		var reason = data.get("error")
		if reason is String and reason in [
			"Контрольная фраза превышает выбранный предел озвучивания.",
			"Выбранный XTTS не готов.",
			"Контрольный синтез не подтверждён.",
			"Ошибка контрольного синтеза."]:
			return reason
		return "Не удалось подтвердить синтез речи."
	return "Голосовой модуль не выполнил действие."

func _voice_finite_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))

func _voice_integer(value: Variant, minimum: int) -> bool:
	return _voice_finite_number(value) and float(value) >= minimum and float(value) == floorf(float(value))

func _voice_result_valid(path: String, data: Dictionary) -> bool:
	if path == "/health":
		return data.get("backend") is String and data.backend == "AuroraVoice"
	if path == "/setup_probe":
		return data.get("backend") is String and data.backend == "AuroraVoice" \
			and data.get("probe") is String and data.probe == "tts_v1" \
			and data.get("engine") is String and not data.engine.strip_edges().is_empty() \
			and _voice_integer(data.get("samples"), 1) \
			and data.get("runtime_kind") is String and data.runtime_kind in ["portable", "managed"] \
			and data.get("microphone_checked") is bool and not data.microphone_checked
	if path == "/say":
		if not data.get("path") is String or data.path.strip_edges().is_empty() or data.path.get_extension().to_lower() != "wav":
			return false
		if not _voice_finite_number(data.get("duration")) or float(data.duration) <= 0.0 or not _voice_integer(data.get("sample_rate"), 1):
			return false
		if not data.get("amplitude") is Array:
			return false
		for point in data.amplitude:
			if not _voice_finite_number(point) or float(point) < 0.0 or float(point) > 1.0:
				return false
		return true
	if path == "/stt_path" or path.begins_with("/phrase/"):
		return data.get("text") is String
	if path == "/devices":
		if not data.get("devices") is Array:
			return false
		for device in data.devices:
			if not device is Dictionary or not _voice_integer(device.get("id"), 0) or not device.get("name") is String or not _voice_integer(device.get("channels"), 1):
				return false
		return true
	return path == "/cache/clear"
