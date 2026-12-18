extends "res://tests/ui_real_input_smoke.gd"

class VoiceFixture extends AuroraVoiceBridge:
	var probes := 0
	var launches := 0

	func _ready() -> void:
		set_process(false)

	func _supports_windows_sidecar() -> bool:
		return true

	func _connect_ws() -> void:
		probes += 1

	func _start_backend_if_installed() -> void:
		launches += 1

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var packed := load("res://main.tscn") as PackedScene
	var main := await _instantiate(packed, Vector2i(1280, 900))
	var panel := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	if not await _real_click(main.find_child("SettingsButton", true, false), "Настройки"):
		return
	if not await _real_click(panel.popup.find_child("SettingsNav_voice", true, false), "Голос"):
		return
	var page := panel.popup.find_child("SettingsPage_voice", true, false) as Control
	if page == null or not page.is_visible_in_tree():
		_fail("The actual Settings → Voice page did not open", 41)
		return

	var voice := VoiceFixture.new()
	root.add_child(voice)
	voice.request_sidecar()
	voice.connected = true
	voice._sidecar_ready = true
	voice._launch_attempted = true
	voice._process(0.01)
	if voice._sidecar_requested or voice._sidecar_ready or voice.launches != 0:
		_fail("Idle voice disconnect caused spontaneous restart", 42)
		return
	voice.request_sidecar()
	voice._process(0.01)
	if voice.probes < 2 or voice.launches != 1:
		_fail("Intentional use did not cold-start after an idle disconnect", 43)
		return
	voice.set_mode("continuous")
	voice.connected = true
	voice._sidecar_ready = true
	voice._process(0.01)
	if not voice._sidecar_requested:
		_fail("Continuous request lost its reconnect privilege", 44)
		return
	print("TRENVOQ_VOICE_IDLE_SETTINGS_OK settings_pointer=true owned_idle_no_reload=true intentional_reload=true continuous_kept=true")
	voice.queue_free()
	main.queue_free()
	await process_frame
	quit(0)
