extends SceneTree
class ConsentFixture extends Node:
	func permitted()->bool: return true
func _initialize()->void:_run.call_deferred()
func _run()->void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var owner:=Node.new()
	root.add_child(owner)
	var request:=HTTPRequest.new()
	owner.add_child(request)
	var fixture:=ConsentFixture.new()
	root.add_child(fixture)
	var allowed:=Callable(fixture,"permitted")
	fixture.free()
	var result:=await ComputerRequestGuard.wait(request,owner,allowed,"","",{})
	if not result.get("cancelled",false) or result.get("termination_confirmed",true) or not result.get("uncertain_external_state",false):
		push_error("Destroyed consent owner did not safely cancel")
		quit(1)
		return
	request.queue_free()
	owner.queue_free()
	await process_frame
	print("TRENVOQ_REQUEST_LIFECYCLE_OK")
	quit(0)
