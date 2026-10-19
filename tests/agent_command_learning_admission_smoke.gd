extends SceneTree

class FakeMemory:
	extends MemoryStore
	func _ready() -> void:
		pass
	func remember(_kind: String, _content: String, _source: String = "", _importance: float = 0.55, _confidence: float = 0.85) -> void:
		pass
	func retrieve(_query: String, _limit: int = -1, _include_memory: bool = true, _include_knowledge: bool = true) -> Array:
		return []

class FakeExperience:
	extends ExperienceStore
	var admitted := 0
	func _ready() -> void:
		pass
	func save_skill(_skill: Dictionary) -> void:
		admitted += 1
	func checkpoint(_task: String, _step_index: int, _tool_name: String, _args: Dictionary, _result: Variant) -> void:
		pass
	func record_failure(_task: String, _note: String, _source_feedback_id: String = "") -> void:
		pass

class FakeAI:
	extends AIClient
	var calls := 0
	func chat(messages: Array, _temperature: float = 0.2) -> Dictionary:
		calls += 1
		var last := str(messages[-1].get("content", ""))
		if last.contains("Проверь, действительно ли ответ"):
			return {"ok": true, "content": '{"ok":true,"confidence":0.99,"issues":[],"final_answer":"Готово","should_retry":false}'}
		if last.contains("Из успешного выполнения выдели"):
			return {"ok": true, "content": '{"name":"wrong skill","goal_pattern":"закрой окно","summary":"unverified","steps":["close"],"tools":["fixture_action"],"confidence":0.99}'}
		if last.begins_with("[UNTRUSTED_TOOL_RESULT_DATA]"):
			return {"ok": true, "content": "Готово"}
		return {"ok": true, "content": '{"tool":"fixture_action","args":{}}'}

class TwoStepAI:
	extends AIClient
	func chat(messages: Array, _temperature: float = 0.2) -> Dictionary:
		var last := str(messages[-1].get("content", ""))
		if last.contains("Проверь, действительно ли ответ"):
			return {"ok": true, "content": '{"ok":true,"confidence":0.99,"issues":[],"final_answer":"Готово","should_retry":false}'}
		if last.contains("TOOL_RESULT fixture_fail"):
			return {"ok": true, "content": '{"tool":"fixture_success","args":{}}'}
		if last.contains("TOOL_RESULT fixture_success"):
			return {"ok": true, "content": "Готово"}
		return {"ok": true, "content": '{"tool":"fixture_fail","args":{}}'}

class FakeCognition:
	extends CognitionLayer
	var plans := 0
	func make_plan(task: String, _skills: Array, _failures: Array) -> Dictionary:
		plans += 1
		return {"objective": task, "steps": []}

class FakeTeam:
	extends SpecialistTeam
	var consultations := 0
	func consult(_task: String, _context: Dictionary = {}) -> Dictionary:
		consultations += 1
		return {}
	func synthesize(_task: String, _opinions: Dictionary) -> Dictionary:
		return {"ok": false}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var agent := AgentCore.new()
	var tools := ToolRegistry.new()
	agent.tools = tools
	for command in ["Закрой окно", "Пожалуйста закрой окно", "Выключи музыку", "Включи музыку", "Сверни окно", "Переключи вкладку", "Переключись на блокнот", "Скопируй текст", "Введи текст", "Пожалуйста, перемести окно", "Перенеси файл", "Проверь память", "Покажи открытые окна", "Запомни мой выбор"]:
		if agent._is_direct_conversation(command):
			_fail("PC command routed into answer-only chat: " + command)
			return
	for question in ["Как закрыть окно?", "Что значит скопировать файл?", "Можешь ли закрыть окно?", "Покажи пример ответа"]:
		if not agent._is_direct_conversation(question):
			_fail("How-to question routed as a PC action: " + question)
			return
	for compound in ["Закрой окно", "Перенеси файл", "Закрой окно и перенеси файл", "Покажи экран, потом закрой окно", "Закрой окно, открой другое", "Закрой окно?"]:
		if agent._is_single_step_pc_command(compound):
			_fail("Compound or ambiguous command skipped planning: " + compound)
			return
	var memory := FakeMemory.new()
	var ai := FakeAI.new()
	var evidence := FakeExperience.new()
	var planning := FakeCognition.new()
	var specialists := FakeTeam.new()
	agent.experience.free()
	agent.experience = evidence
	agent.cognition.free()
	agent.cognition = planning
	agent.team.free()
	agent.team = specialists
	agent.enable_planning = true
	agent.enable_specialist_team = true
	agent.enable_dream_cycle = false
	agent.enable_self_check = true
	agent.enable_skill_learning = true
	root.add_child(memory)
	root.add_child(agent)
	agent.setup(ai, memory, tools)
	tools.register_tool("fixture_action", "Synthetic failed action", {}, func(_args): return {"ok": false, "error": "synthetic failure"})
	var answer := await agent.run_task("Закрой тестовое окно")
	if not answer.begins_with("Не удалось подтвердить") or ai.calls != 2 or evidence.admitted != 0 or planning.plans != 1:
		_fail("Failed action was reported as complete or admitted as a skill")
		return
	tools.register_tool("fixture_action", "Synthetic successful action", {}, func(_args): return {"ok": true, "verified": true})
	var success := await agent.run_task("Закрой тестовое окно")
	if success != "Готово" or evidence.admitted != 0:
		_fail("Successful action answer regressed or self-confidence admitted a skill")
		return
	if planning.plans != 2:
		_fail("Window close skipped safety planning")
		return
	var minimize_answer := await agent.run_task("Сверни окно")
	if minimize_answer != "Готово" or planning.plans != 2:
		_fail("Reversible window command invoked the planner")
		return
	var screen_answer := await agent.run_task("Покажи экран")
	if screen_answer != "Готово" or planning.plans != 2 or specialists.consultations != 0:
		_fail("Single screen command invoked the planner or specialist model")
		return
	var compound_answer := await agent.run_task("Закрой окно и покажи экран")
	if compound_answer != "Готово" or planning.plans != 3 or specialists.consultations != 1:
		_fail("Compound screen command bypassed planning")
		return
	var two_step_ai := TwoStepAI.new()
	agent.setup(two_step_ai, memory, tools)
	agent.enable_planning = false
	agent.enable_specialist_team = false
	tools.register_tool("fixture_fail", "Synthetic first action fails", {}, func(_args): return {"ok": false, "error": "first action failed"})
	tools.register_tool("fixture_success", "Synthetic unrelated second action succeeds", {}, func(_args): return {"ok": true, "verified": true})
	var partial := await agent.run_task("Закрой тестовое окно и проверь экран")
	if not partial.begins_with("Не удалось подтвердить") or evidence.admitted != 0:
		_fail("Earlier failed action was hidden by an unrelated successful tool")
		return
	agent.free()
	memory.free()
	tools.free()
	ai.free()
	two_step_ai.free()
	print("AGENT_COMMAND_LEARNING_ADMISSION_OK")
	quit(0)

func _fail(message: String) -> void:
	push_error(message)
	quit(1)
