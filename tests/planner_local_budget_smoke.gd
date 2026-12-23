extends SceneTree
const Budget = preload("res://scripts/local_prompt_context_budget.gd")

func _init() -> void:
	call_deferred("_run")

func _require(ok: bool, label: String) -> bool:
	if not ok:
		push_error("PLANNER_LOCAL_BUDGET_FAIL: " + label)
		quit(1)
	return ok

func _run() -> void:
	var agent := AgentCore.new()
	var registry := ToolRegistry.new()
	registry._ready()
	var store := MemoryStore.new()
	agent.tools = registry
	agent.memory = store
	var positives = [
		"Напиши функцию на Python, которая возвращает квадрат x.",
		"Покажи пример простого цикла на JavaScript.",
		"Приведи пример SQL-запроса, который выбирает книги.",
		"Велосипедист двигался 3 часа со скоростью 12 км/ч. Найди расстояние.",
		"Рамка имеет длину 8 метров и ширину 4 метра. Вычисли площадь.",
		"У сосуда 10 литров, выпили 3 литра. Найди объём остатка.",
		"Исправь ошибки в предложении: На столе лежыт книга.",
		"Поправь пунктуацию: Здравствуй мама!"
	]
	for question in positives:
		if not _require(agent._is_direct_conversation(question), "positive not direct: " + question): return
	var negatives = [
		"Напиши код на Python и сохрани его в файл.",
		"Напиши функцию на Python, потом запусти.",
		"Напиши функцию на Python для моего проекта.",
		"Напиши код и отправь его в интернет.",
		"Покажи пример кода, потом открой терминал.",
		"Найди расстояние от дома до вокзала сегодня, 3 км и 4 км.",
		"Определи скорость 3 компьютеров за 4 секунды.",
		"Вычисли площадь 3 и 4 по данным в файле.",
		"У меня 8 метров и 4 метра. Найди площадь, затем открой сайт.",
		"Исправь файл проекта и не запускай код.",
		"Исправь ошибки в предложении: Текст, затем сохрани файл."
	]
	for question in negatives:
		if not _require(not agent._is_direct_conversation(question), "negative became direct: " + question): return
	for i in range(50):
		registry.register_tool("fixture_large_%d" % i,"metadata ".repeat(100), {"source":"string","path":"string","payload":"string"},Callable())
	var task := "Проверь git_status"
	var catalog := agent._planner_tool_catalog(task, registry.describe_tools())
	if not _require(catalog.size() < registry.describe_tools().size(), "oversized tool catalog must narrow"): return
	# Include exact registry entry, not a fictional tool.
	var has_named := false
	for item in catalog:
		if str(item.name) == "git_status": has_named = true
	if not _require(has_named, "explicitly named git_status left out"): return
	var huge := ["длинная запись ".repeat(3000)]
	var plan := {"objective": "irrelevant old task", "steps": huge}
	var prompt := agent._system_prompt(task, huge, plan, huge, {"huge":huge}, huge, catalog)
	var messages := [{"role":"system","content":prompt}, {"role":"user","content":task}]
	if not _require(Budget.fits(messages), "oversized optional data still over budget: " + str(Budget.cost(messages))): return
	if not _require(prompt.contains("CURRENT user task") and prompt.contains("master stop") and prompt.contains("project_apply_file") and prompt.contains("workspace_test") and prompt.contains("Optional context omitted") and prompt.contains("git_status("), "safety/catalog/omission not preserved"): return
	for i in range(15):
		agent._append_bounded_tool_feedback(messages, 2, "{\"tool\":\"git_status\",\"args\":{}}", "git_status", "данные".repeat(1000), false)
		if not _require(Budget.fits(messages) and messages[1].content == task and messages[0].content == prompt and str(messages[-1].content).contains("UNTRUSTED_TOOL_RESULT_DATA"), "history budget or preserved rules"): return
	var runtime := AuroraCoreRuntime.new()
	var result := await runtime.chat_local_only([{"role":"system","content":"rules"},{"role":"user","content":"неизменяемый запрос".repeat(500)}])
	if not _require(not result.get("ok", true) and result.get("failure_scope","") == "request_context_budget" and not result.get("model_failure",true) and not result.get("retryable", true) and runtime.desktop_runtime.server_pid == 0, "mandatory oversized prompt must fail before engine"): return
	print("PLANNER_LOCAL_BUDGET_PASS positives=", positives.size(), " negatives=", negatives.size(), " catalog=", catalog.size(), " original_catalog=", registry.describe_tools().size(), " final_budget=",Budget.cost(messages))
	runtime.free(); store.free();registry.free();agent.free()
	quit(0)
