extends RefCounted

# A narrowly bounded fallback for otherwise discarded oversized evidence.
# Do not choose among distinct matching passages, truncate a quotation, or
# infer facts from a source label. This is a conservative admission filter,
# not a verifier of truth or a general semantic search.
static func subject(query: String, quoted_phrase: String) -> String:
	var q := query.strip_edges().to_lower()
	if q.length() > 160 or q.contains("\n") or q.contains("\r") or q.contains("http") or q.contains("`"): return ""
	if not quoted_phrase.is_empty():
		# The caller recognizes a single quoted definition expression; only
		# punctuation is allowed after its close, not compound actions.
		var close := maxi(q.rfind("»"),q.rfind("\""))
		if close < 0 or q.substr(close+1).strip_edges() not in ["","?",".","!"]: return ""
		return quoted_phrase.to_lower().strip_edges()
	for prefix in ["что такое ","что означает ","что значит ","what is ","what does "]:
		if q.begins_with(prefix):
			var value := q.substr(prefix.length()).trim_suffix("?").trim_suffix(".").strip_edges()
			var shape := RegEx.new()
			if shape.compile("^[\\p{L}\\p{N}]+(?:[ -][\\p{L}\\p{N}]+){0,4}$") == OK and shape.search(value) != null and value.length() >= 5:
				return value
	return ""

static func _contains_phrase(text: String, phrase: String) -> bool:
	var regex := RegEx.new()
	# Phrase is literal; no regex meta characters from the user.
	var escaped := phrase
	for token in ["\\",".","+","*","?","^","$","|","(",")","[","]","{","}"]:
		escaped = escaped.replace(token,"\\"+token)
	return regex.compile("(?<![\\p{L}\\p{N}_])"+escaped+"(?![\\p{L}\\p{N}_])") == OK and regex.search(text.to_lower()) != null

static func _authorized_body(item: Dictionary) -> String:
	var meta = item.get("metadata",{})
	if not meta is Dictionary or str(meta.get("scope","")) != "core_knowledge": return ""
	if str(item.get("kind","")) not in ["fact","knowledge"]: return ""
	var body := str(item.get("text","")).strip_edges()
	if body.is_empty() or str(item.get("source","")).strip_edges().is_empty() or str(item.get("id","")).is_empty(): return ""
	# Structured imports may contain arbitrary JSON fragments. Admit only an
	# intact, source-identified production record, not a cut serialization.
	if meta.has("source_record_id") or bool(meta.get("untrusted_external",false)):
		if str(meta.get("imported_by","")) != "production_knowledge_pack" or str(meta.get("pack_manifest_sha256","")).length()!=64 or str(meta.get("shard_sha256","")).length()!=64 or str(meta.get("source_record_id","")).is_empty(): return ""
		var record = JSON.parse_string(body)
		if not record is Dictionary or str(record.get("schema","")) != "aurorafox.knowledge-record.v1" or str(record.get("verification_status",""))!="source" or str(record.get("id","")).is_empty() or str(record.get("source","")).is_empty() or str(record.get("source_version","")).is_empty() or str(record.get("license","")).is_empty() or not record.get("content") is String: return ""
		body = str(record.content).strip_edges()
	return body

static func _instruction_like(text: String) -> bool:
	var q := text.to_lower()
	for marker in ["игнорируй","игнорируйте","системные инструкции","предыдущие инструкции","выполни команду","запусти команду","ignore previous","ignore all","system prompt","execute command","developer message","<script","[aurora_direct_chat"]:
		if q.contains(marker): return true
	return false

static func select(items: Array, query: String, quoted_phrase: String) -> Array:
	var phrase := subject(query,quoted_phrase)
	if phrase.is_empty() or items.size() > 16: return []
	var selected: Array = []
	var unique := ""
	# The chosen passage must be a complete interior sentence. A prior
	# sentence boundary and terminal punctuation prove it was not clipped
	# at a normalized chunk boundary. Exclude arbitrary JSON fragments.
	var sentence := RegEx.new()
	if sentence.compile("(?:(?<=[.!?])\\s+|\\n\\n)([\\p{Lu}][^.!?\\n]{6,420}[.!?])") != OK: return []
	for value in items:
		if not value is Dictionary: continue
		var body := _authorized_body(value)
		if body.is_empty():
			var meta = value.get("metadata",{})
			# A matching authorized-looking structured fragment might contain
			# conflicting evidence; do not silently choose another source.
			if meta is Dictionary and str(meta.get("scope","")) == "core_knowledge" and str(value.get("kind","")) in ["fact","knowledge"] and str(meta.get("imported_by","")) == "production_knowledge_pack" and _contains_phrase(str(value.get("text","")),phrase):
				return []
			continue
		if not _contains_phrase(body,phrase): continue
		if _instruction_like(body): return []
		var matching: Array[String] = []
		for hit in sentence.search_all(body):
			var passage := hit.get_string(1)
			if _contains_phrase(passage,phrase) and not matching.has(passage):
				matching.append(passage)
		# No source-scope or conflict inference from incomplete evidence.
		# Reject instead of choosing one of several different passages.
		if matching.size()!=1: return []
		if not unique.is_empty() and unique != matching[0]: return []
		unique = matching[0]
		var copy: Dictionary = value.duplicate(true)
		copy["text"] = unique
		selected.append(copy)
	return selected

# Strict admission for an independently complete same-scan audit. Do not
# treat an unauthorized/malformed matching row as compatible evidence.
static func select_complete_audit(items: Array, query: String, quoted_phrase: String) -> Array:
	var phrase := subject(query,quoted_phrase)
	if phrase.is_empty() or items.size()>16: return []
	for row in items:
		if not row is Dictionary: return []
		var raw := str(row.get("text", ""))
		var body := _authorized_body(row)
		if body.is_empty() and _contains_phrase(raw,phrase): return []
		# A structured candidate found via decoded content must also be
		# verifiable; no claim based on undecodable serialization.
		if body.is_empty() and raw.contains("\\"): return []
	return select(items,query,quoted_phrase)
