extends SceneTree


# Run the actual VoiceManager startup policy without starting its backend,
# accessing the microphone, or modifying user:// voice preferences.
class StartupVoiceProbe:
	extends "res://voice/voice_manager.gd"

	var spoken: Array[String] = []
	var startup_sounds := 0

	func _apply_mic_mode() -> void:
		pass

	func _play_system_sound(kind: String) -> void:
		if kind == "startup":
			startup_sounds += 1

	func _phrase(_category: String) -> String:
		return "Проверочная фраза."

	func say(text: String, emotion := "auto", intensity := -1.0, options: Dictionary = {}) -> void:
		spoken.append(text)

# Deterministically finish recognition after an intervening mic-mode change.
class AndroidMicProbe:
	extends "res://voice/android_mic_monitor.gd"

	signal recognition_finished(result: Dictionary)

	func _transcribe_segment(_samples: PackedFloat32Array) -> Dictionary:
		return await recognition_finished

	func start_segment(overlaps_tts := false) -> void:
		_segment.resize(int(_source_rate * MIN_SPEECH_SEC) + 1)
		_started_during_tts = overlaps_tts
		_tts_text_at_start = "Проверка акустики"
		_finish_segment()


func _init() -> void:
	var nodes: Array[Node] = [
		AuroraVoiceBridge.new(),
		AuroraSpeechQueue.new(),
		AuroraEmotionController.new(),
		AuroraAvatarVoiceController.new(),
		AuroraWakeWordController.new(),
		AuroraAndroidMicMonitor.new(),
		AuroraFoxAvatarView.new(),
		AuroraModelSetupWizard.new(),
		LocalModelManager.new(),
		AndroidFirstRun.new(),
		MobileUIAdapter.new(),
		FileIntelligenceClient.new(),
		AttachmentManager.new(),
		AuroraFileSetupWizard.new(),
		AndroidFileToolBridge.new(),
		ProjectAccessStore.new(),
		ProjectIndexClient.new(),
		ProjectIndexToolBridge.new(),
		TrustedProjectSandboxBridge.new(),
		WindowsTrustedProjectBridge.new(),
		DeveloperRuntimeManager.new(),
		DeveloperRuntimeToolBridge.new(),
		RuntimeExtensionManager.new(),
		SelfImprovementOverlay.new(),
	]
	for node in nodes:
		if node == null:
			push_error("AuroraFox subsystem class failed to instantiate")
			quit(2)
			return
		node.free()
	# AuroraSettingsOverlay intentionally depends on project autoloads AuroraVoice/AuroraUpdate.
	# It is validated by the full Godot project import step, not this standalone --script smoke.
	call_deferred("_verify_startup_greeting")


func _verify_startup_greeting() -> void:
	var silent := StartupVoiceProbe.new()
	silent.settings["startup_greeting"] = false
	await silent._on_backend_ready({})
	await silent._on_backend_ready({})
	if not silent.spoken.is_empty() or silent.startup_sounds != 1:
		push_error("VOICE_STARTUP_OPT_IN_FAIL: disabled greeting spoke, or reconnect retriggered startup")
		quit(3)
		return
	var enabled := StartupVoiceProbe.new()
	enabled.settings["startup_greeting"] = true
	await enabled._on_backend_ready({})
	await enabled._on_backend_ready({})
	if enabled.spoken.size() != 1 or not enabled.spoken[0].contains("Проверочная фраза.") or enabled.startup_sounds != 1:
		push_error("VOICE_STARTUP_OPT_IN_FAIL: enabled greeting missing or repeated")
		quit(4)
		return
	print("VOICE_STARTUP_OPT_IN_PASS")
	silent.free()
	enabled.free()
	if not _verify_android_capture_lifetime():
		push_error("ANDROID_STT_CAPTURE_LIFETIME_FAIL")
		quit(5)
		return
	print("ANDROID_STT_CAPTURE_LIFETIME_PASS")
	print("AURORA_VOICE_GODOT_SMOKE_OK")
	quit(0)


func _verify_android_capture_lifetime() -> bool:
	var mic := AndroidMicProbe.new()
	var events: Array[String] = []
	mic.transcript_ready.connect(func(_text): events.append("transcript"))
	mic.barge_in.connect(func(_text): events.append("barge-in"))
	mic.wake_detected.connect(func(_text): events.append("wake"))
	mic.microphone_error.connect(func(_message): events.append("error"))
	var recognized := {"ok": true, "text": "Стоп сейчас"}

	mic.set_mode("continuous")
	mic.start_segment(true)
	mic.set_mode("off")
	mic.recognition_finished.emit(recognized)
	var off_is_silent := events.is_empty() and mic.conversation_until == 0.0 and not mic._busy_stt

	mic.set_mode("continuous")
	mic.start_segment()
	mic.set_mode("off")
	mic.set_mode("continuous")
	mic.recognition_finished.emit(recognized)
	var reenabled_is_silent := events.is_empty() and mic.conversation_until == 0.0 and not mic._busy_stt

	mic.start_segment()
	mic.set_mode("push_to_talk")
	mic.recognition_finished.emit({"ok": false, "error": "Old session"})
	var ptt_is_silent := events.is_empty() and not mic._busy_stt

	mic.set_mode("wake_word")
	mic.start_segment()
	mic.recognition_finished.emit({"ok": true, "text": "Эй Фокс"})
	mic.start_segment()
	mic.recognition_finished.emit({"ok": true, "text": "Здесь помощник"})
	mic.start_segment()
	mic.recognition_finished.emit({"ok": true, "text": "Эй, помощник!"})
	mic.set_mode("continuous")
	mic.start_segment()
	mic.recognition_finished.emit(recognized)
	mic.start_segment(true)
	mic.recognition_finished.emit({"ok": true, "text": "Проверка акустики"})
	mic.start_segment(true)
	mic.recognition_finished.emit(recognized)
	var live_session_works := events == ["wake", "transcript", "barge-in"]
	mic.runtime.free()
	mic.free()
	return off_is_silent and reenabled_is_silent and ptt_is_silent and live_session_works
