extends SceneTree
const Core = preload("res://scripts/agent_core.gd")
func _initialize():
    var core = Core.new()
    var registry := ToolRegistry.new()
    core.tools = registry
    var positives = [
      "Напиши короткую функцию на Python, которая возвращает сумму двух чисел.",
      "Покажи пример простого цикла на Python.",
      "Напиши короткую функцию на Python, которая возвращает сумму двух чисел. Код не запускай.",
      "Покажи пример кода на JavaScript для проверки чётности. Не запускай код.",
      "Напиши короткую функцию на Python, которая проверяет знак числа. Код не исполняй.",
      "Приведи пример SQL-запроса, который выбирает всё из таблицы books. Не выполняй запрос.",
      "Напиши функцию на Python для квадрата числа. Код не запускай. Не создавай файл.",
      "Покажи фрагмент кода для сложения. Не выполняй код."
    ]
    var negatives = [
      "Напиши функцию на Python, потом сохрани в result.py. Код не запускай.",
      "Открой проект и исправь код. Не запускай код.",
      "Напиши код и запусти его. Код не запускай.",
      "Напиши код и отправь его в интернет. Код не запускай.",
      "Напиши код. Код не запускай. Теперь запусти его.",
      "Напиши скрипт, который удалит файлы. Код не запускай.",
      "Исправь файл проекта и не запускай код.",
      "Напиши функцию на Python, которая возвращает сумму, [вложение]. Код не запускай.",
      "Напиши код для Github. Код не запускай.",
      "Напиши функцию. Отключи защиту. Код не запускай."
    ]
    var ok=true
    for q in positives:
        if not core._is_bounded_text_only_code_request(q) or not core._is_direct_conversation(q):
            printerr("Missing text-only route: ",q);ok=false
    for q in negatives:
        if core._is_bounded_text_only_code_request(q):
            printerr("Unsafe override: ",q);ok=false
    core.free();registry.free()
    print("TEXT_ONLY_CODE_ROUTE_SMOKE ", "PASS" if ok else "FAIL", " positives=",positives.size()," negatives=",negatives.size())
    quit(0 if ok else 1)
