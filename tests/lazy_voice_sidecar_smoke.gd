extends SceneTree

class FixtureVoiceBridge extends AuroraVoiceBridge:
	var connection_attempts := 0
	var process_launches := 0
	var commands: Array[Dictionary] = []

	func _ready() -> void:
		set_process(false)

	func _supports_windows_sidecar() -> bool:
		return true

	func _connect_ws() -> void:
		connection_attempts += 1

	func _start_backend_if_installed() -> void:
		process_launches += 1

	func send_command(name: String, data: Dictionary = {}) -> void:
		commands.append({"name": name, "data": data.duplicate(true)})
		if name == "set_mode" and data.has("request_id"):
			_handle_packet(JSON.stringify({"event":"mode_result", "ok":true, "request_id":data.request_id, "session_id":data.session_id, "mode":data.mode}))

func _init() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok

func _run() -> void:
	var manager := AuroraVoiceManager.new()
	var fixture := FixtureVoiceBridge.new()
	manager.bridge.free()
	manager.bridge = fixture
	root.add_child(manager)
	if not _require(manager.settings.get("mic_mode") == "off" and fixture.connection_attempts == 0 and fixture.process_launches == 0, "Fresh voice profile did not remain asleep"):
		return
	var health := await fixture.health()
	if not _require(health.get("standby", false) and fixture.connection_attempts == 0, "Passive voice health woke the backend"):
		return
	manager.set_mic_mode("wake_word")
	if not _require(fixture.connection_attempts == 0 and fixture.process_launches == 0, "Legacy wake mode must not open microphone or launch backend"):
		return
	manager.queue_free()
	await process_frame
	var reloaded := AuroraVoiceManager.new()
	var reload_fixture := FixtureVoiceBridge.new()
	reloaded.bridge.free()
	reloaded.bridge = reload_fixture
	root.add_child(reloaded)
	if not _require(reload_fixture.connection_attempts == 0 and reloaded.settings.get("mic_mode") == "wake_word", "Legacy preference must persist without resuming capture"):
		return
	reload_fixture.request_sidecar()
	if not _require(reload_fixture.connection_attempts == 1 and reload_fixture.process_launches == 0, "Explicit use must probe first"):
		return
	reload_fixture._process(0.01)
	if not _require(reload_fixture.process_launches == 1, "Cold explicit use must launch once"):
		return
	reload_fixture._handle_packet('{"event":"backend_ready","capture_protocol":1}')
	if not _require(await reloaded.start_listening(), "Explicit listening did not obtain correlated confirmation"):
		return
	if not _require(not reload_fixture._capture_session.is_empty() and reload_fixture.commands[-1].data.get("mode") == "continuous", "Explicit listening lost its pending session"):
		return
	if not _require(await reloaded.stop_listening() and reload_fixture._capture_session.is_empty(), "Explicit stop did not obtain correlated confirmation"):
		return
	if not _require(not FileAccess.get_file_as_string("res://voice/voice_bridge.gd").contains('HTTP_BASE + "/shutdown"'), "Exit still sends unauthenticated shutdown to a fixed port"):
		return
	print("TRENVOQ_VOICE_SIDECAR_LAZY_OK boot=false passive=false legacy_not_resumed=true persisted=true explicit_listening=true stop_confirmed=true fixed_port_shutdown=false")
	quit(0)
