extends SceneTree
const Core = preload("res://scripts/agent_core.gd")
func _initialize():
    var core = Core.new()
    var cases = [
      ["Запомни: имя «Альфа». Ответь только «готово».","Запомни: имя «Альфа»."],
      ["Цвет зелёный. ответь лишь одним словом","Цвет зелёный."],
      ["ОТВЕТЬ ТОЛЬКО ЧИСЛОМ.",""],
      ["Фраза «Ответь только числом» используется в тесте.","Фраза «Ответь только числом» используется в тесте."],
      ["Ответь на вопрос о Земле.","Ответь на вопрос о Земле."],
    ]
    var ok = true
    for pair in cases:
        var actual = core._strip_historical_output_format(pair[0])
        if actual != pair[1]:
            printerr("Scope mismatch: ",JSON.stringify([pair[0],pair[1],actual]))
            ok = false
    core.free()
    print("HISTORICAL_FORMAT_SMOKE ", "PASS" if ok else "FAIL")
    quit(0 if ok else 1)
