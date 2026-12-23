extends RefCounted

const Budget = preload("res://scripts/local_prompt_context_budget.gd")
const Brand = preload("res://ui/display_brand.gd")
const CONTEXT_TOKENS := 4096
const TEMPLATE_SAFETY_TOKENS := 64
const UNLIMITED_MIN_REPLY := 128
# Transport/resource envelope, not an advertised model context size. A
# request beyond this cannot be counted without unbounded serialization.
const MAX_COUNT_BYTES := 512 * 1024
const MAX_OPTIONAL_RECORDS := 16

static func ordinary_direct(messages: Array) -> bool:
	var found := false
	for message in messages:
		if not message is Dictionary or not message.get("content") is String: return false
		if str(message.get("role","")) != "system": continue
		var text := str(message.content)
		var short := "[AURORA_DIRECT_CHAT] Ты %s. Ответь кратко на языке пользователя." % Brand.DISPLAY_NAME
		var extended := "[AURORA_DIRECT_CHAT_EXTENDED] Ты %s. Ответь на языке пользователя в полном запрошенном объёме, без лишних подробностей." % Brand.DISPLAY_NAME
		if (text.begins_with(short) or text.begins_with(extended)) and text.contains("В этом ответе нет инструментов."):
			found = true
	return found and not messages.is_empty() and str(messages.back().get("role","")) == "user"

static func supports_desktop_transport() -> bool:
	if OS.get_name() not in ["Windows","Linux"]: return false
	# Native plugin transport does not expose the exact HTTP tokenizer.
	if OS.get_name()=="Windows" and Engine.has_singleton("AuroraFoxRuntime"):
		var native = Engine.get_singleton("AuroraFoxRuntime")
		if native != null and native.has_method("chatLocal"): return false
	return true

static func can_defer(messages: Array) -> bool:
	return supports_desktop_transport() and ordinary_direct(messages) and Budget.cost(messages) <= MAX_COUNT_BYTES

# Only an internally-created, already-vetted knowledge note may be
# optional at transport admission. Never remove a user turn or a normal
# system instruction. Strip the private tag before calling the backend.
static func split_optional_knowledge(messages: Array) -> Dictionary:
	var full: Array = []
	var required: Array = []
	var optional_count := 0
	var ordinary := ordinary_direct(messages)
	for value in messages:
		if not value is Dictionary:
			full.append(value); required.append(value); continue
		var copy: Dictionary = value.duplicate(true)
		var optional := ordinary and str(copy.get("role",""))=="system" and bool(copy.get("_trenvoq_optional_knowledge",false)) and str(copy.get("content","")).begins_with("Дополнительная локальная база знаний %s. " % Brand.DISPLAY_NAME)
		copy.erase("_trenvoq_optional_knowledge")
		full.append(copy)
		if optional: optional_count += 1
		else: required.append(copy)
	return {"full":full,"required":required,"optional_count":optional_count}

static func admit(token_count: int, owner_output: int, context_tokens := CONTEXT_TOKENS) -> Dictionary:
	if token_count <= 0 or context_tokens <= TEMPLATE_SAFETY_TOKENS:
		return {"ok":false,"reason":"token_count_unavailable"}
	var remaining := context_tokens - TEMPLATE_SAFETY_TOKENS - token_count
	var reserved := UNLIMITED_MIN_REPLY if owner_output <= 0 else owner_output
	if remaining < reserved:
		return {"ok":false,"reason":"request_context_budget","input_tokens":token_count,"reserved_output":reserved,"context_tokens":context_tokens}
	# An unlimited owner setting is bounded only by the actual physical
	# remainder; never initiate context shifting to generate beyond it.
	return {"ok":true,"input_tokens":token_count,"reserved_output":reserved,"max_tokens":remaining if owner_output <= 0 else owner_output,"context_tokens":context_tokens}

static func _with_optional(required: Array, records: Array, count: int) -> Array:
	var result := required.duplicate(true)
	var at := maxi(0,result.size()-1)
	for i in range(count):
		result.insert(at+i,records[i].duplicate(true))
	return result

# Pure future packing planner: caller supplies already authorized complete
# records in priority order (current chat first), and a bounded exact counter.
# At most three counts; no partial record or modified mandatory message.
# This helper is not yet attached to the composer history/knowledge pipeline.
static func pack_complete_records(required: Array, records: Array, counter: Callable, owner_output: int, context_tokens := CONTEXT_TOKENS) -> Dictionary:
	if required.is_empty() or not counter.is_valid(): return {"ok":false}
	var bounded: Array = []
	var bytes := Budget.cost(required)
	for record in records:
		if bounded.size() >= MAX_OPTIONAL_RECORDS: break
		if not record is Dictionary or not record.get("content") is String: continue
		var record_cost := Budget.text_bytes(str(record.content))+Budget.FRAMING_MESSAGE
		if bytes+record_cost > MAX_COUNT_BYTES: continue
		bounded.append(record)
		bytes += record_cost
	var all := _with_optional(required,bounded,bounded.size())
	var full_tokens := int(counter.call(all))
	var full := admit(full_tokens,owner_output,context_tokens)
	var selected := bounded.size()
	var chosen := all
	var result := full
	var counts := 1
	if not full.get("ok",false):
		var required_tokens := int(counter.call(required))
		result = admit(required_tokens,owner_output,context_tokens)
		counts += 1
		chosen = required.duplicate(true)
		selected = 0
		if result.get("ok",false) and full_tokens > required_tokens and not bounded.is_empty():
			var available := context_tokens - TEMPLATE_SAFETY_TOKENS - int(result.reserved_output) - required_tokens
			var fraction := clampf(float(available)/float(full_tokens-required_tokens),0.0,1.0)
			var reduced := mini(bounded.size()-1,int(floor(bounded.size()*fraction)))
			if reduced > 0:
				var candidate := _with_optional(required,bounded,reduced)
				var trial := admit(int(counter.call(candidate)),owner_output,context_tokens)
				counts += 1
				if trial.get("ok",false):
					result = trial
					chosen = candidate
					selected = reduced
	var omitted := records.size()-selected
	result["messages"] = chosen
	result["selected_optional"] = selected
	result["omitted_optional"] = omitted
	result["count_calls"] = counts
	result["notice"] = "Часть дополнительных материалов не поместилась в контекст; исходный запрос сохранён полностью." if omitted > 0 else ""
	return result
