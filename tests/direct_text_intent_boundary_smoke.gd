extends SceneTree
func _initialize()->void:
	call_deferred("_run")
func _run()->void:
	var agent := AgentCore.new()
	var registry := ToolRegistry.new()
	agent.tools=registry
	registry.register_tool("index_project","test",{},func(_args): return {})
	var cases := [
		["Исправьте орфографию: «снек идёт»",true],
		["Поправь пунктуацию: «Привет Лена»",true],
		["Исправь только опечатки: \"висна\"",true],
		["Что такое образное мышление?",true],
		["Вымышленный зверь зовётся Пум. Как его зовут?",true],
		["Нажми мышью на экран",false],
		["Подвинь мышку вправо",false],
		["Исправь ошибки в документе",false],
		["Исправь орфографию: «ошипка» и отправь это",false],
		["Поправь пунктуацию в файле: «Привет Лена»",false],
		["Исправь код проекта",false],
		["index_project на компьютере",false],
		["Исправь орфографию без текста",false],
		["Исправь орфографию: «снек» «висна»",false]
	]
	for c in cases:
		if agent._is_direct_conversation(c[0]) != c[1]:
			push_error("Unexpected route: "+str(c))
			quit(19)
			return
	agent.experience.free()
	agent.cognition.free()
	agent.dream_cycle.free()
	agent.team.free()
	agent.free()
	registry.free()
	print("TRENVOQ_DIRECT_TEXT_INTENT_BOUNDARY_OK 14 route cases")
	quit(0)
