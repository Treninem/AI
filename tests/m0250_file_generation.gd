extends SceneTree
class ProbeClient extends FileIntelligenceClient:
	var service := "user://probe_service.py"
	var mode := "valid"
	var calls := 0
	var switched := false
	func _ready() -> void: pass
	func _desktop_service_supported() -> bool: return true
	func _find_runtime() -> Dictionary:
		return {"service": service, "portable":switched}
	func _request(_path:String,_method:HTTPClient.Method,_payload:Dictionary,_timeout:float,_track_analysis:=false,_allow_launch:=true) -> Dictionary:
		calls += 1
		var digest := FileAccess.get_sha256(service)
		await get_tree().process_frame
		var r := {"ok":true,"backend":"AuroraFileIntelligence","runtime":"managed","probe":"docx_v1","source_sha256":digest}
		match mode:
			"old": r["source_sha256"]="0".repeat(64)
			"missing": r.erase("source_sha256")
			"typed": r["source_sha256"]=42
			"changed":
				var f := FileAccess.open(service,FileAccess.WRITE)
				f.store_string("synthetic updated source")
				f.close()
			"switched": switched=true
			"busy": return {"ok":false,"busy":true,"error":"Занято"}
			"wrong_runtime": r["runtime"]="portable"
			"wrong_backend": r["backend"]="other"
			"wrong_probe": r["probe"]="other"
			"old404": return {"ok":false,"http":404}
		return r
class SetupFixture extends AuroraFileSetupWizard:
	func _supports_setup_platform() -> bool: return true
	func _launch_setup_process(_args:PackedStringArray) -> int:
		push_error("unexpected launch")
		return -1
var total := 0
var failed := 0
func _initialize() -> void: run.call_deferred()
func check(ok:bool, label:String) -> void:
	total += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failed += 1
func frames(n:=12) -> void:
	for i in n: await process_frame
func run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var f := FileAccess.open("user://probe_service.py",FileAccess.WRITE)
	f.store_string("synthetic only")
	f.close()
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var attachments := main.get("attachments") as AttachmentManager
	if attachments==null:
		print("fixture missing attachments")
		quit(90)
		return
	attachments.intelligence.free()
	var client := ProbeClient.new()
	attachments.intelligence=client
	var original := main.get_node("FileSetup")
	main.remove_child(original)
	original.free()
	var setup := SetupFixture.new()
	setup.name="FileSetup"
	main.add_child(setup)
	root.add_child(main)
	await frames()
	var panel := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	panel.show_settings("files")
	await frames()
	var host := panel.popup.find_child("SettingsFileSetupInline",true,false) as VBoxContainer
	setup.build_inline(host)
	panel.call("_toggle_inline_module","FileSetup",true)
	await frames()
	check(setup.test_button.is_visible_in_tree() and not setup.popup.visible,"actual inline button visible")
	for case in ["valid","old","missing","typed","changed","switched","busy","wrong_runtime","wrong_backend","wrong_probe","old404","valid"]:
		client.mode=case
		client.switched=false
		var before := client.calls
		setup.test_button.pressed.emit()
		await frames()
		var accepted := setup.progress.value==100 and setup.stage_label.text=="Обработка проверена"
		check(accepted==(case=="valid"),"UI result "+case)
		check(client.calls==before+1 and not setup.operation.busy() and setup.setup_pid==0,"one terminal probe "+case)
	check(not setup.popup.visible,"no secondary popup")
	main.queue_free()
	await frames()
	print("RESULT %d/%d" % [total-failed,total])
	quit(0 if failed==0 else 1)
