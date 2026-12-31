extends SceneTree

class SetupFixture extends AuroraVoiceSetupWizard:
	var launches: Array[String] = []
	func _supports_setup_platform() -> bool: return true
	func _show_xtts_picker(_picker: FileDialog) -> void: pass
	func _start_install(path: String = "", enabled := false) -> void:
		if enabled: launches.append(path)
		else: launches.append("unexpected base")

var checks := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame
func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1050,620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var original := main.get_node("VoiceSetup")
	main.remove_child(original)
	original.free()
	var setup := SetupFixture.new()
	setup.name = "VoiceSetup"
	main.add_child(setup)
	root.add_child(main)
	await create_timer(0.6).timeout
	var panel := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	panel.show_settings("voice")
	await settle()
	var host := panel.popup.find_child("SettingsVoiceSetupInline", true, false) as VBoxContainer
	setup.build_inline(host)
	panel.call("_toggle_inline_module", "VoiceSetup", true)
	await settle()
	var path := ProjectSettings.globalize_path("user://fixture-only.wav")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("synthetic fixture; never played")
	f.close()
	setup.advanced_button.pressed.emit()
	var picker := setup.xtts_file_dialog
	var first_ticket := setup._xtts_epoch
	check(picker != null and picker.get_parent() == panel.popup, "Picker belongs to Settings")
	check(setup.launches.is_empty(), "Picker alone cannot launch")
	picker.file_selected.emit(path)
	await settle()
	var card := setup._xtts_consent
	check(card != null and card.is_visible_in_tree() and panel.popup.visible and not setup.popup.visible, "Consent in same Settings surface")
	check(not setup._action_row.visible and setup.launches.is_empty(), "Regular actions hidden; no speculative install")
	check(card.find_child("VoiceSetupXttsAccept",true,false).text == "Принимаю и установить", "Explicit license action")
	card.find_child("VoiceSetupXttsCancel",true,false).pressed.emit()
	check(setup.pending_xtts_wav.is_empty() and setup._action_row.visible and setup.launches.is_empty(), "Cancel removes pending consent")
	setup._confirm_xtts_install(first_ticket)
	check(setup.launches.is_empty(), "Old consent rejected")
	setup.advanced_button.pressed.emit()
	var old_picker := setup.xtts_file_dialog
	var old_ticket := setup._xtts_epoch
	panel.call("_toggle_inline_module", "VoiceSetup")
	check(setup.xtts_file_dialog == null and setup.pending_xtts_wav.is_empty(), "Collapse invalidates picker")
	panel.call("_toggle_inline_module", "VoiceSetup", true)
	setup.advanced_button.pressed.emit()
	var new_picker := setup.xtts_file_dialog
	old_picker.file_selected.emit(path)
	check(setup.xtts_file_dialog == new_picker and setup._xtts_consent == null, "Old chooser cannot consume new session")
	new_picker.file_selected.emit(path)
	await settle()
	check(not setup._action_row.visible and setup._xtts_consent.is_visible_in_tree(), "Deferred cleanup cannot reveal actions in new consent")
	setup._confirm_xtts_install(old_ticket)
	check(setup.launches.is_empty(), "Old consent cannot authorize new card")
	panel.show_settings("files")
	await settle()
	check(setup.pending_xtts_wav.is_empty() and setup._xtts_consent == null and setup.launches.is_empty(), "Page change revokes approval")
	var file_toggle := panel.popup.find_child("SettingsFileSetupToggle",true,false) as Button
	check(file_toggle.text.begins_with("Установка модуля разбора файлов"), "File module disclosure distinct from action")
	panel.show_settings("voice")
	await settle()
	setup.advanced_button.pressed.emit()
	setup.xtts_file_dialog.file_selected.emit(path)
	var closing_ticket := setup._xtts_epoch
	panel.popup.hide()
	check(setup.pending_xtts_wav.is_empty() and setup._xtts_consent == null, "Settings close revokes approval")
	setup._confirm_xtts_install(closing_ticket)
	check(setup.launches.is_empty(), "Closed settings cannot install")
	panel.show_settings("voice")
	await settle()
	setup.advanced_button.pressed.emit()
	setup.xtts_file_dialog.file_selected.emit(path)
	var accept_ticket := setup._xtts_epoch
	setup._xtts_consent.find_child("VoiceSetupXttsAccept",true,false).pressed.emit()
	check(setup.launches == [path], "Explicit accept calls installer once (mock)")
	setup._confirm_xtts_install(accept_ticket)
	check(setup.launches.size() == 1 and setup.pending_xtts_wav.is_empty(), "Repeat ignored")
	setup.advanced_button.pressed.emit()
	setup.xtts_file_dialog.file_selected.emit(path + ".txt")
	check(setup._xtts_consent == null and setup.launches.size() == 1, "Non-WAV rejected")
	setup.advanced_button.pressed.emit()
	setup.xtts_file_dialog.canceled.emit()
	check(setup.xtts_file_dialog == null and setup._xtts_consent == null, "Picker cancel clears request")
	panel.popup.hide()
	setup.show_setup()
	await settle()
	check(setup.popup.visible and setup.content.get_parent() == setup.popup, "Standalone compatibility remains")
	setup.advanced_button.pressed.emit()
	check(setup.xtts_file_dialog.get_parent() == setup.popup, "Standalone chooser parent")
	setup.xtts_file_dialog.file_selected.emit(path)
	check(setup._xtts_consent.is_visible_in_tree() and setup.launches.size() == 1, "Standalone explicit consent in existing window")
	setup.popup.hide()
	await settle()
	check(setup.pending_xtts_wav.is_empty() and setup._xtts_consent == null and setup.launches.size() == 1, "Standalone close invalidates consent")
	main.queue_free()
	await settle()
	print("SETTINGS_VOICE_CONSENT_INLINE %d/%d" % [checks-failures,checks])
	quit(0 if failures == 0 else 1)
