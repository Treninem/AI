extends SceneTree
class Fixture extends AuroraApiGatewayManager:
	func _ready() -> void: pass
	func start_gateway() -> Dictionary: return {"ok":false}
var fails:=0
var count:=0
func _init() -> void: run.call_deferred()
func check(ok:bool, name_:String) -> void:
	count+=1
	print(("PASS " if ok else "FAIL ")+name_)
	if not ok: fails+=1
func run() -> void:
	var gw:=Fixture.new()
	root.add_child(gw)
	var ov = load("res://api/settings_overlay.gd").new()
	ov.manager=gw
	ov.status_label=Label.new()
	ov.url_label=Label.new()
	ov.port_box=SpinBox.new()
	ov.enabled_toggle=CheckButton.new()
	gw.status_changed.connect(ov._on_status_changed)
	gw._set_online(true, {"ok":true,"agent_online":true})
	check(gw.online, "old service health fixture")
	ov._on_port_changed(8769)
	check(gw.port==8769 and ov.url_label.text=="http://127.0.0.1:8769","port displayed")
	check(not gw.online,"old endpoint online state invalidated")
	check(not ov.status_label.text.contains("Служба API отвечает"),"old endpoint green label invalidated")
	gw.enabled=true
	gw._set_online(true,{"ok":true,"agent_online":true})
	ov._on_enabled_toggled(false)
	check(not gw.enabled,"autostart off")
	check(not ov.status_label.text.contains("локальный ИИ подключён"),"autostart status does not claim old connection")
	ov.status_label.free();ov.url_label.free();ov.port_box.free();ov.enabled_toggle.free()
	ov.free()
	gw.free()
	print("RESULT %d/%d"%[count-fails,count])
	quit(0 if fails==0 else 1)
