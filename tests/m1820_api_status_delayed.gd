extends SceneTree
class Fixture extends AuroraApiGatewayManager:
	signal response(details:Dictionary)
	var calls:Array[String]=[]
	var starts:=0
	var inflight:=0
	var max_inflight:=0
	func _ready() -> void: pass
	func start_gateway() -> Dictionary:
		starts+=1
		return {"ok":false}
	func _request_health(endpoint:String) -> Array:
		calls.append(endpoint)
		inflight+=1
		max_inflight=maxi(max_inflight,inflight)
		var result:Dictionary=await response
		inflight-=1
		if result.get("refused",false):
			return [OK,[HTTPRequest.RESULT_CANT_CONNECT,0,PackedStringArray(),PackedByteArray()]]
		var body := {"service":"AuroraFox API","local_core":{"ok":result.get("agent_online",false)}}
		body.merge(result,true)
		return [OK,[HTTPRequest.RESULT_SUCCESS,200,PackedStringArray(),JSON.stringify(body).to_utf8_buffer()]]
var fails:=0
var count:=0
func _init() -> void: run.call_deferred()
func check(ok:bool, name_:String) -> void:
	count+=1
	print(("PASS " if ok else "FAIL ")+name_)
	if not ok: fails+=1
func settle() -> void:
	for i in range(5): await process_frame
func run() -> void:
	var gw:=Fixture.new()
	root.add_child(gw)
	var ov=load("res://api/settings_overlay.gd").new()
	ov.manager=gw
	ov.status_label=Label.new()
	gw.status_changed.connect(ov._on_status_changed)
	gw.set_enabled(true)
	await settle()
	check(gw.calls.size()==1 and gw.starts==0,"enable probes before launch")
	check(ov.status_label.text.contains("Проверка"),"pending display")
	gw.refresh_status()
	gw.refresh_status()
	check(gw.calls.size()==1 and gw.max_inflight==1,"overlap single flight")
	gw.set_port(8890)
	await settle()
	check(gw.calls.size()==1 and not gw.online,"port change invalidates pending")
	gw.response.emit({"ok":true,"agent_online":true})
	await settle()
	check(not gw.online and gw.calls.size()==2 and gw.calls.back().ends_with(":8890"),"stale response ignored new endpoint probed")
	check(not ov.status_label.text.contains("Служба API отвечает"),"no false green")
	check(gw.starts==0,"stale reply did not launch")
	gw.response.emit({"ok":true,"agent_online":true})
	await settle()
	check(gw.online and ow_ok(ov.status_label.text),"new response service ready not inference")
	gw.refresh_status()
	await settle()
	check(gw.calls.size()==3 and gw.online,"same endpoint refresh retains last status")
	gw.set_enabled(false)
	gw.response.emit({"ok":false})
	await settle()
	check(not gw.online and gw.starts==0 and gw.calls.size()==3,"disabled during probe never restarts")
	check(ov.status_label.text.contains("Автозапуск выключен") and not ov.status_label.text.contains("API выключен"),"autostart distinct from service stop")
	gw.refresh_status()
	await settle()
	gw.response.emit({"ok":true,"agent_online":false})
	await settle()
	check(gw.online and gw.starts==0 and ov.status_label.text.contains("связь с приложением не подтверждена"),"disabled autostart can observe independently running service")
	gw.set_enabled(true)
	await settle()
	gw.response.emit({"ok":"true","agent_online":true})
	await settle()
	check(not gw.online and gw.starts==0,"malformed response is not proof of absent service")
	gw._poll()
	await settle()
	gw.response.emit({"refused":true})
	await settle()
	check(not gw.online and gw.starts==1,"confirmed connection refusal with autostart permits retry")
	check(gw.max_inflight==1,"one probe maximum")
	ov.status_label.free();ov.free();gw.free()
	print("RESULT %d/%d"%[count-fails,count])
	quit(0 if fails==0 else 1)
func ow_ok(s:String)->bool:
	return s.contains("Служба API отвечает") and s.contains("ответ не проверен")
