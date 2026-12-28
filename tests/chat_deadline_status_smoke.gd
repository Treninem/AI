extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if not await _test_app():
		quit(1)
		return
	print("CHAT_DEADLINE_STATUS_SMOKE_PASS")
	quit(0)

class FailureAgent extends AgentCore:
	var outcome := ""
	func run_task(_task: String, _conversation_context: Array = [], _execution_guard: Callable = Callable()) -> String:
		return outcome

	func run_task_scoped(_task: String, _conversation_context: Array, _execution_guard: Callable, _stop_check: Callable) -> String:
		return outcome

class TrackingAI extends AIClient:
	var recoveries := 0
	var warmups := 0
	func is_available() -> bool:
		return false
	func retry_core_now() -> void:
		recoveries += 1
	func warmup() -> Dictionary:
		warmups += 1
		return {"ok": false}

class TrackingQueue extends AuroraSpeechQueue:
	var spoken: Array[String] = []
	func enqueue(text: String, _emotion := "neutral", _intensity := 0.5, _options: Dictionary = {}) -> void:
		spoken.append(text)
	func stop() -> void:
		pass

func _test_app() -> bool:
	var scene = load("res://main.tscn").instantiate()
	var tracking_ai := TrackingAI.new()
	var failure_agent := FailureAgent.new()
	scene.ai.free()
	scene.ai = tracking_ai
	scene.agent.free()
	scene.agent = failure_agent
	root.add_child(scene)
	await process_frame
	await process_frame
	var voice = root.get_node("AuroraVoice")
	var previous_queue = voice.speech_queue
	var settings_snapshot: Dictionary = voice.settings.duplicate(true)
	var capture := TrackingQueue.new()
	root.add_child(capture)
	voice.speech_queue = capture
	voice.settings["enabled"] = true
	voice.settings["auto_speak"] = true
	var failures := [
		["Core request deadline: no_progress", "core_request_error", "не успел ответить вовремя", 0],
		["Локальная модель AuroraFox не установлена", "core_unavailable", "недоступен", 0],
		["Локальный Core backend пока не подключён на этой платформе", "core_unavailable", "недоступен", 0],
		["Ответ содержит слово запускается, но не является сбоем запуска", "core_request_error", "Не удалось получить ответ", 0],
		["AuroraFox Core продолжает подготовку в фоне", "core_startup_status", "запускается в фоне", 1],
		["AuroraFox Core не успел подготовиться за 120 секунд", "core_startup_status", "запускается в фоне", 1],
	]
	var result: bool = scene.status.text.contains("недоступен")
	if not result:
		push_error("Missing runtime was advertised as starting in the initial header")
	for item: Array in failures:
		failure_agent.outcome = "Ошибка модели: " + str(item[0])
		scene.input.text = "Обычное сообщение для проверки"
		await scene._submit_current()
		var messages: Array = scene.chats.get_active_chat().get("messages", [])
		var answer: Dictionary = messages.back()
		var prompt: Dictionary = messages[messages.size() - 2]
		if answer.metadata.response_origin != item[1] or not bool(answer.metadata.core_failed) or not str(answer.content).contains(item[2]) or tracking_ai.recoveries != item[3] or not capture.spoken.is_empty() or prompt.content != "Обычное сообщение для проверки" or scene.request_busy:
			push_error("Unexpected behavior for %s: %s" % [item[0], answer])
			result = false
			break
	await process_frame
	if tracking_ai.warmups != 1:
		push_error("Expected one deferred warmup, exclusively for startup")
		result = false
	# Errors stay silent with automatic speech enabled. A successful typed
	# reply instead respects the user's automatic speech setting.
	var origin_chat_id: String = scene.chats.active_chat_id
	var platform_supports_speech: bool = OS.get_name() in ["Windows", "Android"]
	if voice._supports_explicit_voice() != platform_supports_speech:
		push_error("Unexpected voice capability for platform")
		result = false
	for auto_speak: bool in [false, true]:
		voice.settings["auto_speak"] = auto_speak
		var text := "Здравствуйте!" if auto_speak else "Привет!"
		var before_count: int = scene.chats.get_active_chat().get("messages", []).size()
		scene.input.text = text
		await scene._submit_current()
		var messages: Array = scene.chats.get_active_chat().get("messages", [])
		var expected_speech: Array[String] = []
		if auto_speak and platform_supports_speech:
			expected_speech.append("Привет, чем могу помочь?")
		if messages.size() != before_count + 2 or scene.chats.active_chat_id != origin_chat_id or scene.request_busy:
			push_error("Typed greeting did not complete in its originating chat")
			result = false
			break
		var greeting: Dictionary = messages.back()
		var prompt: Dictionary = messages[messages.size() - 2]
		if greeting.role != "assistant" or greeting.content != "Привет, чем могу помочь?" or greeting.metadata.response_origin != "deterministic_ui_greeting" or bool(greeting.metadata.core_failed) or prompt.role != "user" or prompt.content != text:
			push_error("Typed greeting lost its origin, prompt or content")
			result = false
		if capture.spoken != expected_speech:
			push_error("Typed greeting ignored automatic speech: auto=%s actual=%s expected=%s" % [auto_speak, capture.spoken, expected_speech])
			result = false
		if not scene.status.text.contains("недоступен"):
			push_error("Deterministic greeting incorrectly marked unavailable Core as ready")
			result = false
		print("CHAT_GREETING_AUTO_SPEECH_CHECK auto=", auto_speak, " supported=", voice._supports_explicit_voice(), " queued=", capture.spoken.size())
	voice.speech_queue = previous_queue
	voice.settings = settings_snapshot
	capture.free()
	await create_timer(0.35).timeout
	scene.free()
	await process_frame
	return result
