extends SceneTree
class LocalBridge extends AuroraVoiceBridge:
	func _ready() -> void:
		set_process(false)
		_sidecar_ready = true
	func _supports_windows_sidecar() -> bool:
		return true
	func _ensure_sidecar_ready() -> bool:
		return true
	func set_tts_state(_playing: bool, _spoken_text := "") -> void:
		pass
var b: LocalBridge
var q: AuroraSpeechQueue
var starts: Array[String] = []
var finishes: Array[String] = []
var errors: Array[String] = []
var total := 0
var passed := 0
func _initialize() -> void:
	call_deferred("_run")
func check(label: String, condition: bool) -> void:
	total += 1
	passed += int(condition)
	print(label,"=","PASS" if condition else "FAIL")
func wait_idle() -> bool:
	var start := Time.get_ticks_msec()
	while q.running and Time.get_ticks_msec()-start < 5000:
		await process_frame
	return not q.running
func _run() -> void:
	b = LocalBridge.new()
	root.add_child(b)
	q = AuroraSpeechQueue.new()
	root.add_child(q)
	q.setup(b)
	q.speech_started.connect(func(item): starts.append(str(item.text)))
	q.speech_finished.connect(func(item): finishes.append(str(item.text)))
	q.speech_error.connect(func(message): errors.append(message))
	q.pause()
	q.enqueue("Первая")
	q.enqueue("Ошибка")
	q.play()
	check("settled",await wait_idle())
	check("only_first_played", starts==["Первая"] and finishes==["Первая"])
	check("uncertain_visible",errors.size()==1 and errors[0].contains("не подтверждён"))
	check("queue_has_stopped",q.items.is_empty() and not q.running)
	q.enqueue("Ошибка")
	check("retry_settled",await wait_idle())
	check("explicit_retry_played",starts==["Первая","Ошибка"] and finishes==["Первая","Ошибка"])
	check("one_error_only",errors.size()==1)
	q.stop()
	q.free()
	b.android_runtime.free()
	b.free()
	print("M2150_HTTP=",passed,"/",total)
	quit(0 if passed==total else 1)
