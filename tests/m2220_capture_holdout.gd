extends SceneTree
class FixtureBridge extends AuroraVoiceBridge:
	var scenarios: Array[String] = []
	var commands: Array[Dictionary] = []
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
	func send_command(_command:String, data:Dictionary={}) -> void:
		commands.append(data.duplicate(true))
		var scenario: String = scenarios.pop_front() if not scenarios.is_empty() else "good"
		_deliver_later(scenario,data.duplicate(true))
	func _deliver_later(scenario:String,data:Dictionary)->void:
		await get_tree().process_frame
		var r := {"event":"mode_result","request_id":data.request_id,"session_id":data.session_id,"mode":data.mode,"ok":true}
		match scenario:
			"unrelated_object":
				var a:=r.duplicate(true);a.request_id={"old":true}
				_handle_packet(JSON.stringify(a))
			"bad_bool_string":
				r.ok="true"
			"conflict_array":
				var a:=r.duplicate(true);a.ok=[true]
				_handle_packet(JSON.stringify(a))
			"reconnect_after_ack":
				_handle_packet(JSON.stringify(r))
				connected=true;_sidecar_requested=true
				_process(0.0)
				_handle_packet('{"event":"backend_ready","capture_protocol":1}')
				_handle_packet(JSON.stringify(r))
				return
			"old_receipt":
				var a:=r.duplicate(true);a.request_id=commands[0].request_id
				_handle_packet(JSON.stringify(a))
			"false":
				r.ok=false
		_handle_packet(JSON.stringify(r))
var n:=0
var ok:=0
func _initialize()->void:
	call_deferred("_run")
func ck(label:String,value:bool)->void:
	n+=1;ok+=int(value);print(label,"=","PASS" if value else "FAIL")
func fresh()->FixtureBridge:
	var b:=FixtureBridge.new(); root.add_child(b);return b
func dispose(b:FixtureBridge)->void:
	b.android_runtime.free();b.free()
func _run()->void:
	var b:=fresh()
	for val in [true,"1",{},[],2,0,null]:
		b._handle_packet(JSON.stringify({"event":"backend_ready","capture_protocol":val}))
		ck("protocol_reject_"+str(val),not b._capture_protocol_ready)
	b._handle_packet('{"event":"backend_ready","capture_protocol":1}')
	ck("protocol_one",b._capture_protocol_ready)
	b.scenarios=["unrelated_object","old_receipt"]
	ck("unrelated_object_request",await b.start_capture())
	ck("previous_command_receipt_ignored",await b.stop_capture() and b.capture_available_for_new_session())
	dispose(b)
	b=fresh();b.scenarios=["good","reconnect_after_ack","good"]
	ck("delayed_start",await b.start_capture())
	ck("reconnected_same_batch_old_stop_rejected",not await b.stop_capture() and not b.capture_available_for_new_session())
	ck("new_start_blocked",not await b.start_capture() and b.commands.size()==2)
	ck("explicit_stop_retry",await b.stop_capture() and b.capture_available_for_new_session() and b.commands.size()==3 and b.commands[1].session_id==b.commands[2].session_id and b.commands[1].request_id!=b.commands[2].request_id)
	dispose(b)
	for scenario in ["bad_bool_string","conflict_array","false"]:
		b=fresh();b.scenarios=[scenario,"good"]
		ck("bad_start_safe_cleanup_"+scenario,not await b.start_capture() and b.capture_available_for_new_session() and b.commands.size()==2)
		dispose(b)
	b=fresh();b.scenarios=["good","bad_bool_string","good"]
	ck("start_before_malformed_stop",await b.start_capture())
	ck("malformed_stop_uncertain",not await b.stop_capture() and b._capture_uncertain)
	ck("matching_stop_recovers",await b.stop_capture() and b.capture_available_for_new_session())
	dispose(b)
	print("M2220_HOLDOUT=",ok,"/",n)
	quit(0 if n==ok else 1)
