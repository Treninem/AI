extends SceneTree
class FixtureBridge extends AuroraVoiceBridge:
	func _ready() -> void:
		set_process(false)
		_sidecar_ready = true
	func _supports_windows_sidecar() -> bool:
		return true
	func _ensure_sidecar_ready() -> bool:
		return _sidecar_ready

var n := 0
var ok := 0
func _initialize() -> void:
	call_deferred("_run")
func check(label: String, condition: bool) -> void:
	n += 1
	ok += int(condition)
	print(label,"=","PASS" if condition else "FAIL")
func failed(result: Dictionary) -> bool:
	return result.get("ok") is bool and result.ok == false
func _run() -> void:
	var b := FixtureBridge.new()
	root.add_child(b)
	var r := await b.health()
	check("health_good",r.get("ok")==true and r.get("backend")=="AuroraVoice")
	check("health_wrong_backend",failed(await b.health()))
	check("health_wrong_type",failed(await b.health()))
	check("health_missing_ok",failed(await b.health()))
	check("health_redirect",failed(await b.health()))
	r=await b.verify_voice_module()
	check("probe_good",r.get("ok")==true and r.get("samples")==321)
	check("probe_zero",failed(await b.verify_voice_module()))
	check("probe_wrong_microphone",failed(await b.verify_voice_module()))
	check("probe_wrong_runtime",failed(await b.verify_voice_module()))
	check("probe_wrong_ok",failed(await b.verify_voice_module()))
	r=await b.synthesize("synthetic","neutral",0)
	check("say_good",r.get("ok")==true and r.get("path")=="/fixture/voice.wav")
	check("say_wrong_type",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_missing_path",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_bad_amplitude",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_negative_duration",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_redirect",failed(await b.synthesize("synthetic","neutral",0)))
	check("say_partial",failed(await b.synthesize("synthetic","neutral",0)))
	r=await b.transcribe_file("user://fixture.wav")
	check("stt_good",r.get("ok")==true and r.get("text")=="тест")
	check("stt_missing_text",failed(await b.transcribe_file("user://fixture.wav")))
	check("stt_numeric_text",failed(await b.transcribe_file("user://fixture.wav")))
	check("phrase_valid",await b.get_phrase("greeting")=="привет")
	check("phrase_wrong_type",await b.get_phrase("greeting")=="")
	check("cache_good",(await b.clear_cache()).get("ok")==true)
	check("cache_string",failed(await b.clear_cache()))
	check("cache_redirect",failed(await b.clear_cache()))
	r=await b.clear_cache()
	check("cache_raw_error",failed(r) and not str(r.get("error","")).contains("SECRET_FIXTURE_PATH"))
	r=await b._json_request("/devices",HTTPClient.METHOD_GET,{})
	check("devices_good",r.get("ok")==true and r.get("devices").size()==1)
	check("devices_bad",failed(await b._json_request("/devices",HTTPClient.METHOD_GET,{})))
	b._sidecar_ready=false
	check("standby_no_wire",(await b.health()).get("standby")==true)
	b.android_runtime.free()
	b.queue_free()
	await process_frame
	print("RESULT ",ok,"/",n)
	quit(0 if n==ok else 1)
