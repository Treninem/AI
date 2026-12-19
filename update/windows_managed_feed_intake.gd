extends RefCounted
## Pure coordinator: expected_latest must come from the newest authoritative
## stable check, not from the untrusted envelope. A signature is not freshness.
const Managed = preload("res://update/windows_managed_latest_plan.gd")
const Previous = preload("res://update/windows_component_previous.gd")
const Plan = preload("res://update/windows_component_plan.gd")
const MAX_DEPTH := 32
var _instance := Crypto.new().generate_random_bytes(32).hex_encode()
var _serial := 0
var _expected := ""
var _channel := ""
var _pending := false
var _selected := {}

func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}

func begin_authoritative_check(requested_channel: String) -> int:
	_serial += 1
	_expected = ""
	_channel = requested_channel
	_selected.clear()
	_pending = not _instance.is_empty() and _channel == "stable"
	return _serial if _pending else -1

func confirm_authoritative_latest(attempt: int, expected_latest: String) -> bool:
	if not _pending or attempt != _serial or not _expected.is_empty() or Plan._version(expected_latest).is_empty():
		return false
	_expected = expected_latest
	return true

func fail_authoritative_check(attempt: int) -> void:
	if attempt == _serial:
		invalidate()

func invalidate() -> void:
	_serial += 1
	_pending = false
	_selected.clear()

func _space(c: String) -> bool:
	return c == " " or c == "\t" or c == "\n" or c == "\r"

# Guard against duplicate/case-aliased keys and ambiguous JSON before reuse by
# native consumers. Godot's parser still performs grammar and type validation.
func _unambiguous_json(s: String) -> bool:
	var frames: Array = []
	var last := ""
	var i := 0
	while i < s.length():
		var c := s[i]
		if _space(c):
			i += 1
			continue
		if c == "{":
			frames.append({})
		elif c == "[":
			frames.append(null)
		elif c == "}" or c == "]":
			if frames.is_empty() or last == "," or (c == "}" and not frames[-1] is Dictionary) or (c == "]" and frames[-1] != null):
				return false
			frames.pop_back()
		elif c == '"':
			var start := i
			i += 1
			var closed := false
			while i < s.length():
				if s.unicode_at(i) < 32:
					return false
				if s[i] == "\\":
					i += 1
					if i >= s.length() or s.unicode_at(i) < 32:
						return false
				elif s[i] == '"':
					closed = true
					break
				i += 1
			if not closed:
				return false
			var after := i + 1
			while after < s.length() and _space(s[after]):
				after += 1
			if after < s.length() and s[after] == ":":
				if frames.is_empty() or not frames[-1] is Dictionary:
					return false
				var key: Variant = JSON.parse_string(s.substr(start, i - start + 1))
				if not key is String:
					return false
				var folded: String = key.to_lower()
				if frames[-1].has(folded):
					return false
				frames[-1][folded] = true
		if frames.size() > MAX_DEPTH:
			return false
		last = c
		i += 1
	return frames.is_empty()

func _inspect(raw: PackedByteArray, sig: PackedByteArray, verify: Callable, proof: Dictionary) -> Dictionary:
	if raw.is_empty() or raw.size() > Previous.MAX_MANIFEST or sig.size() < Previous.MIN_SIGNATURE or sig.size() > Previous.MAX_SIGNATURE or not verify.is_valid():
		return _fail("invalid_envelope_bounds")
	var authenticated: Variant = verify.call(raw.duplicate(), sig.duplicate())
	if not authenticated is bool or not authenticated:
		return _fail("invalid_signature")
	var text := raw.get_string_from_utf8()
	if text.to_utf8_buffer() != raw or not _unambiguous_json(text):
		return _fail("ambiguous_signed_json")
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary or parsed.get("channel") != _channel or parsed.get("version") != _expected or Plan._size(parsed.get("schema_version"), 2) != 2 or not parsed.get("windows_managed") is Dictionary:
		return _fail("not_checked_signed_latest")
	var selection := Managed.plan_verified_latest(parsed, proof)
	if selection.get("action") != "managed_direct":
		return _fail(str(selection.get("reason", "no_managed_latest")))
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK or hash.update(raw) != OK:
		return _fail("cannot_bind_checked_bytes")
	return {"ok": true, "manifest_sha256": hash.finish().hex_encode(), "plan": selection}

func accept_authoritative_response(attempt: int, raw: PackedByteArray, sig: PackedByteArray,
		verify: Callable, local_proof: Dictionary) -> Dictionary:
	if not _pending or attempt != _serial or _expected.is_empty():
		return _fail("stale_or_consumed_response")
	_pending = false
	var proof := local_proof.duplicate(true)
	var inspected := _inspect(raw, sig, verify, proof)
	if not inspected.get("ok", false):
		return inspected
	# Defensive check: a verifier callback must not re-enter begin/accept.
	if attempt != _serial:
		return _fail("authoritative_check_changed")
	var plan: Dictionary = inspected["plan"]
	var plan_id := JSON.stringify(plan, "", true).sha256_text()
	var digest: String = inspected["manifest_sha256"]
	var lease := ("trenvoq-managed-intake-v2\n%s\n%d\n%s\n%s\n%s\n%s" % [
		_instance, attempt, _channel, _expected, digest, plan_id]).sha256_text()
	_selected = {"lease": lease, "raw": raw.duplicate(), "signature": sig.duplicate(), "manifest_sha256": digest,
		"plan_id": plan_id, "plan": plan.duplicate(true), "cache_proof": proof.get("verified_cache", {})}
	return {"ok": true, "lease": lease, "manifest_sha256": digest, "plan": plan.duplicate(true)}

func is_current(lease: String) -> bool:
	return not _pending and not _selected.is_empty() and Plan._hex(lease, 64) and _selected["lease"] == lease

func reauthorize_for_stage(lease: String, fresh_local_proof: Dictionary, verify: Callable) -> Dictionary:
	if not is_current(lease):
		return _fail("stale_selection")
	var proof := fresh_local_proof.duplicate(true)
	# New cache entries written by the authorized download must not change its
	# plan. The native storage/lease must reverify each original cache witness.
	proof["verified_cache"] = _selected["cache_proof"].duplicate(true)
	var checked := _inspect(_selected["raw"], _selected["signature"], verify, proof)
	if not is_current(lease):
		return _fail("stale_selection")
	if not checked.get("ok", false) or checked["manifest_sha256"] != _selected["manifest_sha256"] or JSON.stringify(checked["plan"], "", true).sha256_text() != _selected["plan_id"]:
		_selected.clear()
		return _fail("checked_plan_no_longer_valid")
	return {"ok": true, "lease": lease, "latest": _expected, "channel": _channel,
		"manifest_sha256": checked["manifest_sha256"], "raw": _selected["raw"].duplicate(),
		"signature": _selected["signature"].duplicate(), "plan": checked["plan"].duplicate(true)}
