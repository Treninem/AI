class_name AuroraSpeechQueue
extends Node

signal speech_started(item: Dictionary)
signal speech_finished(item: Dictionary)
signal speech_amplitude(value: float)
signal queue_empty
signal speech_error(message: String)

const MAX_SPEECH_CHUNK_CHARS := 220
const MIN_NATURAL_SPLIT_CHARS := 96

var bridge: AuroraVoiceBridge
var player := AudioStreamPlayer.new()
var items: Array = []
var running := false
var paused := false
var ducked := false
var generation := 0
var current_item: Dictionary = {}
var _amplitude: Array = []
var _amp_index := 0
var _amp_timer := 0.0
var _next_id := 1
# A stop invalidates playback, not an already submitted backend synthesis.
var _synthesis_inflight := false
var volume := 0.86

func _ready() -> void:
	add_child(player)
	player.finished.connect(_on_player_finished)
	set_process(true)

func setup(p_bridge: AuroraVoiceBridge) -> void:
	bridge = p_bridge

func enqueue(text: String, emotion := "neutral", intensity := 0.5, options: Dictionary = {}) -> void:
	for chunk in _split_sentences(text):
		items.append({
			"id": _next_id,
			"text": chunk,
			"emotion": emotion,
			"intensity": intensity,
			"options": options.duplicate(true),
			"prepared": false,
			"preparing": false,
			"result": {}
		})
		_next_id += 1
	if not running: _pump()

func play() -> void:
	paused = false
	player.stream_paused = false
	if not running and not items.is_empty(): _pump()

func pause() -> void:
	paused = true
	player.stream_paused = true

func resume() -> void:
	play()

func stop() -> void:
	generation += 1
	items.clear()
	player.stop()
	player.stream = null
	paused = false
	player.stream_paused = false
	player.pitch_scale = 1.0
	ducked = false
	_apply_effective_volume()
	_amplitude = []
	_amp_index = 0
	_amp_timer = 0.0
	running = false
	current_item = {}
	bridge.set_tts_state(false)
	speech_amplitude.emit(0.0)

func clear() -> void:
	items.clear()

func interrupt() -> void:
	stop()

func set_volume(value: float) -> void:
	volume = clampf(value, 0.0, 1.0)
	_apply_effective_volume()

func set_ducked(value: bool) -> void:
	ducked = value
	_apply_effective_volume()

func _apply_effective_volume() -> void:
	var effective := volume * (0.18 if ducked else 1.0)
	player.volume_linear = effective # Zero is mute; no artificial audible gain floor.

func is_busy_for_setup() -> bool:
	return running or _synthesis_inflight or not items.is_empty()

func is_speaking() -> bool:
	return running and player.playing

func _pump() -> void:
	if running: return
	if paused or items.is_empty():
		if items.is_empty(): queue_empty.emit()
		return
	running = true
	var my_generation := generation
	current_item = items.pop_front()
	while bool(current_item.get("preparing", false)) and my_generation == generation:
		await get_tree().process_frame
	if my_generation != generation: return
	var result: Dictionary = current_item.get("result", {})
	if not bool(current_item.get("prepared", false)):
		result = await _synthesize_item(current_item, my_generation)
	if my_generation != generation: return
	if not (result.get("ok") is bool and result.ok):
		_fail_current(str(result.get("error", "Не удалось озвучить ответ.")))
		return
	# A pause while preparing must not become an audible start when the reply arrives.
	while paused and my_generation == generation:
		await get_tree().process_frame
	if my_generation != generation: return
	var path := str(result.get("path", ""))
	var stream := AudioStreamWAV.load_from_file(path)
	if stream == null:
		_fail_current("Не удалось открыть синтезированный WAV.")
		return
	current_item["meta"] = result
	_amplitude = result.get("amplitude", [])
	_amp_index = 0
	_amp_timer = 0.0
	player.stream = stream
	player.pitch_scale = _playback_pitch(result, current_item.get("options", {}))
	ducked = false
	_apply_effective_volume()
	bridge.set_tts_state(true, str(current_item.get("text", "")))
	player.play()
	speech_started.emit(current_item)
	_prefetch_next(my_generation)

func _playback_pitch(_result: Dictionary, _options: Dictionary) -> float:
	# Tempo/prosody is already applied by the synthesis backend. Godot pitch_scale
	# also retimes playback, so changing it here would make Android speech robotic.
	return 1.0

func _fail_current(message: String) -> void:
	stop()
	speech_error.emit(message)
	if not running and items.is_empty():
		queue_empty.emit()

func _synthesize_item(item: Dictionary, my_generation: int) -> Dictionary:
	while _synthesis_inflight and my_generation == generation:
		await get_tree().process_frame
	if my_generation != generation:
		return {}
	_synthesis_inflight = true
	var result := await bridge.synthesize(str(item.text), str(item.emotion), float(item.intensity), item.options)
	_synthesis_inflight = false
	return result

func _prefetch_next(my_generation: int) -> void:
	if items.is_empty() or my_generation != generation: return
	var next: Dictionary = items[0]
	if bool(next.get("prepared", false)) or bool(next.get("preparing", false)): return
	next["preparing"] = true
	var result := await _synthesize_item(next, my_generation)
	if my_generation != generation: return
	next["result"] = result
	next["prepared"] = true # There is a terminal result, even if it failed; never replay a POST.
	next["preparing"] = false

func _on_player_finished() -> void:
	if not running or current_item.is_empty() or not current_item.has("meta"): return
	var finished := current_item
	bridge.set_tts_state(false, str(finished.get("text", "")))
	speech_amplitude.emit(0.0)
	player.stream = null
	player.pitch_scale = 1.0
	ducked = false
	_apply_effective_volume()
	_amplitude = []
	current_item = {}
	running = false
	speech_finished.emit(finished)
	_pump()

func _process(delta: float) -> void:
	if not is_speaking() or _amplitude.is_empty(): return
	_amp_timer += delta
	var duration := float(current_item.get("meta", {}).get("duration", 1.0))
	var step := duration / maxf(float(_amplitude.size()), 1.0)
	while _amp_timer >= step and _amp_index < _amplitude.size():
		_amp_timer -= step
		speech_amplitude.emit(float(_amplitude[_amp_index]))
		_amp_index += 1

func _natural_prefix(buffer: String, out: Array) -> String:
	var chunk_budget := OwnerResourcePolicy.value("speech_chunk_chars")
	if chunk_budget == 0 or buffer.length() < chunk_budget:
		return buffer
	var window := buffer.substr(0, mini(buffer.length(), chunk_budget + 1))
	var natural_min := mini(OwnerResourcePolicy.value("speech_natural_min_chars"), chunk_budget)
	var cut := -1
	for marker in [", ", "; ", ": ", " — ", " – "]:
		var found := window.rfind(marker)
		if found >= natural_min:
			# Keep punctuation/dash in the spoken chunk and leave whitespace outside it.
			cut = maxi(cut, found + marker.length() - 1)
	if cut < natural_min:
		cut = window.rfind(" ")
	if cut < natural_min:
		cut = chunk_budget
	var part := buffer.substr(0, cut).strip_edges()
	if not part.is_empty():
		if part[-1] not in [",", ";", ":", "—", "–", ".", "!", "?", "…"] and part.length() < chunk_budget:
			part += ","
		out.append(part)
	return buffer.substr(cut).strip_edges()

func _split_sentences(text: String) -> Array:
	var chunk_budget := OwnerResourcePolicy.value("speech_chunk_chars")
	var sentence_min := OwnerResourcePolicy.value("speech_sentence_min_chars")
	var clean := text.strip_edges()
	if clean.is_empty(): return []
	var out: Array = []
	var buf := ""
	var in_code := false
	var i := 0
	while i < clean.length():
		if i + 2 < clean.length() and clean.substr(i, 3) == "```":
			in_code = not in_code
			buf += "```"
			while chunk_budget > 0 and buf.length() >= chunk_budget:
				buf = _natural_prefix(buf, out)
			i += 3
			continue
		var c := clean[i]
		buf += c
		if not in_code and c in [".", "!", "?", "…"] and buf.length() >= sentence_min:
			out.append(buf.strip_edges())
			buf = ""
		while chunk_budget > 0 and buf.length() >= chunk_budget:
			buf = _natural_prefix(buf, out)
		i += 1
	if not buf.strip_edges().is_empty(): out.append(buf.strip_edges())
	return out
