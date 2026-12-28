extends SceneTree
class Fixture extends AuroraApiGatewayManager:
	func _ready() -> void: pass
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
	var ports:=OS.get_environment("TQ_TEST_LOOPBACK_PORTS").split(",")
	if ports.size()!=4: quit(90);return
	gw.port=int(ports[0])
	await gw.refresh_status()
	check(gw.online and gw.last_status.get("agent_online")==true,"actual valid health")
	gw.set_port(int(ports[1]))
	await gw.refresh_status()
	check(not gw.online,"actual malformed boolean")
	gw.set_port(int(ports[2]))
	await gw.refresh_status()
	check(not gw.online,"actual redirect not followed")
	gw.set_port(int(ports[3]))
	await gw.refresh_status()
	check(not gw.online,"actual body budget")
	gw.queue_free()
	await process_frame
	print("RESULT %d/%d"%[count-fails,count])
	quit(0 if fails==0 else 1)
