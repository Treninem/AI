extends SceneTree

func _initialize():
	call_deferred("_run")

func _run():
	var gate := AgentCore.new()
	var registry := ToolRegistry.new()
	registry._ready()
	gate.tools = registry
	var positives = [
		"Объясни что такое наследование классов Java",
		"Создай SQL-запрос для выборки строк из таблицы rooms, не выполняй запрос",
		"Исправь грамматические ошибки в следующей фразе: «Мы идёт домой». Только исправленный текст.",
		"Покажи как работает цикл на Python. Без запуска.",
		"Сделай пример SQL для подсчёта строк без выполнения",
		"Проверь правописание «сабака» и верни только правильное слово",
		"Покажи функцию на JavaScript для конвертации градусов, ничего не запускай"
	]
	var negatives = [
		"Создай SQL-запрос и выполни его",
		"Сделай пример SQL и отправь его",
		"Покажи код из файла",
		"Исправь текст в документе",
		"Покажи пример кода, не запускай его, потом сохрани",
		"Объясни что такое git_status",
		"Исправь проект на Python",
		"Создай программу и подключись к компьютеру",
		"Покажи данные сайта сегодня",
		"Сделай скрипт и применяй его",
		"Исправь ошибки",
		"Сделай работу",
		"Сделай игру",
		"Проверь актуальные сведения",
		"Составь SQL для базы данных, которую я подключил",
		"Напиши письмо и позвони адресату",
		"Напиши текст, поставь приложение на паузу"
	]
	var ok := true
	for q in positives:
		if not gate._is_chat_text_without_action(q): printerr("Text gate missed: ",q); ok = false
	for q in negatives:
		if gate._is_chat_text_without_action(q): printerr("Unsafe text shortcut: ",q); ok = false
	print("CHAT_POSITIVE_ACTION_GATE_SMOKE ","PASS" if ok else "FAIL"," positives=",positives.size()," negatives=",negatives.size())
	registry.free();gate.free();quit(0 if ok else 1)
