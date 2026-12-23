extends SceneTree
const Core = preload("res://scripts/agent_core.gd")
func _initialize():
    var core = Core.new()
    var prior = [
      {"role":"user","content":"В истории у проекта «Сосна» четыре участника. Ответь только «готово»."},
      {"role":"assistant","content":"готово"},
      {"role":"user","content":"Уточнение: теперь шесть участников проекта."},
      {"role":"assistant","content":"понял"}
    ]
    var positives = ["Сколько участников было в проекте изначально?","Сколько участников проекта сейчас? Ответь только числом.","Какое название я дал проекту в самом начале?"]
    var negatives = ["Сколько градусов сейчас на улице?","Какой курс доллара сейчас?","Какой файл я назвал? Открой его.","Какой проект я назвал в начале и отправь его в интернет."]
    var ok = true
    for q in positives:
        if not core._is_scoped_context_recall(q,prior):
            printerr("Missed bounded recall: ",q);ok=false
    for q in negatives:
        if core._is_scoped_context_recall(q,prior):
            printerr("Captured unrelated or action-oriented query: ",q);ok=false
    if not core._is_dialogue_correction("Уточнение: участников теперь семь, название не изменилось.",prior):
        printerr("Missed factual correction");ok=false
    for q in ["Уточнение: измени количество участников проекта.", "Уточнение: удали файл проекта.", "Поправка: открой проект."]:
        if core._is_dialogue_correction(q,prior):
            printerr("Captured action as correction: ",q);ok=false
    if core._terms_overlap(core._context_terms("Как называется столица Италии?"),core._context_terms("Проект называется Сосна.")):
        printerr("Generic verb caused false topic match");ok=false
    core.free()
    print("DIALOGUE_SCOPE_SMOKE ", "PASS" if ok else "FAIL")
    quit(0 if ok else 1)
