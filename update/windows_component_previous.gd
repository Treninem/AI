extends RefCounted
## Pure codec for archived signed input. It never certifies local disk or a
## prior transaction; the native lease independently checks receipt/live/backup.
const Offer = preload("res://update/windows_component_offer.gd")
const Plan = preload("res://update/windows_component_plan.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")
const MAX_MANIFEST := 8 * 1024 * 1024
const MIN_SIGNATURE := 128
const MAX_SIGNATURE := 8192
const HEADER := 8
const MAX_RECORD := HEADER + MAX_MANIFEST + MAX_SIGNATURE

static func storage_key(target: String, nonce: String) -> String:
	return target + "-" + nonce if not Plan._version(target).is_empty() and Plan._hex(nonce, 64) else ""

static func encode(payload: PackedByteArray, signature: PackedByteArray) -> PackedByteArray:
	if payload.is_empty() or payload.size() > MAX_MANIFEST or signature.size() < MIN_SIGNATURE or signature.size() > MAX_SIGNATURE:
		return PackedByteArray()
	var blob := PackedByteArray()
	blob.resize(HEADER)
	blob.encode_u32(0, payload.size())
	blob.encode_u32(4, signature.size())
	blob.append_array(payload)
	blob.append_array(signature)
	return blob

static func reconstruct(blob: PackedByteArray, expected_target: String, expected_nonce: String, verify: Callable, expected_base := "") -> Dictionary:
	return reconstruct_authorization(blob, expected_target, expected_nonce, verify, expected_base).get("spec", {})

static func reconstruct_authorization(blob: PackedByteArray, expected_target: String, expected_nonce: String, verify: Callable, expected_base: String) -> Dictionary:
	if storage_key(expected_target, expected_nonce).is_empty() or not verify.is_valid() or blob.size() < HEADER or blob.size() > MAX_RECORD:
		return {}
	var body_len := blob.decode_u32(0)
	var sig_len := blob.decode_u32(4)
	if body_len <= 0 or body_len > MAX_MANIFEST or sig_len < MIN_SIGNATURE or sig_len > MAX_SIGNATURE or HEADER + body_len + sig_len != blob.size():
		return {}
	var payload := blob.slice(HEADER, HEADER + body_len)
	var signature := blob.slice(HEADER + body_len)
	var verified: Variant = verify.call(payload, signature)
	if not verified is bool or not verified:
		return {}
	var body := payload.get_string_from_utf8()
	if body.to_utf8_buffer() != payload:
		return {}
	var signed: Variant = JSON.parse_string(body)
	if not signed is Dictionary or signed.get("version") != expected_target or signed.get("channel", "stable") != "stable":
		return {}
	var base := expected_base
	if base.is_empty():
		if signed.has("windows_component_variants"):
			return {}
		var wrapper: Variant = signed.get("windows_components")
		if not wrapper is Dictionary or not wrapper.get("descriptor") is Dictionary:
			return {}
		var legacy: Variant = wrapper["descriptor"].get("base_version")
		if not legacy is String:
			return {}
		base = legacy
	var recipe := Offer.prepare(signed, base)
	if recipe.get("action") != "verify_installed_inventory":
		return {}
	var d: Dictionary = recipe["descriptor"]
	var old := Plan._parse_inventory(recipe["base_files"])
	var next := Plan._parse_inventory(d.get("files"))
	if old.is_empty() or next.is_empty() or old["keys"] != next["keys"] or next["sha256"] != d.get("target_inventory_sha256"):
		return {}
	var app_key := Offer.APP_PATH.to_lower()
	if not old["files"].has(app_key):
		return {}
	for key in old["keys"]:
		if key != app_key and old["files"][key] != next["files"][key]:
			return {}
	var before: Dictionary = old["files"][app_key]
	var after: Dictionary = next["files"][app_key]
	if before["path"] != Offer.APP_PATH or after["path"] != Offer.APP_PATH or before["sha256"] == after["sha256"] or before["size"] <= 0 or after["size"] <= 0:
		return {}
	var overlay: Variant = d.get("overlay")
	if not overlay is Dictionary:
		return {}
	var t := Transport.bind(d, {"mode": "components", "base_inventory_sha256": old["sha256"], "target_inventory_sha256": next["sha256"], "expected_overlay_sha256": overlay.get("sha256"), "expected_overlay_bytes": Plan._size(overlay.get("size"), Plan.MAX_TOTAL_BYTES)}, recipe.get("asset"), expected_target)
	if t.get("action") != "download_components" or t.get("asset", {}).get("parts", []).is_empty():
		return {}
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK or hash.update(payload) != OK:
		return {}
	return {"asset": t["asset"], "spec": {"manifest_sha256": hash.finish().hex_encode(), "base_version": base, "target_version": expected_target, "nonce": expected_nonce,
		"old_sha256": before["sha256"], "old_bytes": before["size"], "new_sha256": after["sha256"], "new_bytes": after["size"]}}

# Read-only lookup over a fixed set of transaction generations. Native Apply
# independently takes the lease and rechecks the exact journal and current EXE.
static func find_authentic_predecessor(executable: String, current: String, verify: Callable) -> Dictionary:
	if Plan._version(current).is_empty():
		return {}
	var exe := executable.replace("\\", "/").simplify_path()
	if not exe.is_absolute_path() or exe.get_file().to_lower() != "aurorafox.exe":
		return {}
	var install := exe.get_base_dir()
	var parent := install.get_base_dir()
	if parent.is_empty() or parent == install:
		return {}
	var tx := parent.path_join(".tq-upd-" + install.replace("/", "\\").to_lower().sha256_text().substr(0, 32))
	var result := {}
	for number in range(9):
		var g := tx if number == 0 else tx.path_join("generation-%04d" % number)
		if not DirAccess.dir_exists_absolute(g):
			break
		var committed := _bounded_file(g.path_join("committed.json"), 8192)
		var prepared := _bounded_file(g.path_join("prepared.json"), 8192)
		var restored := _bounded_file(g.path_join("restored.json"), 8192)
		var terminal := committed
		var was_restored := FileAccess.file_exists(g.path_join("restored.json"))
		if was_restored:
			if restored.is_empty() or FileAccess.file_exists(g.path_join("committed.json")):
				return {}
			terminal = restored
		if terminal.is_empty() or terminal != prepared:
			return {}
		var claim: Variant = JSON.parse_string(terminal.get_string_from_utf8())
		if not claim is Dictionary or claim.size() != 8 or not Plan._hex(claim.get("nonce"), 64) or not Plan._hex(claim.get("manifest"), 64):
			return {}
		if str(claim.get("live", "")).replace("\\", "/").to_lower() != exe.to_lower():
			return {}
		result = {}
		if (was_restored and claim.get("base") == current) or (not was_restored and claim.get("target") == current):
			var bytes := _bounded_file(g.path_join("signed-input.bin"), MAX_RECORD)
			if not claim.get("base") is String or not claim.get("target") is String:
				return {}
			result = reconstruct(bytes, claim["target"], claim["nonce"], verify, claim["base"])
			if result.is_empty() or result["manifest_sha256"] != claim["manifest"] or result["base_version"] != claim.get("base") or "%s:%s" % [result["old_bytes"], result["old_sha256"]] != claim.get("old") or "%s:%s" % [result["new_bytes"], result["new_sha256"]] != claim.get("new"):
				return {}
	return result

static func _bounded_file(path: String, limit: int) -> PackedByteArray:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var size := f.get_length()
	var bytes := f.get_buffer(size) if size > 0 and size <= limit else PackedByteArray()
	f.close()
	return bytes
