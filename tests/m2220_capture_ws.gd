extends SceneTree
class LocalBridge extends AuroraVoiceBridge:
	func _supports_windows_sidecar()->bool:return true
	func _start_backend_if_installed()->void:pass
	func _owned_process_running()->bool:return true
var n:=0
var ok:=0
func _initialize()->void:call_deferred("_run")
func ck(label:String,good:bool)->void:
	n+=1;ok+=int(good);print(label,"=","PASS" if good else "FAIL")
func _run()->void:
	var b:=LocalBridge.new();root.add_child(b)
	ck("real_ws_numeric_start_denied_then_off",not await b.start_capture() and b.capture_available_for_new_session())
	ck("real_ws_valid_start",await b.start_capture() and not b.capture_available_for_new_session())
	ck("real_ws_malformed_stop_uncertain",not await b.stop_capture() and not b.capture_available_for_new_session())
	ck("real_ws_new_start_blocked",not await b.start_capture())
	ck("real_ws_explicit_stop_retry",await b.stop_capture() and b.capture_available_for_new_session())
	ck("real_ws_restart_after_stop",await b.start_capture())
	ck("real_ws_final_stop",await b.stop_capture() and b.capture_available_for_new_session())
	b.queue_free();await process_frame
	print("M2220_WS=",ok,"/",n)
	quit(0 if n==ok else 1)
