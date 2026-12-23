extends RefCounted
## A deliberately small, total-on-accepted-input static Python expression
## calculator. It parses data; it does not run Python, GDScript, shell, files,
## imports, user functions or arbitrary programs. Unknown/ambiguous syntax
## abstains, so the existing model/authorization path remains available.
const MAX_PROMPT := 600
const MAX_TOKENS := 160
const MAX_DEPTH := 12
const MAX_ITEMS := 32
const MAX_VALUE := 1000000000
const MAX_OUTPUT := 1024
var _tokens: Array = []
var _pos := 0
var _failed := false

static func try_answer(prompt: String) -> Dictionary:
	if prompt.is_empty() or prompt.length() > MAX_PROMPT: return {}
	var q := prompt.strip_edges().replace("\r\n", "\n")
	if q.contains("\r"): return {}
	# Require an explicit result question and a known Python language label.
	# Never turn "напиши код" or "выполни код" into an answer-only operation.
	var header := RegEx.new()
	# Multiline snippets are explicitly supported; header regex uses DOTALL.
	if header.compile("(?is)^(что\\s+(?:выведет|выведит|выводит|напечатает|верн[её]т)|какой\\s+(?:будет\\s+)?(?:вывод|результат)|чему\\s+равно)\\s*(?:(?:код[ау]?|выражени[ея]|программ[аы]|строк[ааи])\\s+)?(?:(?:в|на|у)\\s+)?(?:python|pyhton|питон|пайтон)(?:\\s*[-–]\\s*код[ау]?)?(?=$|[^\\p{L}\\p{N}_])\\s*[:?—]?\\s*(.+)$") != OK: return {}
	var m := header.search(q.to_lower())
	if m == null: return {}
	var output_question := _matches(m.get_string(1).to_lower(), "вывед|вывод|напечатает")
	var code := q.substr(m.get_start(2)).strip_edges()
	var suffix := RegEx.new()
	if suffix.compile("(?i)(?:[.!?;]\\s+|\\n+)(?:(?:код|пример)\\s+)?не\\s+(?:запускай(?:те)?|исполняй(?:те)?|выполняй(?:те)?)(?:\\s+(?:код|пример))?[.!]?$") == OK:
		var lowered := code.to_lower()
		if lowered.length() != code.length(): return {}
		var end := suffix.search(lowered)
		if end != null: code = code.left(end.get_start()).strip_edges()
	if code.ends_with("?"): code = code.left(-1).strip_edges()
	if code.begins_with("```"):
		var fence := RegEx.new()
		if fence.compile("(?is)^```(?:python|py)?[ \\t]*\\n(.+?)\\n```$") != OK: return {}
		var block := fence.search(code)
		if block == null: return {}
		code = block.get_string(1).strip_edges()
	if code.is_empty(): return {}
	var loop := _range_output(code)
	if not loop.is_empty(): return loop
	var parser := new()
	if not parser._lex(code): return {}
	var rendered := ""
	if parser._take("print"):
		if not _matches(code,"^print[ \t]*\\(") or not parser._take("("): return {}
		var args := parser._arguments(0, ")")
		if parser._failed or args.is_empty() or not parser._done(): return {}
		var fields: Array[String] = []
		for arg in args: fields.append(_format(arg, false))
		rendered = " ".join(fields)
	else:
		if output_question or code.contains("\n"): return {} # bare expression does not print in a script
		var value = parser._logical_or(0)
		if parser._failed or not parser._done(): return {}
		rendered = _format(value, true)
	return _answer(rendered)

static func _matches(s: String, pattern: String) -> bool:
	var rex := RegEx.new()
	return rex.compile(pattern) == OK and rex.search(s) != null

static func _answer(s: String) -> Dictionary:
	if s.is_empty() or s.length() > MAX_OUTPUT: return {}
	return {"ok":true,"answer":s,"kind":"static_python_result"}

static func _range_output(code: String) -> Dictionary:
	# One exact syntactic form, no general statements or body interpretation.
	# Compute a bounded range of signed integers mathematically and format
	# each value in the output order, never execute a user loop.
	var pat := RegEx.new()
	if pat.compile("^for[ \\t]+([A-Za-z_][A-Za-z_0-9]*)[ \\t]+in[ \\t]+range\\(([+-]?[0-9]+(?:[ \\t]*,[ \\t]*[+-]?[0-9]+){0,2})\\)[ \\t]*:[ \\t]*(?:\\n[ \\t]+)?print\\([ \\t]*\\1[ \\t]*\\)[ \\t]*$") != OK: return {}
	var m := pat.search(code)
	if m == null: return {}
	var variable := m.get_string(1)
	if variable in ["print","range","True","False","None","for","in","if","else","elif","__debug__","class","def","return","pass","break","continue","while","and","or","not","import","from","as","lambda","yield","raise","assert","del","is","global","nonlocal","try","except","finally","with","async","await"]: return {}
	var args: Array[int] = []
	for raw in m.get_string(2).split(","):
		var n := raw.strip_edges()
		if n.length() > 11 or not n.is_valid_int() or not _matches(n,"^[+-]?(?:0|[1-9][0-9]*)$"): return {}
		var value := n.to_int()
		if absi(value) > MAX_VALUE: return {}
		args.append(value)
	var start := 0 if args.size() == 1 else args[0]
	var end := args[0] if args.size() == 1 else args[1]
	var step := args[2] if args.size() == 3 else 1
	if step == 0: return {}
	var out: Array[String] = []
	var current := start
	while (current < end if step > 0 else current > end):
		if out.size() >= MAX_ITEMS: return {}
		out.append(str(current));current += step
	return _answer("Ничего не выведет." if out.is_empty() else "\n".join(out))

func _lex(s: String) -> bool:
	var i := 0
	while i < s.length():
		var c := s[i]
		if c in [" ", "\t", "\n"]: i += 1;continue
		if _tokens.size() >= MAX_TOKENS: return false
		if "0123456789".contains(c):
			var start := i
			while i < s.length() and "0123456789".contains(s[i]): i += 1
			var raw := s.substr(start,i-start)
			if raw.length() > 10 or (raw.length() > 1 and raw.begins_with("0")) or raw.to_int() > MAX_VALUE: return false
			_tokens.append({"type":"number","value":raw.to_int()});continue
		if "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_".contains(c):
			var start := i
			while i < s.length() and "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_0123456789".contains(s[i]): i += 1
			_tokens.append({"type":"name","value":s.substr(start,i-start)});continue
		if c in ["'", "\""]:
			var quote := c
			i += 1
			var start := i
			while i < s.length() and s[i] != quote:
				if s[i] == "\\" or s.unicode_at(i) < 32 or (s[i] != " " and _matches(s[i],"[\\p{C}\\p{Z}]")): return false
				i += 1
			if i >= s.length() or i-start > 128: return false
			_tokens.append({"type":"string","value":s.substr(start,i-start)})
			i += 1;continue
		var pair := s.substr(i,2)
		if pair in ["//","**","==","!=","<=",">="]:
			_tokens.append({"type":"op","value":pair});i += 2;continue
		if c in ["+","-","*","%","(",")","[","]",",","<",">"]:
			_tokens.append({"type":"op","value":c});i += 1;continue
		return false
	return not _tokens.is_empty()

func _done() -> bool: return _pos == _tokens.size()
func _peek() -> String:
	if _done(): return ""
	var token: Dictionary = _tokens[_pos]
	return str(token.value) if token.type in ["name","op"] else ""
func _take(s: String) -> bool:
	if _peek() != s: return false
	_pos += 1
	return true
func _fail():
	_failed = true
	return null
func _guard(depth: int) -> bool:
	if _failed or depth > MAX_DEPTH:
		_failed = true;return false
	return true
func _arguments(depth: int, close: String) -> Array:
	if not _guard(depth): return []
	var args: Array = []
	if _take(close): return args
	while not _failed:
		if args.size() >= MAX_ITEMS: _fail();return []
		args.append(_logical_or(depth+1))
		if _failed: return []
		if _take(close): return args
		if not _take(","): _fail();return []
		if _take(close): return args
	return []

func _logical_or(depth: int):
	var value = _logical_and(depth)
	while not _failed and _take("or"):
		var rhs = _logical_and(depth)
		value = value if _truth(value) else rhs
	return value
func _logical_and(depth: int):
	var value = _logical_not(depth)
	while not _failed and _take("and"):
		var rhs = _logical_not(depth)
		value = rhs if _truth(value) else value
	return value
func _logical_not(depth: int):
	if not _guard(depth): return null
	if _take("not"): return not _truth(_logical_not(depth+1))
	return _compare(depth)
func _compare(depth: int):
	var left = _sum(depth)
	var result := true
	var compared := false
	while not _failed and _peek() in ["==","!=","<","<=",">",">="]:
		var op := _peek();_pos += 1
		var right = _sum(depth)
		if typeof(left) != typeof(right) or not (left is int or left is bool or left is String): return _fail()
		if op not in ["==","!="] and not left is int: return _fail()
		var one := false
		match op:
			"==": one = left == right
			"!=": one = left != right
			"<": one = left < right
			"<=": one = left <= right
			">": one = left > right
			">=": one = left >= right
		result = result and one;compared = true;left = right
	return result if compared else left
func _sum(depth: int):
	var val = _product(depth)
	while not _failed and _peek() in ["+","-"]:
		var op := _peek();_pos += 1
		var rhs = _product(depth)
		if not val is int or not rhs is int: return _fail()
		val = val + rhs if op == "+" else val - rhs
		if absi(val) > MAX_VALUE: return _fail()
	return val
@warning_ignore("integer_division")
func _product(depth: int):
	var val = _unary(depth)
	while not _failed and _peek() in ["*","//","%"]:
		var op := _peek();_pos += 1
		var rhs = _unary(depth)
		if not val is int or not rhs is int: return _fail()
		if op == "*": val *= rhs
		else:
			if rhs == 0: return _fail()
			var quotient: int = val / rhs
			if val % rhs != 0 and ((val < 0) != (rhs < 0)): quotient -= 1
			val = quotient if op == "//" else val - quotient * rhs
		if absi(val) > MAX_VALUE: return _fail()
	return val
func _unary(depth: int):
	if not _guard(depth): return null
	var op := _peek()
	if op in ["+","-"]:
		_pos += 1
		var value = _unary(depth+1)
		if not value is int: return _fail()
		return value if op == "+" else -value
	return _power(depth)
func _power(depth: int):
	var base = _postfix(depth)
	if _take("**"):
		var exponent = _unary(depth+1)
		if not base is int or not exponent is int or exponent < 0 or exponent > 32: return _fail()
		var value := 1
		for _i in range(exponent):
			value *= base
			if absi(value) > MAX_VALUE: return _fail()
		return value
	return base
func _postfix(depth: int):
	var value = _primary(depth)
	while not _failed and _take("["):
		var index = _logical_or(depth+1)
		if not _take("]") or not index is int or not (value is Array or value is String): return _fail()
		var count: int = value.size() if value is Array else value.length()
		if index < 0: index += count
		if index < 0 or index >= count: return _fail()
		value = value[index]
	return value
func _primary(depth: int):
	if not _guard(depth) or _done(): return _fail()
	if _take("("):
		var nested = _logical_or(depth+1)
		if not _take(")"): return _fail()
		return nested
	if _take("["): return _arguments(depth, "]")
	var token: Dictionary = _tokens[_pos];_pos += 1
	if token.type in ["number","string"]: return token.value
	if token.type != "name": return _fail()
	if token.value == "True": return true
	if token.value == "False": return false
	if token.value not in ["len","sum","min","max","abs","sorted"] or not _take("("): return _fail()
	var args := _arguments(depth,")")
	if _failed or args.size() != 1: return _fail()
	var arg = args[0]
	if token.value == "len":
		if arg is Array: return arg.size()
		if arg is String: return arg.length()
		return _fail()
	if token.value == "abs": return absi(arg) if arg is int else _fail()
	if not arg is Array: return _fail()
	for item in arg:
		if not item is int: return _fail()
	if token.value == "sorted":
		var ordered: Array = arg.duplicate();ordered.sort();return ordered
	if token.value == "sum":
		var total := 0
		for item in arg:
			total += item
			if absi(total) > MAX_VALUE: return _fail()
		return total
	if arg.is_empty(): return _fail()
	var smallest: int = arg[0]
	for item in arg: smallest = mini(smallest,item) if token.value == "min" else maxi(smallest,item)
	return smallest

static func _truth(value) -> bool:
	if value is bool: return value
	if value is int: return value != 0
	if value is String: return not value.is_empty()
	if value is Array: return not value.is_empty()
	return false
static func _format(value, representation: bool) -> String:
	if value is bool: return "True" if value else "False"
	if value is int: return str(value)
	if value is String:
		if not representation: return value
		var quote := "\"" if value.contains("'") and not value.contains("\"") else "'"
		return quote + value.replace(quote,"\\"+quote) + quote
	if value is Array:
		var items: Array[String] = []
		for item in value: items.append(_format(item,true))
		return "["+", ".join(items)+"]"
	return ""
