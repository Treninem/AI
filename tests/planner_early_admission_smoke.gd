extends SceneTree

const Budget = preload("res://scripts/local_prompt_context_budget.gd")

class ProbeAI extends AIClient:
	var calls := 0
	func chat(_messages: Array, _temperature: float = 0.2) -> Dictionary:
		calls += 1
		return {"ok": true, "content": "Fixture response"}
	func chat_cancellable(_messages: Array, _temperature: float, _stop_check: Callable) -> Dictionary:
		calls += 1
		return {"ok": true, "content": "Fixture response"}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var model := ProbeAI.new()
	var memory := MemoryStore.new()
	var tools := ToolRegistry.new()
	var agent := AgentCore.new()
	for node in [model, memory, tools, agent]:
		root.add_child(node)
	agent.setup(model, memory, tools)
	tools.tools.clear()
	agent.enable_specialist_team = false
	agent.enable_self_check = false
	agent.enable_skill_learning = false
	agent.enable_dream_cycle = false
	var huge := "Выполни обработку данных: " + "данные ".repeat(600)
	var expected := "Ошибка модели: " + str(Budget.refusal().error)
	var passed := true
	# Both explicit Work and an ordinary Chat action retain early refusal.
	for ordinary in [true, false]:
		model.calls = 0
		var rejected := await agent.run_task_scoped(huge, [], Callable(), Callable(), ordinary)
		passed = passed and rejected == expected and model.calls == 0
		print("oversized ordinary_chat=", ordinary, " rejected=", rejected == expected, " calls=", model.calls)
	# Integrated routing changes non-action Chat to one direct call while
	# preserving the prior autonomous Work plan + answer pipeline.
	for ordinary in [true, false]:
		model.calls = 0
		var result := await agent.run_task_scoped("Проанализируй архитектуру автономного примера", [], Callable(), Callable(), ordinary)
		passed = passed and result == "Fixture response" and model.calls == (1 if ordinary else 2)
		print("admitted ordinary_chat=", ordinary, " calls=", model.calls)
	# Explicit positive action with no available tool cannot claim completion.
	model.calls = 0
	var action := await agent.run_task_scoped("Выполни обработку данных", [], Callable(), Callable(), true)
	passed = passed and action.contains("действие не выполнено") and model.calls == 2
	print("no-tool action denied=", action.contains("действие не выполнено"), " calls=", model.calls)
	# A mandatory tool schema is preserved, rather than stripped to admit a request.
	tools.register_tool("fixture_operation", "test fixture", {"payload":"value"}, Callable())
	var catalog := agent._planner_tool_catalog("fixture_operation", tools.describe_tools())
	passed = passed and not catalog.is_empty() and agent._planner_mandatory_prompt(catalog).contains("fixture_operation(payload:value)")
	var boundary_task := "Выполни проверку " + "x".repeat(2200)
	passed = passed and agent._planner_mandatory_fits("fixture_operation", catalog)
	passed = passed and not agent._planner_mandatory_fits(huge, catalog)
	var layout := agent._system_prompt(boundary_task, [], {}, [], {}, [], catalog)
	passed = passed and layout.begins_with(agent._planner_mandatory_prompt(catalog))
	for node in [agent, tools, memory, model]:
		node.queue_free()
	await process_frame
	if passed:
		print("PLANNER_EARLY_ADMISSION_SMOKE_PASS")
	else:
		push_error("Mandatory planner admission or admitted pipeline regression")
	quit(0 if passed else 1)
