extends SceneTree
class ProbeClient extends FileIntelligenceClient:
	var held := false
	var calls := 0
	var reply := {"ok":true,"removed":2}
	func _ready() -> void: pass
	func _desktop_service_supported() -> bool: return true
	func _request(path:String,_method:HTTPClient.Method,_payload:Dictionary,_timeout:float,_track_analysis:=false,_allow_launch:=true) -> Dictionary:
		if path != "/cache/clear": return {"ok":false}
		calls += 1
		while held: await get_tree().process_frame
		return reply.duplicate()
class CachePanel extends AuroraSettingsOverlay:
	func _file_cache_supported() -> bool: return true
	func _desktop_features() -> bool: return true
var n:=0
var failed:=0
func _initialize() -> void: run.call_deferred()
func check(ok:bool,label:String) -> void:
	n+=1
	if not ok: failed+=1
	print(("PASS " if ok else "FAIL ")+label)
func frames(count:=12) -> void:
	for i in count:await process_frame
func run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var attachments := main.get("attachments") as AttachmentManager
	attachments.intelligence.free()
	var client := ProbeClient.new()
	attachments.intelligence=client
	var old := main.get_node("SettingsOverlay")
	main.remove_child(old)
	old.free()
	var panel := CachePanel.new()
	panel.name="SettingsOverlay"
	main.add_child(panel)
	root.add_child(main)
	await frames()
	panel.show_settings("files")
	await frames()
	var button := panel.popup.find_child("SettingsFileCacheClear",true,false) as Button
	var label := panel.popup.find_child("SettingsFileCacheResult",true,false) as Label
	var confirm: ConfirmationDialog
	for child in panel.popup.get_children():
		if child is ConfirmationDialog and child.title=="Очистить кэш разбора файлов?": confirm=child
	check(button!=null and label!=null and confirm!=null and not button.disabled,"visible actions and confirm")
	if button==null or label==null or confirm==null:
		quit(91)
		return
	button.pressed.emit()
	await frames()
	check(confirm.visible and client.calls==0,"opening confirmation no deletion")
	confirm.canceled.emit()
	confirm.hide()
	await frames()
	check(client.calls==0,"cancel no deletion")
	var health_before := panel.file_status.text
	button.pressed.emit()
	client.held=true
	confirm.confirmed.emit()
	confirm.hide()
	await frames()
	check(client.calls==1 and client.is_processing_busy() and button.disabled and label.text.contains("Очистка"),"pending one request disabled")
	confirm.confirmed.emit()
	await frames()
	check(client.calls==1,"duplicate confirmation blocked")
	var second := await client.clear_cache()
	check(second.get("ok")==false and client.calls==1,"second client clear refused")
	var analysis := await client.analyze_file("user://fixture.txt")
	check(analysis.get("ok")==false and analysis.get("busy")==true,"analysis admission refused during clear")
	var probe := await client.verify_file_module()
	check(probe.get("ok")==false and probe.get("busy")==true,"verify admission refused during clear")
	client.held=false
	await frames()
	check(client.calls==1 and not client.is_processing_busy() and not button.disabled,"clear releases admission")
	check(label.text.contains("Удалено: 2"),"exact count displayed")
	check(panel.file_status.text==health_before,"module status not overwritten by cache")
	var cases := [
		[{"ok":false,"busy":true,"removed":0},"Дождитесь"],
		[{"ok":false,"removed":1,"failed":1},"не полностью"],
		[{"ok":false,"removed":0},"Не удалось"],
		[{"ok":true,"removed":0},"Удалено: 0"],
		[{"ok":true,"removed":0.5},"не подтверждён"],
		[{"ok":true,"removed":"8"},"не подтверждён"],
		[{"ok":"true","removed":0},"Не удалось"],
		[{"ok":true},"не подтверждён"],
		[{"ok":false,"busy":"true","removed":0},"Не удалось"],
		[{"ok":true,"removed":-1},"не подтверждён"],
		[{"ok":true,"removed":2147483648},"не подтверждён"],
	]
	for item in cases:
		client.reply=item[0]
		var before := client.calls
		button.pressed.emit()
		confirm.confirmed.emit()
		confirm.hide()
		await frames()
		check(client.calls==before+1 and label.text.contains(item[1]) and not button.disabled,"receipt "+str(item[0]))
	main.queue_free()
	await frames()
	print("CACHE_UI %d/%d" % [n-failed,n])
	quit(0 if failed==0 else 1)
