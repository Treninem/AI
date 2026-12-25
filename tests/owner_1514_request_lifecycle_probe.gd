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
	if not _safe_cancel(result):
		push_error("Destroyed consent owner did not safely cancel")
		quit(1)
		return
	request.queue_free()
	owner.queue_free()
	await process_frame
	for mode in ["free_request", "free_owner", "queue_owner", "detach_owner"]:
		var o := Node.new()
		root.add_child(o)
		var req := HTTPRequest.new()
		o.add_child(req)
		var marker := {"result": {}}
		_wait_without_dispatch(req, o, marker)
		await process_frame
		match mode:
			"free_request": req.free()
			"free_owner": o.free()
			"queue_owner": o.queue_free()
			"detach_owner": root.remove_child(o)
		var deadline := Time.get_ticks_msec() + 1000
		while marker.result.is_empty() and Time.get_ticks_msec() < deadline:
			await process_frame
		if not _safe_cancel(marker.result):
			push_error("Owner/request disappearance did not safely cancel: " + mode)
			quit(1)
			return
		print("TRENVOQ_REQUEST_OWNER_LOSS_OK ", mode)
		if is_instance_valid(o): o.free()
		await process_frame
	print("TRENVOQ_REQUEST_LIFECYCLE_OK")
	quit(0)
func _safe_cancel(result: Dictionary) -> bool:
	return result.get("cancelled",false) and not result.get("termination_confirmed",true) and result.get("uncertain_external_state",false) and not result.get("retryable",true)
func _wait_without_dispatch(request: HTTPRequest, owner: Node, marker: Dictionary) -> void:
	marker.result = await ComputerRequestGuard.wait(request,owner,func(): return true,"","",{})
