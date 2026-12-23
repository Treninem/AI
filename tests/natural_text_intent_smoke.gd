extends SceneTree

func _initialize():
	var agent := AgentCore.new()
	var registry := ToolRegistry.new()
	registry._ready()
	agent.tools = registry
	var texts := [
		"Исправь опечатки в предложении На небе свитит солнце",
		"Исправь грамматические ошибки девочки рисует картину",
		"Поправь пунктуацию «Здравствуй бабушка»",
		"Исправь предложение на улице дуеть ветер",
		"Исправь ошибки в фразе: В лесу растет берёзы",
		"Поправь грамматику в предложении — Мы пошол гулять",
		"Исправь ошибки: Зима в этом году была холдная"
	]
	var codes := [
		"Дай пример кода на Python для подсчёта букв",
		"Напиши программу на JavaScript для вывода нечётных чисел не запускай код",
		"Как написать функцию на Python для преобразования списка в строку?",
		"Можешь написать простой алгоритм сортировки на Java",
		"Пожалуйста, напиши программу на Python для перевода сантиметров в метры код не запускай",
		"Покажи пример кода на Python для подсчёта гласных не создавай файл",
		"Напиши функцию на Python для поиска максимума. Только код. Не запускай.",
		"Покажи пример кода на Lua без запуска кода"
	]
	var negatives := [
		"Исправь ошибки в тексте который лежит на диске",
		"Исправь ошибки в моём файле",
		"Исправь предложение в другом документе",
		"Поправь грамматику в моём тексте",
		"Исправь ошибки в предложении",
		"Исправь опечатки и сохрани текст",
		"Поправь пунктуацию «Привет мама» и отправь результат",
		"Исправь предложение: Привет мир, потом открой браузер",
		"Дай пример кода и запусти его",
		"Напиши программу на JavaScript для моего проекта",
		"Как написать код и загрузить его на Github",
		"Пожалуйста, напиши код и переименуй проект",
		"Дай программу на Python, которая удаляет файлы",
		"Напиши функцию на Python и подключись к компьютеру",
		"Покажи код на Python в консоли",
		"Можешь написать код и проверь работу",
		"Исправь грамматические ошибки с помощью git_status",
		"Напиши пример и открой браузер. Только код.",
		"Напиши код, скачай данные. Не запускай."
	]
	var ok := true
	for q in texts:
		if not agent._is_delimited_language_edit(q) or not agent._is_direct_conversation(q): printerr("Text not direct: ",q); ok = false
	for q in codes:
		if not agent._is_bounded_text_only_code_request(q) or not agent._is_direct_conversation(q): printerr("Code not direct: ",q); ok = false
	for q in negatives:
		if agent._is_delimited_language_edit(q) or agent._is_bounded_text_only_code_request(q): printerr("Unsafe text shortcut: ",q); ok = false
	print("NATURAL_TEXT_INTENT_SMOKE ","PASS" if ok else "FAIL"," positive=",texts.size()+codes.size()," negative=",negatives.size())
	agent.free();registry.free();quit(0 if ok else 1)
