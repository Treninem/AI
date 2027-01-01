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
	root.content_scale_size = Vector2i(1050,620)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview",true)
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
	for dims in [Vector2i(1280,900),Vector2i(1050,620),Vector2i(560,460)]:
		root.size = dims
		root.content_scale_size = dims
		await _frames()
		if not _require(root.content_scale_size == dims, "Exact logical dimensions"): return
		if not _require(panel.call("_toggle_inline_module", "VoiceSetup", true) and host.visible and not setup.popup.visible, "Module must open inline, without nested popup"): return
		await _frames(12)
		var row := host.find_child("VoiceSetupActions", true, false) as HFlowContainer
		if not _require(row != null, "Missing inline action row"): return
		for id in ["VoiceSetupInstall", "VoiceSetupAdvanced", "VoiceSetupTest", "VoiceSetupListen", "VoiceSetupMicTest"]:
			var b := row.get_node_or_null(id) as Button
			if not _require(b != null, "Missing action " + id): return
			var caption := str(b.get_meta(&"settings_action_label", ""))
			var width := 44.0
			print("Voice_BUTTON label=",b.text," size=",b.size," text_width=",width)
			if not _require(not b.clip_text and b.text.is_empty() and not caption.is_empty() and b.accessibility_name == caption and b.tooltip_text.begins_with(caption) and b.icon != null and b.get_theme_constant("icon_max_width") == 32 and b.size.x >= width and b.size.y >= 44 and b.is_visible_in_tree() and not b.pressed.get_connections().is_empty() and b.get_global_rect().end.x <= host.get_global_rect().end.x + 1.0, "Clipped or unreachable action: " + id): return
		setup._repair_required = true
		setup._sync()
		if not _require(setup.install_button.text.is_empty() and setup.install_button.accessibility_name == "Восстановить" and setup.install_button.icon.resource_path.ends_with("/reset.png"), "Dynamic repair icon and accessible caption"): return
		setup._repair_required = false
		setup._sync()
		if not _require(setup.install_button.icon.resource_path.ends_with("/install.png") and setup.install_button.text.is_empty(), "Restore setup icon"): return
		if not _require(setup.cancel_button.accessibility_name == "Отменить подготовку" and setup.cancel_button.icon.resource_path.ends_with("/cancel.png"), "Explicit cancel icon and accessible name"): return
		setup._on_mic_test_status("Идёт запись (синтетическая проверка)")
		if not _require(setup.mic_test_button.text.is_empty() and setup.mic_test_button.accessibility_name == "Завершить проверку" and setup.mic_test_button.icon.resource_path.ends_with("/stop.png"), "Dynamic mic stop action"): return
		setup._on_mic_test_status("Запись закончена (синтетическая проверка)")
		if not _require(setup.mic_test_button.text.is_empty() and setup.mic_test_button.accessibility_name == "Проверить микрофон" and setup.mic_test_button.icon.resource_path.ends_with("/microphone.png"), "Dynamic mic restore action"): return
		if not _require(not setup.cancel_button.visible and not setup.later_button.visible, "Cancel idle or redundant close leaked into inline block"): return
		if not _require(panel.call("_toggle_inline_module", "VoiceSetup") and not host.visible and setup.setup_pid == 0 and not setup.popup.visible, "Collapse must not launch or create modal"): return
	print("TRENVOQ_VOICE_LABELS_OK inline=true compact=true no_install=true native=false")
	main.queue_free()
	await _frames()
	quit(0)
