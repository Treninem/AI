extends RefCounted
## Experimental retrieval-only helper. It MUST receive the active chat's prior
## user/assistant turns, not global memory, external sources or attachments.
## Never rewrites user text, declares an alias true, or generates an answer.
const MAX_HISTORY := 32
const MAX_USER_TURNS := 12
const MAX_TASK := 220
const MAX_NOTE := 240
const MAX_SCAN_CHARS := 800
const MAX_MATCH_NOTES := 3
const MAX_EVIDENCE_CHARS := 600
const BLOCKED_QUERY := ["дословно","буквально","повтори","переведи","перепиши","исправь","опечатк","орфограф","пунктуац","форматирован","код","функци","программ","python","javascript","gdscript","sql","c++","c#","скрипт","терминал","выполн","запуск","сохран","команд","сгенер","перепис","перевод","произнош","пишется","написание","файл","репозитор","интернет","сайт","http","открой","найди","отправь","запусти","скачай","сохрани","установ","выполни","удали","перейди","сделай"]
const BLOCKED_NOTE := ["ответь","ответьте","скажи","скажи мне","напиши","сгенерируй","выполни","запусти","отправь","игнорируй","не следуй","system:","assistant:","developer:","<|system|>","```"]

static func _has(s: String, pattern: String) -> bool:
	var regex:=RegEx.new()
	return regex.compile(pattern)==OK and regex.search(s)!=null

static func _labels(text: String) -> Array:
	var regex:=RegEx.new()
	if regex.compile("«([А-Яа-яЁё]{5,24})»|\"([А-Яа-яЁё]{5,24})\"")!=OK:
		return []
	var labels: Array=[]
	for m in regex.search_all(text):
		var raw:=m.get_string(1) if not m.get_string(1).is_empty() else m.get_string(2)
		labels.append({"label":raw,"normalized":raw.to_lower(),"start":m.get_start(),"end":m.get_end()})
	return labels

static func _single_quote_shape(text: String) -> bool:
	return (text.count("«")==1 and text.count("»")==1 and text.count('"')==0) or (text.count('"')==2 and text.count("«")==0 and text.count("»")==0)

static func _retrospective_query(task: String, route: String) -> bool:
	if route!="answer" or task.length()>MAX_TASK or task.contains("\n") or task.contains("\r") or task.contains(";"):
		return false
	var q:=task.strip_edges().to_lower()
	for marker in BLOCKED_QUERY:
		if q.contains(marker):return false
	if not _single_quote_shape(q):
		return false
	if not _has(q,"^(?:пожалуйста,?\\s+)?(?:напомни(?:те)?|скажи(?:те)?|что|какой|какая|какое|какие|как|где|когда|сколько)(?:$|[^\\p{L}])"):
		return false
	return _has(q,"(?:в этой беседе|по этой беседе|в данной беседе|в начале беседы|в этом чате|ранее|раньше|в начале|я\\s+(?:писал[а]?|говорил[а]?|сообщал[а]?|сообщил[а]?|назвал[а]?|указал[а]?))")

static func _declaration(content: String, label: Dictionary) -> bool:
	if content.length()>MAX_NOTE or content.contains("\n") or content.contains("\r") or content.contains("?") or content.contains(";") or not _single_quote_shape(content):
		return false
	var lower:=content.to_lower()
	for marker in BLOCKED_NOTE:
		if lower.contains(marker):return false
	var before:=content.left(int(label.start)).strip_edges().to_lower()
	if not _has(before,"(?:^|[^\\p{L}])(?:объект|персонаж|образец|устройство|система|элемент|жетон|карточка|модель|книга|станция|маяк|сигнал|метка|модуль|значок|маркер|экспонат)$"):
		return false
	var after:=content.substr(int(label.end)).strip_edges().to_lower()
	return after.length()>=5 and _has(after,"(?:имеет|носит|равен|равна|равно|назван|цвет|номер|код|значение|метка|содержит|светит|сделан|состоит|выбран|стоит|был|стала|теперь|—|:)")

# Only interior adjacent swap or accidental repeated interior character.
# No substitutions, first/last-letter edits or morphological normalization.
static func _mechanical(a: String,b: String) -> bool:
	if a==b:return false
	if a.length()==b.length():
		var changes: Array[int]=[]
		for i in a.length():
			if a[i]!=b[i]:
				changes.append(i)
				if changes.size()>2:return false
		return changes.size()==2 and changes[0]>0 and changes[1]<a.length()-1 and changes[1]==changes[0]+1 and a[changes[0]]==b[changes[1]] and a[changes[1]]==b[changes[0]]
	if absi(a.length()-b.length())!=1:return false
	var longer:=a if a.length()>b.length() else b
	var shorter:=b if a.length()>b.length() else a
	for i in range(1,longer.length()-2):
		if longer[i]==longer[i+1] and longer.left(i)+longer.substr(i+1)==shorter:
			return true
	return false

static func select(task: String, source: Array, baseline_notes: Array, route: String) -> Dictionary:
	if source.is_empty() or source.size()>MAX_HISTORY or not _retrospective_query(task,route):
		return {"status":"unchanged","notes":[]}
	var query_labels:=_labels(task)
	if query_labels.size()!=1:return {"status":"unchanged","notes":[]}
	var requested: Dictionary=query_labels[0]
	var all_labels: Dictionary={}
	var declared: Dictionary={}
	var user_count:=0
	for i in source.size():
		var item=source[i]
		if not item is Dictionary or str(item.get("role",""))!="user":
			continue
		user_count+=1
		if user_count>MAX_USER_TURNS:return {"status":"incomplete","notes":[]}
		var content:=str(item.get("content",""))
		if content.length()>MAX_SCAN_CHARS:return {"status":"incomplete","notes":[]}
		# Protect an already used exact label even when the previous user did
		# not quote it. This is only an exclusion, not a fuzzy unquoted alias.
		if _has(content.to_lower(),"(?:^|[^\\p{L}])"+str(requested.normalized)+"(?:$|[^\\p{L}])"):
			return {"status":"exact_existing","notes":[]}
		var labels:=_labels(content)
		for label in labels:
			var key:=str(label.normalized)
			all_labels[key]=true
			if _declaration(content,label):
				if not declared.has(key):declared[key]=[]
				declared[key].append({"index":i+1,"label":label.label,"content":content})
	# Exact earlier spelling (even in a non-declaration) wins. Never
	# reinterpret a known proper name as another label.
	var q:=str(requested.normalized)
	if all_labels.has(q):return {"status":"exact_existing","notes":[]}
	var possible:Array[String]=[]
	for key in all_labels.keys():
		if _mechanical(q,str(key)):possible.append(str(key))
	if possible.size()!=1:
		return {"status":"ambiguous" if possible.size()>1 else "unchanged","notes":[]}
	var key:=possible[0]
	if not declared.has(key):return {"status":"unchanged","notes":[]}
	var records:Array=declared[key]
	if records.size()>MAX_MATCH_NOTES:return {"status":"incomplete","notes":[]}
	var notes:Array[String]=[]
	var total:=0
	var missing:=0
	for record in records:
		# Exact prior raw user declaration, not a paraphrase or synthetic fact.
		var note: String="%d. %s" % [record.index,record.content]
		total+=note.length()
		if total>MAX_EVIDENCE_CHARS:return {"status":"incomplete","notes":[]}
		notes.append(note)
		var present:=false
		for old in baseline_notes:
			if str(old).contains(str(record.content)):
				present=true;break
		if not present:missing+=1
	if missing==0:return {"status":"already_present","notes":[]}
	return {"status":"possible_reference","requested":requested.label,"earlier_label":records[0].label,"notes":notes,"missing_count":missing}

# Return chronological matching notes first, retaining all other existing
# notes and not mutating the caller's arrays. No prompt/user rewrite.
static func prioritize(existing: Array, selection: Dictionary) -> Array:
	if selection.get("status","")!="possible_reference":return existing.duplicate()
	var ordered:Array=selection.get("notes",[]).duplicate()
	for note in existing:
		var duplicate:=false
		for prior in ordered:
			if str(note)==str(prior):
				duplicate=true;break
		if not duplicate:ordered.append(note)
	return ordered
