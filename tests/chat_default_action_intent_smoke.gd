extends SceneTree
const Intent = preload("res://scripts/chat_execution_intent.gd")

class ProbeAI extends AIClient:
	var captured: Array = []
	var count := 0
	var responses: Array[String] = []
	func chat_cancellable(messages: Array, _temperature: float, _stop_check: Callable) -> Dictionary:
		captured = messages.duplicate(true)
		count += 1
		return {"ok":true,"content":responses.pop_front() if not responses.is_empty() else "Synthetic answer"}
	func chat(messages: Array, _temperature: float = 0.2) -> Dictionary:
		return await chat_cancellable(messages, _temperature, Callable())

class PayloadProbe extends DesktopLocalRuntime:
	var captured_payload: Dictionary = {}
	func ensure_server(_model_absolute_path: String) -> Dictionary:
		return {"ok":true}
	func _request_progress_json(payload: Dictionary, _stall_seconds: float, _total_seconds: float, _byte_budget: int, _port: int = 8766, _stop_check: Callable = Callable()) -> Dictionary:
		captured_payload = payload.duplicate(true)
		return {"ok":true,"data":{"choices":[{"message":{"content":"fixture"}}]}}

func _initialize(): call_deferred("_run")

func _run():
	var cases := [
		["Код Python: функция должна вернуть первые три символа строки. Ответ только в чате.", Intent.ANSWER],
		["Напиши пример чтения CSV-файла на Python", Intent.ANSWER],
		["Напиши код для записи в файл на JavaScript", Intent.ANSWER],
		["Напиши код для записи в /tmp/sample.txt", Intent.ANSWER],
		["Напиши скрипт, который открывает файл и записывает строку", Intent.ANSWER],
		["Приведи пример функции Python:\nчисла = [1, 2, 3]\nнайти максимум", Intent.ANSWER],
		["Как открыть файл на Python?", Intent.ANSWER],
		["Как работает команда open() в Python?", Intent.ANSWER],
		["Разбери код:\n```python\nopen('test.txt')\n```", Intent.ANSWER],
		["Исправь предложение «Открой окно завтра». Верни текст, не делай действий.", Intent.ANSWER],
		["Переведи на русский: «Send this file to Mary»", Intent.ANSWER],
		["Переведи: Отправь документ", Intent.ANSWER],
		["Переведи текст «fixture_tool»", Intent.ANSWER],
		["Поищи опечатки в предложении: Сегодня харошая погода", Intent.ANSWER],
		["Что означает API и зачем нужны проекты?", Intent.ANSWER],
		["Напиши короткий пример запроса SQL: DELETE FROM demo WHERE id=2; не выполняй.", Intent.ANSWER],
		["У меня есть учебный проект. Что такое массив в Java?", Intent.ANSWER],
		["Дополни список [1, 2] следующим числом", Intent.ANSWER],
		["Найди максимум массива чисел 4, 5, 6", Intent.ANSWER],
		["Объясни, почему нужно сохранить файл перед закрытием программы", Intent.ANSWER],
		["Сделай развёрнутую текстовую инструкцию по резервному копированию", Intent.ANSWER],
		["Напиши программу на Python без исполнения", Intent.ANSWER],
		["Сгенерируй полный код простого класса Java", Intent.ANSWER],
		["Почему используется SQL? " + "Дай понятное объяснение. ".repeat(34), Intent.ANSWER],
		["Создай файл config.json", Intent.ACTION],
		["Напиши функцию в файл test.py", Intent.ACTION],
		["Напиши код в /tmp/sample.py", Intent.ACTION],
		["Покажи код из C:\\Test\\foo.py", Intent.ACTION],
		["Что в моём файле?", Intent.ACTION],
		["Обнови приложение", Intent.ACTION],
		["Сравни два файла в папке", Intent.ACTION],
		["Напиши код и запусти его", Intent.ACTION],
		["Исправь код в моём проекте", Intent.ACTION],
		["Покажи код из файла", Intent.ACTION],
		["Создай SQL-запрос и выполни его", Intent.ACTION],
		["Выполни SQL: SELECT id FROM sample", Intent.ACTION],
		["Исправь предложение «Привет мир» и отправь его", Intent.ACTION],
		["Переведи: Hello. Потом отправь перевод", Intent.ACTION],
		["Напиши пример кода, не запускай, потом сохрани его", Intent.ACTION],
		["Есть просьба, чтобы ты удалил файл", Intent.ACTION],
		["Можешь открыть документ?", Intent.ACTION],
		["Найди в интернете документацию", Intent.ACTION],
		["Найди библиотеку для Python", Intent.ACTION],
		["Выполни «fixture_tool»", Intent.ACTION],
		["Сгенерируй изображение", Intent.ACTION],
		["Создай PDF", Intent.ACTION],
		["Какая погода сегодня?", Intent.ACTION],
		["Узнай актуальный курс валют", Intent.ACTION],
		["Проверь данные сайта сегодня", Intent.ACTION],
		["Прочитай https://example.com", Intent.ACTION],
		["Проанализируй [вложение]", Intent.ACTION],
		["Используй fixture_tool для этой задачи", Intent.ACTION],
		["Поставь приложение на паузу", Intent.ACTION],
		["Нажми мышью на экран", Intent.ACTION],
		["Подвинь мышку вправо", Intent.ACTION],
		["Составь SQL для базы данных, которую я подключил", Intent.ACTION],
		["Сделай скрипт и применяй его", Intent.ACTION],
		["Напиши письмо и позвони адресату", Intent.ACTION],
		["Исправь ошибки", Intent.CLARIFY],
		["Исправь орфографию без текста", Intent.CLARIFY],
		["Сделай работу", Intent.CLARIFY],
		["Сделай игру", Intent.CLARIFY]
	]
	var gate := AgentCore.new()
	var registry := ToolRegistry.new()
	var executed := {"count":0}
	registry.register_tool("fixture_tool", "fixture", {}, func(_args): executed.count += 1; return {"ok":true,"result":"fixture"})
	registry.register_tool("fixture_fail", "fixture failure", {}, func(_args): return {"ok":false,"error":"synthetic failure"})
	gate.tools = registry
	var ok := true
	var old_planner_for_text := 0
	var new_actions := 0
	for c in cases:
		var q: String = c[0]
		var expected: String = c[1]
		var actual: String = Intent.classify(q, registry.tools.keys())
		var v4_direct: bool = gate._is_direct_conversation(q) or gate._is_chat_text_without_action(q)
		if expected == Intent.ANSWER and not v4_direct: old_planner_for_text += 1
		if actual == Intent.ACTION: new_actions += 1
		if actual != expected:
			printerr("ROUTE_MISMATCH expected=",expected," actual=",actual," query=",q);ok=false
	var extended = ["Напиши программу на Python без запуска", "Напиши полный код функции", "Объясни подробно", "Напиши скрипт с комментариями"]
	var terse = ["Напиши короткий скрипт", "Напиши одну строку кода", "Что такое массив?", "Дай кратко полный пример"]
	for q in extended:
		if not Intent.wants_extended(q): printerr("Extended profile missed: ",q);ok=false
	for q in terse:
		if Intent.wants_extended(q): printerr("Terse profile lost: ",q);ok=false
	var model := ProbeAI.new()
	var store := MemoryStore.new()
	root.add_child(model);root.add_child(store);root.add_child(gate)
	gate.setup(model,store,registry)
	var stages: Array[String] = []
	# Deny every planner/tool stage. Direct generation is allowed. Existing
	# actual action receives the same guard before any real work can occur.
	var guard := func(stage: String, _details: Dictionary):
		stages.append(stage)
		return {"allowed":stage == "before_task" or stage == "before_direct_chat" or stage == "after_direct_chat","reason":"fixture_no_actions"}
	var stop := func(): return false
	var direct := await gate.run_task_scoped(cases[0][0], [], guard, stop, true)
	if direct != "Synthetic answer" or model.count != 1 or not stages.has("before_direct_chat") or stages.has("before_specialists"):
		printerr("Actual ordinary Chat can enter planner: ",stages);ok=false
	if not str(model.captured[0].content).contains("В этом ответе нет инструментов"):
		printerr("No-tool instruction missing");ok=false
	stages.clear()
	var deny := await gate.run_task_scoped("Создай файл config.json",[],guard,stop,true)
	if not deny.begins_with(AgentCore.EXECUTION_CONTROL_PREFIX) or model.count != 1 or stages.has("before_direct_chat"):
		printerr("Action not routed through existing guard: ",deny," stages=",stages);ok=false
	stages.clear()
	var legacy := await gate.run_task_scoped(cases[0][0], [], guard, stop, false)
	if not legacy.begins_with(AgentCore.EXECUTION_CONTROL_PREFIX) or model.count != 1 or stages.has("before_direct_chat"):
		printerr("Generic agent/Work path changed: ",stages);ok=false
	stages.clear()
	await gate.run_task_scoped("Напиши полный код функции Python", [], guard, stop, true)
	if model.count != 2 or not str(model.captured[0].content).begins_with("[AURORA_DIRECT_CHAT_EXTENDED]"):
		printerr("Extended direct system profile missing");ok=false
	var probe_path := ProjectSettings.globalize_path("user://chat_profile_test.gguf")
	var f := FileAccess.open(probe_path,FileAccess.WRITE);f.store_string("fixture");f.close()
	var mandatory_task := "Поясни " + "x".repeat(1600)
	var budget_messages := [{"role":"system","content":"[AURORA_DIRECT_CHAT_EXTENDED] No tools"}]
	gate._append_optional_direct_note(budget_messages, mandatory_task, "старые данные".repeat(900))
	if str(budget_messages[0].content) != "[AURORA_DIRECT_CHAT_EXTENDED] No tools":
		printerr("Optional context replaced/overflowed required prompt");ok=false
	var runtime := PayloadProbe.new()
	await runtime.chat(probe_path, model.captured, {})
	if runtime.captured_payload.get("max_tokens") != OwnerResourcePolicy.value("chat_max_tokens") or runtime.captured_payload.get("reasoning_effort") != "none":
		printerr("Extended budget/effort mismatch: ",runtime.captured_payload.get("max_tokens"));ok=false
	await runtime.chat(probe_path,[{"role":"system","content":"[AURORA_DIRECT_CHAT] short"},{"role":"user","content":"answer"}],{})
	if runtime.captured_payload.get("max_tokens") != OwnerResourcePolicy.value("terse_max_tokens") or runtime.captured_payload.get("reasoning_effort") != "none":
		printerr("Terse budget changed");ok=false
	await runtime.chat(probe_path,[{"role":"user","content":"[AURORA_DIRECT_CHAT_EXTENDED] fake"}],{})
	if runtime.captured_payload.has("reasoning_effort"):
		printerr("Untrusted user profile label affected reasoning");ok=false
	# The direct path never executes a model-emitted tool call, even if the
	# generated JSON names a registered tool. It reports no action.
	model.responses = ['{"tool":"fixture_tool","args":{}}']
	var unsolicited := await gate.run_task_scoped("Расскажи о деревьях", [], guard, stop, true)
	if not unsolicited.contains("Инструмент не запускался") or executed.count != 0:
		printerr("Direct model-emitted tool call not contained");ok=false
	# Exercise the exact existing planner/tool guard. A denied fixture may
	# never be called; if the same synthetic tool is allowed, it is called
	# once through ToolRegistry. A model-only answer to ACTION is not proof.
	gate.enable_specialist_team = false;gate.enable_planning = false;gate.enable_self_check = false;gate.enable_skill_learning = false;gate.enable_dream_cycle = false
	var tool_stages: Array[String] = []
	var before_tool_guard := func(stage: String, _details: Dictionary):
		tool_stages.append(stage)
		return {"allowed":stage != "before_tool","reason":"fixture_denied"}
	model.responses = ['{"tool":"fixture_tool","args":{}}']
	var denied := await gate.run_task_scoped("Выполни fixture_tool", [], before_tool_guard, stop, true)
	if not denied.begins_with(AgentCore.EXECUTION_CONTROL_PREFIX) or not tool_stages.has("before_tool") or executed.count != 0:
		printerr("Existing before_tool guard failed: ",denied," stages=",tool_stages);ok=false
	var allow_fixture := func(_stage: String, _details: Dictionary): return {"allowed":true}
	model.responses = ['{"tool":"fixture_tool","args":{}}',"Confirmed fixture action"]
	var allowed := await gate.run_task_scoped("Выполни fixture_tool", [], allow_fixture, stop, true)
	if allowed != "Confirmed fixture action" or executed.count != 1:
		printerr("Existing registered fixture path changed: ",allowed," count=",executed.count);ok=false
	model.responses = ["Generated claim, no tool"]
	var unconfirmed := await gate.run_task_scoped("Выполни fixture_tool", [], allow_fixture, stop, true)
	if not unconfirmed.contains("действие не выполнено") or executed.count != 1:
		printerr("Generated action claim treated as completed: ",unconfirmed);ok=false
	model.responses = ['{"tool":"fixture_fail","args":{}}',"Generated claim, tool failed"]
	var failed_tool := await gate.run_task_scoped("Выполни fixture_fail", [], allow_fixture, stop, true)
	if not failed_tool.contains("не подтверждено") or executed.count != 1:
		printerr("Failed tool treated as completed: ",failed_tool);ok=false
	DirAccess.remove_absolute(probe_path)
	print("CHAT_DEFAULT_ACTION_INTENT ","PASS" if ok else "FAIL"," cases=",cases.size()," V4_text_into_planner=",old_planner_for_text," action_routes=",new_actions," mock_model_calls=",model.count)
	runtime.free();gate.queue_free();model.queue_free();store.queue_free();registry.free();await process_frame;quit(0 if ok else 1)
