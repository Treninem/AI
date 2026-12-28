extends SceneTree

class FileFixture extends AuroraFileSetupWizard:
	var launch_count := 0
	var alive := true
	var verify_count := 0
	func _supports_setup_platform() -> bool: return true
	func _manager() -> AttachmentManager: return null
	func _installer_path() -> String: return "fixture.ps1"
	func _launch_setup_process(_args: PackedStringArray) -> int:
		launch_count += 1
		return 12341
	func _setup_process_running(_pid: int) -> bool: return alive
	func _verify() -> void:
		verify_count += 1
		await get_tree().process_frame
		operation.finish(true, "Контрольный документ: fixture")
		_sync()
class VoiceFixture extends AuroraVoiceSetupWizard:
	var launch_count := 0
	var alive := true
	var verify_count := 0
	func _supports_setup_platform() -> bool: return true
	func _voice_in_use() -> bool: return false
	func _runtime_ready_on_disk() -> bool: return false
	func _installer_path() -> String: return "fixture.ps1"
	func _launch_setup_process(_args: PackedStringArray) -> int:
		launch_count += 1
		return 12342
	func _setup_process_running(_pid: int) -> bool: return alive
	func _verify(_after_install: bool) -> void:
		verify_count += 1
		await get_tree().process_frame
		operation.finish(true, "Синтез: fixture")
		_sync()
var checks := 0
var failures := 0
func _initialize() -> void: _run.call_deferred()
func check(label: String, ok: bool) -> void:
	checks += 1
	if not ok: failures += 1
	print("CHECK ", label, " ", "PASS" if ok else "FAIL")
func ready_state(op: RefCounted) -> void:
	var f := FileAccess.open(op.attempt, FileAccess.WRITE)
	if f != null:
		f.store_string('{"stage":"ready","progress":100,"message":"fixture"}')
		f.close()
func frames(n := 3) -> void:
	for i in n: await process_frame
func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	for id in ["FileSetup","VoiceSetup"]:
		var original := main.get_node(id)
		main.remove_child(original)
		original.free()
	var f := FileFixture.new()
	f.name = "FileSetup"
	main.add_child(f)
	var v := VoiceFixture.new()
	v.name = "VoiceSetup"
	main.add_child(v)
	root.add_child(main)
	await frames(12)
	f.set_process(false)
	v.set_process(false)
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("files")
	await frames()
	f.build_inline(settings.popup.find_child("SettingsFileSetupInline", true, false) as VBoxContainer)
	check("file inline opens",settings.call("_toggle_inline_module","FileSetup",true) and not f.popup.visible)
	f.install_button.pressed.emit()
	check("file launch and UI busy",f.launch_count == 1 and f.install_button.disabled and f.cancel_button.visible and f.progress.value == 0)
	f.install_button.pressed.emit()
	check("file duplicate blocked",f.launch_count == 1)
	v.install_button.pressed.emit()
	check("voice blocked during file",v.launch_count == 0 and v.detail_label.text.contains("Другой"))
	ready_state(f.operation)
	f._read_state()
	check("file setup 100 still not ready",f.progress.value == 85 and f.operation.phase == "install" and f.verify_count == 0)
	f.cancel_button.pressed.emit()
	check("cancel marker written",FileAccess.file_exists(f.operation.cancel_path) and f.install_button.disabled and f.cancel_button.disabled)
	f._read_state()
	check("active child cancels cooperatively",f.setup_pid > 0 and f.operation.busy())
	f.alive = false
	for i in 3: f._read_state()
	check("cancelled file release",f.operation.phase == "cancelled" and f.progress.value < 100 and not f.install_button.disabled and f.verify_count == 0)
	settings.show_settings("voice")
	await frames()
	v.build_inline(settings.popup.find_child("SettingsVoiceSetupInline", true, false) as VBoxContainer)
	check("voice inline opens",settings.call("_toggle_inline_module","VoiceSetup",true) and not v.popup.visible)
	v.install_button.pressed.emit()
	check("voice now starts",v.launch_count == 1 and v.install_button.disabled and v.progress.value == 0)
	ready_state(v.operation)
	v.alive = false
	for i in 3: v._read_real_state()
	check("voice verifies after process",v.operation.phase == "verify" and v.progress.value == 90 and v.verify_count == 1)
	f.test_button.pressed.emit()
	check("file test blocked during voice",f.verify_count == 0)
	await frames()
	check("voice ready after probe",v.operation.phase == "ready" and v.progress.value == 100 and not v.install_button.disabled)
	v.test_button.pressed.emit()
	check("voice recheck truthful",v.operation.phase == "verify" and v.progress.value == 90 and v.verify_count == 2)
	await frames()
	check("voice second verification",v.operation.phase == "ready" and v.progress.value == 100 and v.launch_count == 1)
	print("M2050_WIZARDS checks=",checks," failed=",failures)
	main.queue_free()
	await frames()
	quit(0 if failures == 0 else 1)
