extends RefCounted
## Pure identity transform for one explicitly delimited, verbatim chat reply.
## No execution, normalization of the literal, filesystem, or network access.
const MAX_LITERAL := 2048
const MAX_PROMPT := MAX_LITERAL + 128
const OPEN := ["«", "“", '"', "`"]
const CLOSE := ["»", "”", '"', "`"]
const EXACTNESS := ["дословно", "ровно", "точно", "буквально", "без изменений", "буква в букву", "символ в символ"]
const COPY_VERBS := ["повтори", "повторите", "воспроизведи", "воспроизведите", "ответь", "ответьте", "выведи", "выведите", "скопируй", "скопируйте"]
const SUBJECTS := ["", " строку", " фразу", " текст", " слово", " сообщение", " следующую строку", " следующую фразу", " следующий текст", " эту строку", " эту фразу", " этот текст"]
const ENGLISH_PREFIXES := ["repeat exactly", "repeat verbatim", "reply exactly"]
const ENGLISH_SUBJECTS := ["", " the string", " the text"]
const TAILS := ["", ".", "!", "ничего больше", "ничего больше.", ". ничего больше", ". ничего больше.", "! ничего больше", "! ничего больше.", "nothing else", "nothing else.", ". nothing else", ". nothing else."]

static func _copy_prefix(prefix: String) -> bool:
	var q := prefix.strip_edges().to_lower()
	if q.ends_with(":"):
		q = q.left(q.length()-1).strip_edges()
	for verb in COPY_VERBS:
		for exactness in EXACTNESS:
			for subject in SUBJECTS:
				if q == verb + " " + exactness + subject or q == exactness + " " + verb + subject:
					return true
	for verb in ENGLISH_PREFIXES:
		for subject in ENGLISH_SUBJECTS:
			if q == verb + subject:
				return true
	return false

static func _preservation_tail(tail: String) -> bool:
	var q := tail.strip_edges().to_lower()
	if q in TAILS:
		return true
	# A second NEGATIVE imperative may only forbid correction of the literal.
	# Full anchoring prevents any extra action, explanation, or destination.
	var pattern := RegEx.new()
	var verbs := "(?:исправляй(?:те)?|меняй(?:те)?|изменяй(?:те)?|корректируй(?:те)?|редактируй(?:те)?|добавляй(?:те)?|убирай(?:те)?)"
	var objects := "(?:ничего|текст|буквы|слова|символы|цифры|регистр|опечатки|опечаток|ошибки|ошибок|орфографию|пунктуацию|форматирование|знаки препинания)"
	var preserve := "(?:не\\s+"+verbs+"(?:\\s+"+objects+")?|ничего\\s+не\\s+"+verbs+"|без\\s+(?:исправлений|изменений)|никаких\\s+(?:исправлений|изменений)|ничего\\s+больше)"
	if pattern.compile("^(?:[,!.]\\s*)?(?:и\\s+)?"+preserve+"[.!]?$") != OK:
		return false
	return pattern.search(q) != null

static func _valid_literal(literal: String) -> bool:
	if literal.length() > MAX_LITERAL or literal.strip_edges().is_empty():
		return false
	for ch in literal:
		if ch in OPEN or ch in CLOSE or ch == "\\" or ch.unicode_at(0) < 32 or ch.unicode_at(0) == 127:
			return false
	return true

static func _try_simple_colon(q: String) -> Dictionary:
	# A colon is a delimiter only in a narrow simple-text grammar. Consume
	# exactly one conventional separator space; all other payload bytes,
	# including leading/trailing spaces, are data. Never strip the payload.
	var split_at := q.find(":")
	if split_at <= 0 or not _copy_prefix(q.left(split_at)):
		return {}
	var literal := q.substr(split_at+1)
	if literal.begins_with(" "):
		literal = literal.substr(1)
	if not _valid_literal(literal) or literal.length() > 128:
		return {}
	# No punctuation, quotes, code, escapes, or compound sentence delimiters.
	# Keep this low-risk route to a short plain phrase / opaque identifier.
	var plain := RegEx.new()
	if plain.compile("^[\\p{L}\\p{N}\\p{M} _-]+$") != OK or plain.search(literal) == null:
		return {}
	if literal.split(" ",false).size() > 8:
		return {}
	var action := RegEx.new()
	if action.compile("(?:^|\\s)(?:затем|потом|далее|следом|после|и|а|или|но|then|also|and|or|but|сделай(?:те)?|опубликуй(?:те)?|покажи(?:те)?|проверь(?:те)?|положи(?:те)?|размести(?:те)?|перешли(?:те)?|выполни(?:те)?|создай(?:те)?|сохрани(?:те)?|отправь(?:те)?|переведи(?:те)?|объясни(?:те)?|исправь(?:те)?|исправляй(?:те)?|меняй(?:те)?|добавь(?:те)?|напиши(?:те)?|загрузи(?:те)?|открой(?:те)?|запусти(?:те)?|удали(?:те)?|редактируй(?:те)?|скопируй(?:те)?|повтори(?:те)?|не|больше|execute|send|save|translate|explain|upload|delete|correct|change)(?:$|\\s)") != OK or action.search(literal.to_lower()) != null:
		return {}
	var destination := RegEx.new()
	if destination.compile("(?:^|\\s)(?:в\\s+(?:файл|буфер обмена|чат|папку)|на\\s+(?:сайт|сервер)|to\\s+(?:the\\s+)?(?:clipboard|file|server))(?:$|\\s)") != OK or destination.search(literal.to_lower()) != null:
		return {}
	return {"ok":true,"answer":literal}

static func try_copy(prompt: String) -> Dictionary:
	if prompt.is_empty() or prompt.length() > MAX_PROMPT or prompt.contains("\n") or prompt.contains("\r"):
		return {}
	var q := prompt.strip_edges(true,false)
	var start := -1
	var delimiter := -1
	for i in q.length():
		if q[i] in OPEN:
			start = i
			delimiter = OPEN.find(q[i])
			break
	if start < 0:
		return _try_simple_colon(q)
	if start == 0 or delimiter < 0 or not _copy_prefix(q.left(start)):
		return {}
	var end := q.find(CLOSE[delimiter],start+1)
	if end <= start+1:
		return {}
	var literal := q.substr(start+1,end-start-1)
	if not _valid_literal(literal) or not _preservation_tail(q.substr(end+1)):
		return {}
	return {"ok":true,"answer":literal}
