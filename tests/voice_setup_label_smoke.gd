extends SceneTree

class SetupFixture extends AuroraVoiceSetupWizard:
	func _supports_setup_platform() -> bool: return true
	func _launch_setup_process(_args: PackedStringArray) -> int:
		push_error("Unexpected setup process launch in layout fixture")
		return -1

func _initialize() -> void: _run.call_deferred()
func _frames(count := 10) -> void:
	for i in count: await process_frame
func _require(ok: bool, message: String) -> bool:
	if not ok: push_error(message); quit(1)
	return ok
func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var original := main.get_node("VoiceSetup")
	main.remove_child(original)
	original.free()
	var setup := SetupFixture.new()
	setup.name = "VoiceSetup"
	main.add_child(setup)
	root.add_child(main)
	await _frames(12)
	var panel := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	panel.show_settings("voice")
	await _frames()
	var host := panel.popup.find_child("SettingsVoiceSetupInline", true, false) as VBoxContainer
	var toggle := panel.popup.find_child("SettingsVoiceSetupToggle", true, false) as Button
	if not _require(host != null and toggle != null and setup.popup != null and not setup.popup.visible and setup.setup_pid == 0, "Module must remain optional, inline host present"): return
	# Synthetic Windows platform gate only; native device/install is not invoked.
	setup.build_inline(host)
	for dims in [Vector2i(1050,620),Vector2i(560,460)]:
		root.size = dims
		await _frames()
		if not _require(panel.call("_toggle_inline_module", "VoiceSetup", true) and host.visible and not setup.popup.visible, "Module must open inline, without nested popup"): return
		await _frames(12)
		var row := host.find_child("VoiceSetupActions", true, false) as HFlowContainer
		if not _require(row != null, "Missing inline action row"): return
		for id in ["VoiceSetupInstall", "VoiceSetupAdvanced", "VoiceSetupTest", "VoiceSetupListen", "VoiceSetupMicTest"]:
			var b := row.get_node_or_null(id) as Button
			if not _require(b != null, "Missing action " + id): return
			var width := b.get_theme_font("font").get_string_size(b.text,HORIZONTAL_ALIGNMENT_LEFT,-1,b.get_theme_font_size("font_size")).x
			print("Voice_BUTTON label=",b.text," size=",b.size," text_width=",width)
			if not _require(not b.clip_text and b.size.x >= width and b.size.y >= 25 and b.size.y <= 32 and b.is_visible_in_tree() and not b.pressed.get_connections().is_empty() and b.get_global_rect().end.x <= host.get_global_rect().end.x + 1.0, "Clipped or unreachable action: " + id): return
		if not _require(not setup.cancel_button.visible and not setup.later_button.visible, "Cancel idle or redundant close leaked into inline block"): return
		if not _require(panel.call("_toggle_inline_module", "VoiceSetup") and not host.visible and setup.setup_pid == 0 and not setup.popup.visible, "Collapse must not launch or create modal"): return
	print("TRENVOQ_Voice_LABELS_OK inline=true compact=true no_install=true native=false")
	main.queue_free()
	await _frames()
	quit(0)
