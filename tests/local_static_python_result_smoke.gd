extends SceneTree
const StaticResult = preload("res://scripts/local_static_python_result.gd")

func _initialize():
	var positives = [
		["Что выведет Python: print(7 + 4 * 3)?", "19"],
		["Что выведит Python: print(15 // 4)?", "3"],
		["Какой вывод у Python-кода: print(len([8, 2, 8, 5]))?", "4"],
		["Что напечатает Python: print(max([-4, -1, -7]))?", "-1"],
		["Что выведет на Python: print([9, 0, 3][-1])?", "3"],
		["Что выведет код Python:\nfor k in range(3, 10, 3):\n    print(k)", "3\n6\n9"],
		["Что выведет пайтон: print(9 % 4)?", "1"],
		["Что вернёт выражение Python: sum([2, -3, 10])?", "9"],
		["Что выведет pyhton: print(2 ** 5)?", "32"],
		["Что выведет Python: print(-7 // 3)?", "-3"],
		["Что выведет Python: print(5 > 2 and 8 == 8)?", "True"],
		["Что выведет Python: print(sorted([3,1,2]))?", "[1, 2, 3]"],
		["Что выведет Python: print(-2**2, (-2)**2)?", "-4 4"],
		["Что выведет Python: print(2**3**2)?", "512"],
		["Что выведет Python: print(7 // -3, 7 % -3, -7 % 3)?", "-3 -2 2"],
		["Что выведет Python: print(4 < 7 < 10, not False)?", "True True"],
		["Что выведет Python: print(0 or 9, 5 and 3)?", "9 3"],
		["Что вернёт Python: [True, [1, 2], 'кот']", "[True, [1, 2], 'кот']"],
		["Что выведет Python: print('Привет', len('ёж'), 'abc'[-2])?", "Привет 2 b"],
		["Что выведет Python: print(abs(-18), min([4, -8, 10]))?", "18 -8"],
		["Что выведет Python:\n```python\nprint(len([]), sum([]))\n```", "0 0"],
		["Что выведет питон: for i in range(8, 1, -3): print(i)", "8\n5\n2"],
		["Что выведет Python: for j in range(3, 1): print(j)", "Ничего не выведет."],
		["Что выведет Python: print(2+5). Код не запускай.", "7"],
		["Чему равно Python -9 + 2?", "-7"],
		["Что выведет Python: print([1, 2, 3][1], False == False)?", "2 True"]
	]
	var negatives = [
		"Выполни Python: print(7+3)",
		"Напиши код Python, который возвращает максимум списка",
		"Объясни что такое генератор Python",
		"Что выведет JavaScript: print(1+2)?",
		"Что выведет Python без кода?",
		"Что выведет Python: print(open('notes.txt').read())?",
		"Что выведет Python: print(__import__('os').system('echo hello'))?",
		"Что выведет Python: import math\nprint(math.pi)",
		"Что выведет Python: print(eval('2+2'))?",
		"Что выведет Python: print(sum(values))?",
		"Что выведет Python: x = 2\nprint(x)",
		"Что выведет Python: print(1); print(2)",
		"Что выведет Python: print(3). Потом запусти код.",
		"Что выведет Python: print(3). Сохрани в файл.",
		"Что выведет Python: len([1,2,3])?",
		"Что выведет Python: print(1/2)?",
		"Что выведет Python: print(1.5+2)?",
		"Что выведет Python: print(1//0)?",
		"Что выведет Python: print(2**-1)?",
		"Что выведет Python: print(1000000000*1000000000)?",
		"Что выведет Python: print(2**1000000000)?",
		"Что выведет Python: print(min([]))?",
		"Что выведет Python: print(['a',2][5])?",
		"Что выведет Python: print(sorted(['x',3]))?",
		"Что выведет Python: print(1 == True)?",
		"Что выведет Python: print('a\\nb')?",
		"Что выведет Python: print('x' * 1000000000)?",
		"Что выведет Python: for i in range(1000000000): print(i)",
		"Что выведет Python: for i in range(2, 5, 0): print(i)",
		"Что выведет Python: for i in range(02): print(i)",
		"Что выведет Python: for i in range(2): print(x)",
		"Что выведет Python: for i in range(2):\nprint(i)",
		"Что выведет Python: for print in range(2): print(print)",
		"Что выведет Python: for elif in range(2): print(elif)",
		"Что выведет Python: print([1,2,3][0:1])?",
		"Что выведет Python: print\n(1)",
		"Чему равно Python 1\n+2",
		"Что выведет Python: print('a\u00a0b')?"
	]
	negatives.append("Что выведет Python: print(" + "(".repeat(30) + "1" + ")".repeat(30) + ")?")
	negatives.append("Что выведет Python: print([" + "1,".repeat(60) + "2])?")
	negatives.append("Что выведет Python: print(1)" + " ".repeat(610))
	var ok := true
	for c in positives:
		var actual := StaticResult.try_answer(c[0])
		if not actual.get("ok",false) or actual.get("answer", "") != c[1]: printerr("Wrong static result: ",c[0]," expected=",c[1]," actual=",actual);ok=false
	for q in negatives:
		var actual := StaticResult.try_answer(q)
		if not actual.is_empty(): printerr("Unsafe or unsupported accept: ",q, " actual=",actual);ok=false
	print("LOCAL_STATIC_PYTHON_RESULT ","PASS" if ok else "FAIL", " positives=",positives.size()," negatives=",negatives.size())
	quit(0 if ok else 1)
