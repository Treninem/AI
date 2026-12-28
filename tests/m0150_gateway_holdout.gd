extends SceneTree
class Gateway extends AuroraApiGatewayManager:
	signal response(value:Array)
	var calls:Array[String]=[]
	var starts:=0
	var concurrent:=0
	var max_concurrent:=0
	func _ready()->void: pass
	func start_gateway()->Dictionary:
		starts+=1
		return {"ok":true}
	func _request_health(url:String)->Array:
		calls.append(url)
		concurrent+=1
		max_concurrent=maxi(max_concurrent,concurrent)
		var r:Array=await response
		concurrent-=1
		return r
var g:Gateway
var n:=0
var bad:=0
func _init()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	n+=1
	bad+=int(not ok)
	print(("PASS " if ok else "FAIL ")+label)
func settle()->void:
	for i in range(5): await process_frame
func reply(result:int=HTTPRequest.RESULT_SUCCESS, code:int=200, data:Variant={"ok":true,"service":"AuroraFox API","agent_online":true,"local_core":{"ok":true}})->void:
	g.response.emit([OK,[result,code,PackedStringArray(),JSON.stringify(data).to_utf8_buffer()]])
	await settle()
func run()->void:
	g=Gateway.new()
	root.add_child(g)
	g.enabled=true
	g.refresh_status()
	g.refresh_status()
	await settle()
	check(g.calls.size()==1,"manual coalescing")
	await reply(HTTPRequest.RESULT_CANT_CONNECT,0,{})
	check(g.calls.size()==2 and g.starts==0,"queued manual retry no launch")
	await reply(HTTPRequest.RESULT_CANT_CONNECT,0,{})
	check(g.starts==0 and not g.online,"manual connection refused never launches")
	g._poll()
	await reply(HTTPRequest.RESULT_CANT_CONNECT,0,{})
	check(g.starts==1,"automatic confirmed connection refusal launches")
	g._poll()
	await reply(HTTPRequest.RESULT_TIMEOUT,0,{})
	check(g.starts==1,"timeout not proof of missing server")
	g._poll()
	await reply(HTTPRequest.RESULT_SUCCESS,200,{"ok":true,"service":"wrong","agent_online":true,"local_core":{"ok":true}})
	check(g.starts==1 and not g.online,"wrong service never green or launched")
	g.refresh_status()
	await reply()
	check(g.online,"typed valid health accepted")
	g.refresh_status()
	g.refresh_status()
	g.set_port(8799)
	await settle()
	check(not g.online,"port change invalidates prior status")
	await reply()
	check(not g.online and g.calls.back().ends_with(":8799"),"stale response cannot become green")
	await reply()
	check(g.online and g.starts==1,"current endpoint accepted")
	g._poll()
	g.set_enabled(false)
	await reply(HTTPRequest.RESULT_CANT_CONNECT,0,{})
	check(not g.online and g.starts==1,"disabled cancels pending automatic restart")
	g.refresh_status()
	await reply()
	check(g.online and not g.enabled,"manual read while auto disabled")
	g.enabled=true
	g._poll()
	g.status_changed.connect(func(_ok:bool,_details:Dictionary): g.set_enabled(false),CONNECT_ONE_SHOT)
	await reply(HTTPRequest.RESULT_CANT_CONNECT,0,{})
	check(g.starts==1 and not g.enabled,"synchronous status callback prevents launch")
	check(g.max_concurrent==1,"maximum one in-flight request")
	g.queue_free()
	await settle()
	print("RESULT %d/%d"%[n-bad,n])
	quit(0 if bad==0 else 1)
