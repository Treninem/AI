extends RefCounted

# Current bundled desktop Qwen uses byte-based BPE with a fixed 4096
# context. UTF-8 bytes conservatively bound text tokens; reserve space
# for role/template framing and the normal generation budget. Never
# silently shorten system instructions or the current user request.
const MAX_INPUT_BYTES := 3200
const FRAMING_BASE := 128
const FRAMING_MESSAGE := 64

static func enabled() -> bool:
	return OS.get_name() in ["Windows", "Linux"]

static func text_bytes(value: String) -> int:
	return value.to_utf8_buffer().size()

static func cost(messages: Array) -> int:
	var total := FRAMING_BASE
	for message in messages:
		if not message is Dictionary or not message.get("content") is String:
			return MAX_INPUT_BYTES + 1
		total += FRAMING_MESSAGE + text_bytes(str(message.get("role", ""))) + text_bytes(message.content)
	return total

static func fits(messages: Array) -> bool:
	return cost(messages) <= MAX_INPUT_BYTES

static func refusal() -> Dictionary:
	return {
		"ok": false,
		"error": "Контекст запроса превышает безопасный предел локальной модели. Сократите запрос или разделите работу на части.",
		"failure_scope": "request_context_budget",
		"model_failure": false,
		"retryable": false
	}

static func clip_bytes(value: String, ceiling: int) -> String:
	if ceiling <= 0:
		return ""
	if text_bytes(value) <= ceiling:
		return value
	var lo := 0
	var hi := value.length()
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if text_bytes(value.left(mid)) <= ceiling:
			lo = mid
		else:
			hi = mid - 1
	return value.left(lo)
