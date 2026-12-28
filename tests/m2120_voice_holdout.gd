extends SceneTree
class FixtureBridge extends AuroraVoiceBridge:
	func _ready() -> void:
		set_process(false)
		_sidecar_ready=true
	func _supports_windows_sidecar() -> bool:
		return true
	func _ensure_sidecar_ready() -> bool:
		return _sidecar_ready
var n:=0
var ok:=0
func _initialize()->void:
	call_deferred("_run")
func check(label:String,result:bool)->void:
	n+=1
	ok+=int(result)
	print(label,"=","PASS" if result else "FAIL")
func failed(r:Dictionary)->bool:
	return r.get("ok") is bool and not r.ok
func _run()->void:
	var b:=FixtureBridge.new()
	root.add_child(b)
	var r:=await b.verify_voice_module()
	check("old_module_404",failed(r) and r.get("restart_required")==true)
	r=await b.verify_voice_module()
	check("known_setup_reason",failed(r) and r.get("error")=="Выбранный XTTS не готов.")
	check("fraction_samples",failed(await b.verify_voice_module()))
	check("probe_wrong_engine",failed(await b.verify_voice_module()))
	check("probe_wrong_name",failed(await b.verify_voice_module()))
	check("health_over_limit",failed(await b.health()))
	check("health_bad_json",failed(await b.health()))
	check("health_http_error",failed(await b.health()))
	var t:=await b.transcribe_file("user://fixture.wav")
	check("silence_valid",t.get("ok")==true and t.get("text")=="")
	check("stt_null",failed(await b.transcribe_file("user://fixture.wav")))
	check("say_bad_sample_rate",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_bad_extension",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_bad_point",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_explicit_false",failed(await b.synthesize("synthetic","neutral",0)))
	r=await b._json_request("/devices",HTTPClient.METHOD_GET,{})
	check("empty_devices_valid",r.get("ok")==true and r.get("devices")==[])
	check("device_zero_channels",failed(await b._json_request("/devices",HTTPClient.METHOD_GET,{})))
	check("devices_non_array",failed(await b._json_request("/devices",HTTPClient.METHOD_GET,{})))
	check("cache_wrong_root",failed(await b.clear_cache()))
	check("cache_http_empty",failed(await b.clear_cache()))
	b.android_runtime.free()
	b.queue_free()
	await process_frame
	print("RESULT ",ok,"/",n)
	quit(0 if n==ok else 1)
