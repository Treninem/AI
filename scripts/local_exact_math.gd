extends RefCounted
# Small exact local solver. Only complete, self-contained requests are supported.
# No model, network, expression evaluator, dynamic code, or saved knowledge.
const LIMIT := 1000000000

static func reply(text: String) -> String:
	var q:=text.strip_edges().to_lower()
	if q.length()>180 or q.contains("\n") or q.contains("\r"):
		return ""
	var number:=r"([0-9]{1,3}(?:[,.][0-9]{1,3})?)"
	var triangle:=_match(r"\A(?:в треугольнике два (?:внутренних )?угла равны|два (?:внутренних )?угла треугольника равны) "+number+r" ?° и "+number+r" ?°\. (?:найди (?:третий(?: угол)?|оставшийся угол)|чему равен третий угол|каков третий угол)[.?!]?\z",q)
	if triangle!=null:
		var a:=_milli(triangle.get_string(1))
		var b:=_milli(triangle.get_string(2))
		if a<=0 or b<=0:
			return "Такого невырожденного треугольника не существует: каждый угол должен быть больше 0°."
		if a+b>=180000:
			return "Такого невырожденного треугольника не существует: сумма двух углов должна быть меньше 180°."
		return "Третий угол: 180° − %s° − %s° = %s°." % [_degree(a),_degree(b),_degree(180000-a-b)]
	var fraction:=_match(r"\Aсократи дробь ([0-9]{1,7}) */ *([0-9]{1,7})(?: до несократимого вида)?[.?!]?\z",q)
	if fraction!=null:
		var a:=fraction.get_string(1).to_int()
		var b:=fraction.get_string(2).to_int()
		if b<=0:return ""
		var d:=_gcd(a,b)
		return "%d/%d = %d/%d." % [a,b,int(float(a)/d),int(float(b)/d)]
	var expression:=_match(r"\A(?:вычисли|посчитай|сколько будет) ([0-9+*×− -]+)[.?!]?\z",q)
	if expression==null:return ""
	var display:=expression.get_string(1).strip_edges()
	var normalized:=display.replace("−","-").replace("×","*")
	if _match(r"\A[+-]?[0-9]{1,6}(?: *[+*-] *[+-]?[0-9]{1,6}){1,7}\z",normalized)==null:
		return ""
	var first:=_match(r"\A[+-]?[0-9]{1,6}",normalized)
	if first==null:return ""
	var term:=first.get_string().to_int()
	var total:=0
	var rest:=normalized.substr(first.get_end()).strip_edges()
	while not rest.is_empty():
		var op:=rest[0]
		rest=rest.substr(1).strip_edges()
		var operand:=_match(r"\A[+-]?[0-9]{1,6}",rest)
		if operand==null:return ""
		var value:=operand.get_string().to_int()
		rest=rest.substr(operand.get_end()).strip_edges()
		if op=="*":
			# term is limited to 1e9 before multiplying an at-most-six-digit value.
			term*=value
		else:
			total+=term
			term=value if op=="+" else -value
		if absi(term)>LIMIT or absi(total)>LIMIT:return ""
	var result:=total+term
	if absi(result)>LIMIT:return ""
	return "%s = %d." % [display,result]

static func _match(pattern: String,text: String) -> RegExMatch:
	var rx:=RegEx.new()
	if rx.compile(pattern)!=OK:return null
	return rx.search(text)

static func _milli(text:String)->int:
	var parts:=text.replace(",",".").split(".")
	var fraction:=0 if parts.size()==1 else (parts[1]+"000").left(3).to_int()
	return parts[0].to_int()*1000+fraction

static func _degree(value:int)->String:
	var whole:=int(float(value)/1000.0)
	var decimals:=value%1000
	if decimals==0:return str(whole)
	var tail:="%03d"%decimals
	while tail.ends_with("0"):tail=tail.left(tail.length()-1)
	return str(whole)+","+tail

static func _gcd(a:int,b:int)->int:
	while b!=0:
		var r:=a%b
		a=b
		b=r
	return a
