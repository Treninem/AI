extends SceneTree
class FixtureBridge extends AuroraVoiceBridge:
	var scenarios: Array[String] = []
	var sent: Array[Dictionary] = []
	var events: Array[String] = []
	func _ready() -> void:
		set_process(false)
		_sidecar_ready=true
		_capture_protocol_ready=true
	func _supports_windows_sidecar() -> bool:
		return true
	func _ensure_sidecar_ready() -> bool:
		return _sidecar_ready
	func _connect_ws() -> void:
		pass
	func _start_backend_if_installed() -> void:
		pass
	func send_command(command:String, data:Dictionary={}) -> void:
		sent.append(data.duplicate(true))
		var scenario: String = scenarios.pop_front() if not scenarios.is_empty() else "good"
		var reply := {"event":"mode_result","request_id":data.request_id,"session_id":data.session_id,"mode":data.mode,"ok":true}
		match scenario:
			"wrong_then_good":
				var wrong := reply.duplicate(true); wrong.request_id="unrelated"; wrong.ok=false
				_handle_packet(JSON.stringify(wrong))
			"false_then_true":
				var bad:=reply.duplicate(true);bad.ok=false
				_handle_packet(JSON.stringify(bad))
			"true_then_false":
				_handle_packet(JSON.stringify(reply))
				reply.ok=false
			"identical":
				_handle_packet(JSON.stringify(reply))
			"bad_shape_then_good":
				var bad:=reply.duplicate(true);bad.ok=1
				_handle_packet(JSON.stringify(bad))
			"wrong_session_then_good":
				var bad:=reply.duplicate(true);bad.session_id="different"
				_handle_packet(JSON.stringify(bad))
			"wrong_mode_then_good":
				var bad:=reply.duplicate(true);bad.mode="wake_word"
				_handle_packet(JSON.stringify(bad))
			"numeric":
				reply.ok=1
			"false":
				reply.ok=false
			"wrong_session":
				reply.session_id="different"
			"wrong_mode":
				reply.mode="continuous" if data.mode=="off" else "off"
			"close_after_ack":
				_handle_packet(JSON.stringify(reply))
				connected=true
				_sidecar_requested=true
				_process(0.0)
				return
		_handle_packet(JSON.stringify(reply))
var checks:=0
var passed:=0
func _initialize()->void:
	call_deferred("_run")
func ck(label:String,good:bool)->void:
	checks+=1;passed+=int(good)
	print(label,"=","PASS" if good else "FAIL")
func fresh()->FixtureBridge:
	var b:=FixtureBridge.new()
	root.add_child(b)
	return b
func dispose(b:FixtureBridge)->void:
	b.android_runtime.free();b.free()
func _run()->void:
	var b:=fresh()
	b.scenarios=["wrong_then_good","identical"]
	ck("normal_start_unrelated_packet",await b.start_capture() and not b.capture_available_for_new_session())
	ck("normal_stop_identical_duplicate",await b.stop_capture() and b.capture_available_for_new_session())
	ck("only_two_commands",b.sent.size()==2)
	dispose(b)
	for scenario in ["false_then_true","true_then_false","bad_shape_then_good","wrong_session_then_good","wrong_mode_then_good","numeric","wrong_session","wrong_mode"]:
		b=fresh();b.scenarios=[scenario,"good"]
		var start:=await b.start_capture()
		ck("start_reject_"+scenario,not start and b._capture_session.is_empty())
		ck("start_cleanup_"+scenario,b.sent.size()==2 and b.sent.back().mode=="off" and b.capture_available_for_new_session())
		dispose(b)
	for scenario in ["false_then_true","true_then_false","bad_shape_then_good","wrong_session_then_good","wrong_mode_then_good","numeric","wrong_session","wrong_mode","close_after_ack"]:
		b=fresh();b.scenarios=["good",scenario]
		await b.start_capture()
		var result:=await b.stop_capture()
		ck("stop_uncertain_"+scenario,not result and b._capture_uncertain and not b.capture_available_for_new_session())
		ck("stop_fenced_"+scenario,b._capture_session.is_empty() and not b._retiring_session.is_empty())
		dispose(b)
	b=fresh();b.scenarios=["close_after_ack"]
	ck("start_drop_after_ack",not await b.start_capture() and not b.capture_available_for_new_session())
	dispose(b)
	print("M2220=",passed,"/",checks)
	quit(0 if passed==checks else 1)
