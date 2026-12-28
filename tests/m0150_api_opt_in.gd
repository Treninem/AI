extends SceneTree
class Gateway extends AuroraApiGatewayManager:
	signal response(value:Array)
	var starts:=0
	var calls:=0
	func _ready()->void: pass
	func start_gateway()->Dictionary:
		starts+=1
		return {"ok":true}
	func _request_health(_url:String)->Array:
		calls+=1
		return await response
var n:=0
var bad:=0
func _init()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	n+=1
	bad+=int(not ok)
	print(("PASS " if ok else "FAIL ")+label)
func settle()->void:
	for i in range(5): await process_frame
func run()->void:
	var g:=Gateway.new()
	root.add_child(g)
	check(not g.enabled,"fresh opt-in false")
	g.set_enabled(true)
	await settle()
	check(g.enabled and g.calls==1 and g.starts==0,"explicit opt-in probes before starting")
	g.response.emit([OK,[HTTPRequest.RESULT_CANT_CONNECT,0,PackedStringArray(),PackedByteArray()]])
	await settle()
	check(g.starts==1,"explicit opt-in plus confirmed refusal starts")
	var restored:=Gateway.new()
	root.add_child(restored)
	restored._load_settings()
	restored.online=true
	restored.set_enabled(true)
	await settle()
	check(restored.enabled and restored.starts==0 and restored.calls==0,"same persisted opt-in no duplicate start")
	var f:=FileAccess.open(AuroraApiGatewayManager.SETTINGS_PATH,FileAccess.WRITE)
	f.store_string('{"enabled":"false"}')
	f.close()
	restored._load_settings()
	check(not restored.enabled,"malformed saved opt-in denied")
	g.queue_free()
	restored.queue_free()
	await settle()
	print("RESULT %d/%d"%[n-bad,n])
	quit(0 if bad==0 else 1)
