extends SceneTree

class FixtureBridge extends AuroraVoiceBridge:
	var calls: Array[String] = []
	var outcomes: Dictionary = {}
	var active := 0
	var max_active := 0
	var tts: Array[bool] = []
	func _ready() -> void:
		set_process(false)
	func synthesize(text: String, _emotion: String, _intensity: float, _options: Dictionary = {}) -> Dictionary:
		var id := calls.size()
		calls.append(text)
		active += 1
		max_active = maxi(max_active, active)
		while not outcomes.has(id):
			await get_tree().process_frame
		var result: Dictionary = outcomes[id]
		active -= 1
		return result
	func set_tts_state(playing: bool, _spoken_text := "") -> void:
		tts.append(playing)

var b: FixtureBridge
var q: AuroraSpeechQueue
var starts: Array[String] = []
var finishes: Array[String] = []
var errors: Array[String] = []
var n := 0
var passed := 0
var wav_path := ""

func _initialize() -> void:
	call_deferred("_run")
func check(label: String, condition: bool) -> void:
	n += 1
	passed += int(condition)
	print(label, "=", "PASS" if condition else "FAIL")
func frames(num := 5) -> void:
	for i in range(num):
		await process_frame
func fixture() -> void:
	b = FixtureBridge.new()
	root.add_child(b)
	q = AuroraSpeechQueue.new()
	root.add_child(q)
	q.setup(b)
	starts.clear()
	finishes.clear()
	errors.clear()
	q.speech_started.connect(func(item): starts.append(str(item.text)))
	q.speech_finished.connect(func(item): finishes.append(str(item.text)))
	q.speech_error.connect(func(message): errors.append(message))
func ok() -> Dictionary:
	return {"ok": true, "path": wav_path, "duration": 30.0, "amplitude": [0.0]}
func fail() -> Dictionary:
	return {"ok": false, "error": "Ответ голосового модуля не подтверждён."}
func complete(id: int, result: Dictionary) -> void:
	b.outcomes[id] = result
	await frames()
func finish() -> void:
	q.player.stop()
	q._on_player_finished()
	await frames()
func cleanup() -> void:
	q.stop()
	for i in range(b.calls.size()):
		if not b.outcomes.has(i):
			b.outcomes[i] = fail()
	await frames()
	q.free()
	b.android_runtime.free() # The inert subclass deliberately never attached it.
	b.free()
func _run() -> void:
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 8000
	var silence := PackedByteArray()
	silence.resize(480000)
	wav.data = silence
	wav_path = ProjectSettings.globalize_path("user://fixture.wav")
	if wav.save_to_wav(wav_path) != OK:
		quit(99)
		return

	# A failed prefetch after a POST must not silently synthesize the same chunk again.
	fixture()
	q.pause()
	q.enqueue("Первая фраза")
	q.enqueue("Вторая фраза")
	q.play()
	await frames()
	check("first_requested", b.calls == ["Первая фраза"])
	await complete(0,ok())
	check("first_started", starts == ["Первая фраза"])
	check("prefetch_requested", b.calls == ["Первая фраза","Вторая фраза"])
	await complete(1,fail())
	check("prefetch_error_not_interrupt_current", errors.is_empty() and q.running)
	await finish()
	check("no_automatic_retry", b.calls.size() == 2)
	check("prefetch_error_once", errors == ["Ответ голосового модуля не подтверждён."])
	check("terminal_after_error", not q.running and q.items.is_empty())
	if b.calls.size() > 2:
		await complete(2,ok())
	check("failed_chunk_never_plays", starts == ["Первая фраза"])
	await cleanup()

	# Pause while preparing must defer the actual start until explicit resume.
	fixture()
	q.enqueue("Подготовка")
	await frames()
	q.pause()
	await complete(0,ok())
	check("pause_during_synthesis_no_start", starts.is_empty() and not q.is_speaking())
	q.resume()
	await frames()
	check("resume_plays_once", starts == ["Подготовка"] and q.running)
	q.pause()
	check("pause_playback", q.player.stream_paused)
	q.stop()
	check("stop_clears_pause", not q.paused and not q.player.stream_paused)
	check("stop_releases_stream", q.player.stream == null and q.current_item.is_empty())
	q.enqueue("Следующая")
	await frames()
	check("new_speech_after_paused_stop", b.calls == ["Подготовка","Следующая"])
	if b.calls.size() > 1:
		await complete(1,ok())
	check("new_speech_plays", starts == ["Подготовка","Следующая"])
	await cleanup()

	# Cancel during pending synthesis: old completion must not speak, and next waits
	# for the previous request to settle rather than loading it concurrently.
	fixture()
	q.enqueue("Старая")
	await frames()
	q.stop()
	q.enqueue("Новая")
	await frames()
	check("only_old_in_flight", b.calls == ["Старая"] and b.active==1)
	await complete(0,ok())
	check("new_after_old_settles", b.calls == ["Старая","Новая"] and b.active==1)
	check("stale_never_plays", starts.is_empty())
	await complete(1,ok())
	check("new_only_plays", starts == ["Новая"])
	check("max_one_inflight", b.max_active==1)
	await finish()
	check("normal_terminal", not q.running and q.current_item.is_empty() and finishes==["Новая"])
	await cleanup()
	print("M2150_QUEUE=",passed,"/",n)
	quit(0 if passed==n else 1)
