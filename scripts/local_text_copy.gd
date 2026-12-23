extends RefCounted
## Pure identity transform for one explicitly delimited, verbatim chat reply.
## No execution, normalization of the literal, filesystem, or network access.
const MAX_LITERAL := 2048
const MAX_PROMPT := MAX_LITERAL + 128
const OPEN := ["«", "“", '"', "`"]
const CLOSE := ["»", "”", '"', "`"]
const PREFIXES := [
	"повтори дословно", "повторите дословно", "повтори ровно", "повторите ровно",
	"повтори без изменений", "повторите без изменений",
	"ответь дословно", "ответьте дословно", "ответь ровно", "ответьте ровно",
	"выведи дословно", "выведите дословно", "выведи ровно", "выведите ровно",
	"repeat exactly", "repeat verbatim", "reply exactly"
]
const SUBJECTS := ["", " строку", " фразу", " текст", " слово", " the string", " the text"]
const TAILS := ["", ".", "!", "ничего больше", "ничего больше.", ". ничего больше", ". ничего больше.", "! ничего больше", "! ничего больше.", "nothing else", "nothing else.", ". nothing else", ". nothing else."]

static func try_copy(prompt: String) -> Dictionary:
	if prompt.is_empty() or prompt.length() > MAX_PROMPT or prompt.contains("\n") or prompt.contains("\r"):
		return {}
	var q := prompt.strip_edges()
	var start := -1
	var delimiter := -1
	for i in q.length():
		if q[i] in OPEN:
			start = i
			delimiter = OPEN.find(q[i])
			break
	if start <= 0 or delimiter < 0:
		return {}
	var prefix := q.left(start).strip_edges().to_lower()
	if prefix.ends_with(":"):
		prefix = prefix.left(prefix.length()-1).strip_edges()
	var allowed := false
	for command in PREFIXES:
		for subject in SUBJECTS:
			if prefix == command + subject:
				allowed = true
	if not allowed:
		return {}
	var end := q.find(CLOSE[delimiter], start+1)
	if end <= start+1:
		return {}
	var literal := q.substr(start+1,end-start-1)
	if literal.length() > MAX_LITERAL or literal.strip_edges().is_empty():
		return {}
	# Multiple/nested delimiters, ambiguous escaping, Markdown fencing and
	# nonprinting controls are deliberately not handled by this narrow route.
	for ch in literal:
		if ch in OPEN or ch in CLOSE or ch == "\\" or ch.unicode_at(0) < 32 or ch.unicode_at(0) == 127:
			return {}
	var tail := q.substr(end+1).strip_edges().to_lower()
	if tail not in TAILS:
		return {}
	return {"ok":true,"answer":literal}
