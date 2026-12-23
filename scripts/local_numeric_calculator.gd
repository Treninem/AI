class_name LocalNumericCalculator
extends RefCounted
## Pure, bounded rational arithmetic. No Expression/eval, code execution,
## file or network access. The caller must pass an entire unmistakable query.
const MAX_TEXT := 128
const MAX_PART := 1000000000000
const MAX_DEPTH := 8
const MAX_OPERATORS := 32
var _source := ""
var _pos := 0
var _ops := 0
var _error := ""

static func try_calculate(prompt: String) -> Dictionary:
	if prompt.is_empty() or prompt.length() > MAX_TEXT or prompt.contains("\n") or prompt.contains("\r"):
		return {}
	var q := prompt.strip_edges().to_lower().replace("−","-").replace("\u00a0"," ").replace("\u202f"," ")
	var number_only := false
	var format_suffix := RegEx.new()
	if format_suffix.compile("(?:[.!?]\\s+|,\\s+)(?:ответь|ответьте)\\s+только\\s+числом[.!]?$") == OK:
		var format_match := format_suffix.search(q)
		if format_match != null:
			q = q.left(format_match.get_start()).strip_edges()
			number_only = true
	var explicitly_terminated := q.ends_with("?") or q.ends_with("=")
	if explicitly_terminated:
		q = q.left(q.length()-1).strip_edges()
	var converted := _try_units(q, number_only)
	if not converted.is_empty():
		return converted
	var prefix := RegEx.new()
	var explicit_math := false
	if prefix.compile("^(?:(?:сколько|скока|скоко)\\s+(?:будет|будит)\\s+|сколько\\s+|вычисли(?:те)?\\s+|посчитай(?:те)?\\s+|рассчитай(?:те)?\\s+|calculate\\s+|what is\\s+)") == OK:
		var prefix_match := prefix.search(q)
		if prefix_match != null:
			q = q.substr(prefix_match.get_end()).strip_edges()
			explicit_math = true
	var verbal := RegEx.new()
	var number := "([+-]?[0-9]+(?:[.,][0-9]+)?)"
	if verbal.compile("^"+number+"\\s+(умножить на|умножь на|умножьте на|плюс|прибавить|прибавь|минус|вычесть|разделить на|раздели на|делить на)\\s+"+number+"$") == OK:
		var verbal_match := verbal.search(q)
		if verbal_match != null:
			var operation := verbal_match.get_string(2)
			var symbol: Variant = {"умножить на":"*","умножь на":"*","умножьте на":"*","плюс":"+","прибавить":"+","прибавь":"+","минус":"-","вычесть":"-","разделить на":"/","раздели на":"/","делить на":"/"}.get(operation,"")
			q = verbal_match.get_string(1) + str(symbol) + verbal_match.get_string(3)
			explicit_math = true
	# ASCII/Cyrillic multiplication sign is unambiguous only between
	# numeric/parenthesized operands. The full remaining text still passes
	# the arithmetic-only character whitelist.
	var cross := RegEx.new()
	if cross.compile("(?<=[0-9)])\\s*[xх]\\s*(?=[0-9(])") == OK:
		q = cross.sub(q,"*",true)
	# Plain slash/minus-only strings might be a date or identifier. Require
	# an explicit calculation request, terminal question/equal sign, spaces
	# around a binary operator, or a visibly mathematical symbol.
	var clear_expression := explicit_math or explicitly_terminated or q.contains("+") or q.contains("*") or q.contains("×") or q.contains("÷") or q.contains("(") or q.contains(" - ") or q.contains(" / ")
	if not clear_expression:
		return {}
	var allowed := RegEx.new()
	if allowed.compile("^[0-9.,+*/×÷()\\-\\s]+$") != OK or allowed.search(q) == null:
		return {}
	var parser = new()
	parser._source = q.replace("×","*").replace("÷","/").replace(",",".")
	var value: Array = parser._sum(0)
	parser._skip_space()
	if not parser._error.is_empty():
		if parser._error == "zero_divisor":
			return {"ok":true,"calculation_ok":false,"answer":"Деление на ноль невозможно.","kind":"arithmetic"}
		if parser._error == "limit":
			return {"ok":true,"calculation_ok":false,"answer":"Выражение превышает предел точного локального калькулятора.","kind":"arithmetic"}
		return {}
	if value.size() != 2 or parser._pos != parser._source.length() or parser._ops == 0:
		return {}
	return {"ok":true,"calculation_ok":true,"answer":_display(value),"kind":"arithmetic"}

static func _try_units(q: String, number_only: bool) -> Dictionary:
	var letters := "([\\p{L}]+)"
	var amount := "([+-]?[0-9]+(?:[.,][0-9]+)?|один|одна|одном|одной|два|две|двух|три|трёх|трех|четыре|четырёх|четырех|пять|пяти|шесть|шести|семь|семи|восемь|восьми|девять|девяти|десять|десяти)"
	var source_unit := ""
	var target_unit := ""
	var raw_amount := ""
	var pattern := RegEx.new()
	if pattern.compile("^(?:переведи(?:те)?|перевести|вырази(?:те)?|конвертируй(?:те)?|сколько будет)\\s+"+amount+"\\s*"+letters+"\\s+в\\s+"+letters+"$") == OK:
		var match := pattern.search(q)
		if match != null:
			raw_amount = match.get_string(1)
			source_unit = match.get_string(2)
			target_unit = match.get_string(3)
	if source_unit.is_empty():
		if pattern.compile("^сколько\\s+"+letters+"\\s+в\\s+(?:"+amount+"\\s*)?"+letters+"$") != OK:
			return {}
		var match := pattern.search(q)
		if match == null:
			return {}
		target_unit = match.get_string(1)
		raw_amount = match.get_string(2)
		source_unit = match.get_string(3)
		if raw_amount.is_empty():
			raw_amount = "1"
	var from := _unit(source_unit)
	var to := _unit(target_unit)
	if from.is_empty() or to.is_empty() or from[0] != to[0]:
		return {}
	var words := {"один":"1","одна":"1","одном":"1","одной":"1","два":"2","две":"2","двух":"2","три":"3","трёх":"3","трех":"3","четыре":"4","четырёх":"4","четырех":"4","пять":"5","пяти":"5","шесть":"6","шести":"6","семь":"7","семи":"7","восемь":"8","восьми":"8","девять":"9","девяти":"9","десять":"10","десяти":"10"}
	raw_amount = str(words.get(raw_amount,raw_amount)).replace(",",".")
	var amount_value := _number_value(raw_amount)
	if amount_value.size() != 2:
		return {}
	var scaled := _multiply(amount_value,[int(from[1]),int(to[1])])
	if scaled.size() != 2:
		return {"ok":true,"calculation_ok":false,"answer":"Величина превышает предел точного локального калькулятора.","kind":"unit_conversion"}
	return {"ok":true,"calculation_ok":true,"answer":_display(scaled)+("" if number_only else " "+str(to[2])),"kind":"unit_conversion"}

static func _unit(raw: String) -> Array:
	match raw:
		"мм","миллиметр","миллиметра","миллиметров","миллиметре","миллиметрах": return ["length",1,"мм"]
		"см","сантиметр","сантиметра","сантиметров","сантиметре","сантиметрах": return ["length",10,"см"]
		"м","метр","метра","метров","метре","метрах","метры": return ["length",1000,"м"]
		"км","километр","километра","километров","километре","километрах": return ["length",1000000,"км"]
		"мг","миллиграмм","миллиграмма","миллиграммов","миллиграмме","миллиграммах": return ["mass",1,"мг"]
		"г","гр","грамм","грамма","граммов","грамме","граммах","граммы": return ["mass",1000,"г"]
		"кг","килограмм","килограмма","килограммов","килограмме","килограммах","килограммы": return ["mass",1000000,"кг"]
		"т","тонна","тонны","тонн","тонне","тоннах","тонну": return ["mass",1000000000,"т"]
		"с","сек","секунда","секунды","секунд","секунде","секундах": return ["time",1,"с"]
		"мин","минута","минуты","минут","минуте","минутах": return ["time",60,"мин"]
		"ч","час","часа","часов","часе","часах": return ["time",3600,"ч"]
		"сутки","суток","сутках","день","дня","дней","днях","дне": return ["time",86400,"сут."]
		"мл","миллилитр","миллилитра","миллилитров","миллилитре","миллилитрах": return ["volume",1,"мл"]
		"л","литр","литра","литров","литре","литрах": return ["volume",1000,"л"]
	return []

func _skip_space() -> void:
	while _pos < _source.length() and _source[_pos] in [" ","\t"]:
		_pos += 1

func _peek() -> String:
	_skip_space()
	return _source[_pos] if _pos < _source.length() else ""

func _count_operator() -> bool:
	_ops += 1
	if _ops > MAX_OPERATORS:
		_error = "limit"
		return false
	return true

func _sum(depth: int) -> Array:
	var result := _product(depth)
	while result.size() == 2 and _error.is_empty():
		var op := _peek()
		if op not in ["+","-"]:
			break
		_pos += 1
		if not _count_operator():
			return []
		var rhs := _product(depth)
		if rhs.size() != 2:
			return []
		if op == "-":
			rhs[0] = -int(rhs[0])
		result = _add(result,rhs)
		if result.size() != 2:
			_error = "limit"
	return result

func _product(depth: int) -> Array:
	var result := _unary(depth)
	while result.size() == 2 and _error.is_empty():
		var op := _peek()
		if op not in ["*","/"]:
			break
		_pos += 1
		if not _count_operator():
			return []
		var rhs := _unary(depth)
		if rhs.size() != 2:
			return []
		if op == "/":
			if int(rhs[0]) == 0:
				_error = "zero_divisor"
				return []
			rhs = _normal(int(rhs[1]),int(rhs[0]))
		result = _multiply(result,rhs)
		if result.size() != 2:
			_error = "limit"
	return result

func _unary(depth: int) -> Array:
	if depth > MAX_DEPTH:
		_error = "limit"
		return []
	var op := _peek()
	if op in ["+","-"]:
		_pos += 1
		var value := _unary(depth+1)
		if value.size() == 2 and op == "-":
			value[0] = -int(value[0])
		return value
	if op == "(":
		_pos += 1
		var value := _sum(depth+1)
		if _peek() != ")":
			return []
		_pos += 1
		return value
	var start := _pos
	while _pos < _source.length() and (_source[_pos] in ["0","1","2","3","4","5","6","7","8","9","."]):
		_pos += 1
	return _number_value(_source.substr(start,_pos-start))

static func _number_value(raw: String) -> Array:
	if raw.is_empty() or raw.length() > 19:
		return []
	var sign := -1 if raw.begins_with("-") else 1
	var text := raw.substr(1) if raw.begins_with("-") or raw.begins_with("+") else raw
	var parts := text.split(".",true)
	if parts.size() > 2 or parts[0].is_empty() or not parts[0].is_valid_int() or parts[0].length() > 12:
		return []
	var frac := parts[1] if parts.size() == 2 else ""
	if parts.size() == 2 and (frac.is_empty() or frac.length() > 6 or not frac.is_valid_int()):
		return []
	# Lexer passes only digits and a decimal point; unit regex is similarly
	# strict. Bounds are checked before integer conversion/multiplication.
	var digits := parts[0]+frac
	if digits.length() > 18 or not digits.is_valid_int():
		return []
	var numerator := digits.to_int()
	if numerator > MAX_PART:
		return []
	var denominator := 1
	for _i in range(frac.length()):
		denominator *= 10
	return _normal(sign*numerator,denominator)

static func _gcd(a: int,b: int) -> int:
	a = absi(a)
	b = absi(b)
	while b != 0:
		var remain := a % b
		a = b
		b = remain
	return maxi(1,a)

@warning_ignore("integer_division")
static func _normal(n: int,d: int) -> Array:
	if d == 0:
		return []
	if d < 0:
		n = -n
		d = -d
	var divisor := _gcd(n,d)
	n /= divisor
	d /= divisor
	return [n,d] if absi(n) <= MAX_PART and d <= MAX_PART else []

static func _safe_mul(a: int,b: int) -> bool:
	return a == 0 or b == 0 or absi(a) <= floori(float(MAX_PART)/float(absi(b)))

@warning_ignore("integer_division")
static func _multiply(a: Array,b: Array) -> Array:
	if a.size() != 2 or b.size() != 2 or int(b[1]) == 0:
		return []
	var an := int(a[0])
	var ad := int(a[1])
	var bn := int(b[0])
	var bd := int(b[1])
	var g1 := _gcd(an,bd)
	var g2 := _gcd(bn,ad)
	an /= g1
	bd /= g1
	bn /= g2
	ad /= g2
	if not _safe_mul(an,bn) or not _safe_mul(ad,bd):
		return []
	return _normal(an*bn,ad*bd)

@warning_ignore("integer_division")
static func _add(a: Array,b: Array) -> Array:
	var an := int(a[0])
	var ad := int(a[1])
	var bn := int(b[0])
	var bd := int(b[1])
	var common := _gcd(ad,bd)
	var left_factor := bd/common
	var right_factor := ad/common
	if not _safe_mul(an,left_factor) or not _safe_mul(bn,right_factor) or not _safe_mul(ad,left_factor):
		return []
	return _normal(an*left_factor+bn*right_factor,ad*left_factor)

@warning_ignore("integer_division")
static func _display(value: Array) -> String:
	var numerator := int(value[0])
	var denominator := int(value[1])
	var sign := "-" if numerator < 0 else ""
	var positive := absi(numerator)
	var whole := positive/denominator
	var rem := positive%denominator
	if rem == 0:
		return sign+str(whole)
	var decimal_digits := ""
	for _i in range(12):
		rem *= 10
		decimal_digits += str(rem/denominator)
		rem %= denominator
		if rem == 0:
			return sign+str(whole)+","+decimal_digits
	# Repeating or longer decimal stays exact as an irreducible fraction;
	# never present a rounded approximation as an exact decimal.
	return str(numerator)+"/"+str(denominator)
