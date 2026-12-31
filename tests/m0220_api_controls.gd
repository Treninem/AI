extends SceneTree

class FixtureGateway extends AuroraApiGatewayManager:
	var starts := 0
	var urls: Array[String] = []
	var delivered: Dictionary = {}
	func _ready() -> void: pass
	func start_gateway() -> Dictionary:
		starts += 1
		return {"ok": true}
	func _request_health(url: String) -> Array:
		var id := urls.size()
		urls.append(url)
		while not delivered.has(id):
			await get_tree().process_frame
		var response: Array = delivered[id]
		delivered.erase(id)
		return response
	func list_keys() -> Dictionary: return {"ok": false}

class FixtureOverlay extends AuroraApiSettingsOverlay:
	func _ready() -> void: pass

var gw: FixtureGateway
var overlay: FixtureOverlay
var count := 0
var failed := 0
func _init() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	count += 1
	if not ok: failed += 1
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(5): await process_frame
func deliver(i: int, payload: Dictionary, result: int = HTTPRequest.RESULT_SUCCESS, code: int = 200) -> void:
	gw.delivered[i] = [OK, [result, code, PackedStringArray(), JSON.stringify(payload).to_utf8_buffer()]]
	await settle()
func start_manual() -> int:
	var id := gw.urls.size()
	gw.refresh_status()
	return id
func start_auto() -> int:
	var id := gw.urls.size()
	gw._poll()
	return id
func good(agent: bool, tag: String = "") -> Dictionary:
	return {"ok":true,"service":"AuroraFox API","agent_online":agent,"local_core":{"ok":agent,"runtime":"aurorafox-local-core"},"fixture_tag":tag}
func run() -> void:
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280,900)
	gw = FixtureGateway.new()
	overlay = FixtureOverlay.new()
	root.add_child(gw)
	root.add_child(overlay)
	overlay.manager = gw
	overlay._build_popup()
	gw.status_changed.connect(overlay._on_status_changed)
	overlay._refresh()
	overlay.popup.show()
	await settle()
	var refresh := overlay.popup.find_child("ApiStatusRefresh", true, false) as Button
	check(refresh != null and not refresh.disabled and refresh.tooltip_text == "Проверить состояние API", "explicit refresh control accessible")
	var i := gw.urls.size()
	if refresh != null:
		refresh.pressed.emit()
		await settle()
		if gw.urls.size()>i:
			await deliver(i,good(true,"off"))
	check(gw.starts==0 and not gw.enabled and gw.online and overlay.status_label.text.contains("Автозапуск выключен"),"disabled service checked without toggling or starting")
	gw.online=false
	gw.last_status={"ok":false,"status":"unchecked"}
	overlay._refresh()
	overlay._on_enabled_toggled(true)
	check(gw.enabled and overlay.status_label.text.contains("Автозапуск включён"),"toggle label reflects current state immediately")
	var prev := gw.starts
	overlay._on_enabled_toggled(true)
	check(gw.starts==prev,"same-value enable does not relaunch")
	await settle()
	i=gw.urls.size()-1
	await deliver(i,{"ok":true,"service":"unrelated"})
	check(gw.starts==prev and not gw.online,"responding unknown endpoint not restarted")
	i=start_auto()
	await deliver(i,{},HTTPRequest.RESULT_TIMEOUT,0)
	check(gw.starts==prev,"timed out response is not proof of absent server")
	i=start_auto()
	gw.last_status={} # force a distinct real status signal before listener test
	var changed := func(_on:bool,_details:Dictionary): gw.set_port(8771)
	gw.status_changed.connect(changed,CONNECT_ONE_SHOT)
	await deliver(i,{},HTTPRequest.RESULT_CANT_CONNECT,0)
	check(gw.starts==prev and gw.port==8771,"synchronous status listener invalidates restart")
	await settle()
	i=gw.urls.size()-1
	await deliver(i,{},HTTPRequest.RESULT_CANT_CONNECT,0)
	check(gw.starts==prev+1,"confirmed connect failure still retries when opted in")
	prev=gw.starts
	i=start_auto()
	overlay._on_enabled_toggled(false)
	await deliver(i,{},HTTPRequest.RESULT_CANT_CONNECT,0)
	check(gw.starts==prev and not gw.enabled and overlay.status_label.text.contains("Автозапуск выключен"),"disable during connection failure never restarts")
	overlay.queue_free()
	gw.queue_free()
	await settle()
	print("QA_API_STATUS=%d FAILED=%d" % [count,failed])
	quit(0 if failed==0 else 1)
