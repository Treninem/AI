extends SceneTree
const Calculator = preload("res://scripts/local_numeric_calculator.gd")
func _initialize():
    var positives = {
      "23×17":"391",
      "23х17":"391",
      "23x17":"391",
      "Вычисли 8 − 3":"5",
      "Сколько минут в 1,5 часах?":"90 мин",
      "Скока будит 14 умножить на 7?":"98",
      "Сколько будет (5+3)*4-2?":"30",
      "(-2 + 5) * -4":"-12",
      "0,1+0,2":"0,3",
      "Вычисли 5/8":"0,625",
      "Вычисли 1/3":"1/3",
      "2+3*4":"14",
      "23 - 17":"6",
      "15+(-3)*2":"9",
      "Сколько минут в двух часах?":"120 мин",
      "Сколько секунд в трёх минутах?":"180 с",
      "Переведи 1,25 кг в граммы":"1250 г",
      "Сколько сантиметров в метре?":"100 см",
      "Сколько миллилитров в 2 литрах?":"2000 мл",
      "Вырази -2 км в метры":"-2000 м",
      "Вычисли 5/0":"Деление на ноль невозможно.",
      "Вычисли 3*(4+2). Ответь только числом.":"18",
      "Сколько сантиметров в метре? Ответь только числом.":"100"
    }
    var negatives = ["12/05/2026","2026-12-23","12345","10xabc","Вычисли 2^8","1+2)","Сколько литров в двух килограммах?","23/17","HTTP://example.com/1+2","3+2; OS.execute('rm')","2**3","5+","5*2 и отправь ответ","Сколько стоит 2 кг мяса?","Переведи 1 кг в метры","Сколько рублей в долларе?","Сколько участников в экспедиции сейчас?","Вычисли 4+2 и напиши письмо","2(3+4)","Составь программу 2+3", "100000000000000000000000000000+1"]
    var ok = true
    for q in positives:
        var r := Calculator.try_calculate(q)
        if not r.get("ok",false) or r.get("answer","") != positives[q]:
            printerr("FAIL positive ",q,": ",r," expected ",positives[q]);ok=false
    for q in negatives:
        var r := Calculator.try_calculate(q)
        if not r.is_empty():
            printerr("FAIL ambiguous ",q,": ",r);ok=false
    print("LOCAL_NUMERIC_CALCULATOR_SMOKE ", "PASS" if ok else "FAIL", " positives=",positives.size()," negatives=",negatives.size())
    quit(0 if ok else 1)
