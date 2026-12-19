extends RefCounted
## Pure plan for an already signature-verified Windows component descriptor.
## Does not verify signatures, inspect NTFS, download, extract, or install.
## An installed proof is produced ONLY by the future trusted scanner after
## streaming hashes over regular files without following reparse points.
## The helper must independently repeat that preflight before using this plan.

const SCHEMA := "trenvoq.windows.components.v1"
const MAX_FILES := 16384
const MAX_FILE_BYTES := 4294967296
const MAX_TOTAL_BYTES := 17179869184
const HEX := "0123456789abcdef"
const PATH_CHARS := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_."
const DEVICES := ["CON", "PRN", "AUX", "NUL", "COM0", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "LPT0", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]

static func _fallback(reason: String) -> Dictionary:
	# Leave assets.windows entirely to the existing full-package route.
	# This result never chooses or starts a full download.
	return {"mode": "legacy_full_required", "reason": reason}

static func _version(value: Variant) -> Array:
	if not value is String or value.length() > 35:
		return []
	var parts: PackedStringArray = value.split(".")
	if parts.size() != 4:
		return []
	var parsed: Array = []
	for p in parts:
		if p.is_empty() or p.length() > 8 or (p.length() > 1 and p.begins_with("0")):
			return []
		for c in p:
			if not "0123456789".contains(c):
				return []
		parsed.append(int(p))
	return parsed

static func _forward(base: Array, target: Array) -> bool:
	for i in range(base.size()):
		if base[i] != target[i]:
			return target[i] > base[i]
	return false

static func _hex(value: Variant, n: int) -> bool:
	if not value is String or value.length() != n:
		return false
	for c in value:
		if not HEX.contains(c):
			return false
	return true

static func _size(value: Variant, max_bytes: int) -> int:
	# Godot's JSON parser may present exact JSON integers as floats.
	if not (value is int or value is float) or not is_finite(float(value)):
		return -1
	if value < 0 or value > max_bytes or float(value) != floor(float(value)):
		return -1
	return int(value)

static func _path(path: Variant) -> bool:
	# Version 1 intentionally allows a conservative ASCII/NTFS-safe subset:
	# no OS normalization, backslashes, whitespace, drive/ADS or 8.3 aliases.
	if not path is String or path.is_empty() or path.length() > 240:
		return false
	for part: String in path.split("/"):
		if part.is_empty() or part.length() > 120 or part.ends_with(".") or part.begins_with("."):
			return false
		if part.get_slice(".", 0).to_upper() in DEVICES:
			return false
		for c in part:
			if not PATH_CHARS.contains(c):
				return false
	return true

static func _parse_inventory(raw: Variant) -> Dictionary:
	if not raw is Array or raw.is_empty() or raw.size() > MAX_FILES:
		return {}
	var by_key := {}
	var prefix_spellings := {}
	var total := 0
	for entry in raw:
		if not entry is Dictionary or entry.size() != 3:
			return {}
		var path: Variant = entry.get("path")
		var hash: Variant = entry.get("sha256")
		var length := _size(entry.get("size"), MAX_FILE_BYTES)
		if not _path(path) or not _hex(hash, 64) or length < 0:
			return {}
		var folded: String = path.to_lower()
		if by_key.has(folded):
			return {}
		total += length
		if total > MAX_TOTAL_BYTES:
			return {}
		by_key[folded] = {"path": path, "size": length, "sha256": hash}
		var pieces: PackedStringArray = path.split("/")
		var prefix := ""
		for i in range(pieces.size() - 1):
			prefix += ("/" if not prefix.is_empty() else "") + pieces[i]
			var key := prefix.to_lower()
			if prefix_spellings.has(key) and prefix_spellings[key] != prefix:
				return {}
			prefix_spellings[key] = prefix
	for prefix in prefix_spellings:
		if by_key.has(prefix):
			return {}
	var keys := by_key.keys()
	keys.sort()
	var canonical := PackedStringArray(["trenvoq.windows.inventory.v1"])
	for key in keys:
		var file: Dictionary = by_key[key]
		canonical.append("%s\t%d\t%s" % [file["path"], file["size"], file["sha256"]])
	return {"files": by_key, "keys": keys, "sha256": ("\n".join(canonical) + "\n").sha256_text()}

static func inventory_sha256(raw: Variant) -> String:
	return str(_parse_inventory(raw).get("sha256", ""))

static func plan(verified_descriptor: Dictionary, installed_proof: Dictionary, expected_target: String) -> Dictionary:
	if verified_descriptor.size() != 8 or verified_descriptor.get("schema") != SCHEMA or installed_proof.get("component_capable") != true or installed_proof.get("reparse_free") != true:
		return _fallback("unsupported_descriptor_or_local_proof")
	var base_version: Variant = verified_descriptor.get("base_version")
	var target_version: Variant = verified_descriptor.get("target_version")
	var base := _version(base_version)
	var target := _version(target_version)
	if base.is_empty() or target.is_empty() or base_version != installed_proof.get("version") or target_version != expected_target or not _forward(base, target):
		return _fallback("version_mismatch")
	if not _hex(verified_descriptor.get("target_commit"), 40):
		return _fallback("invalid_target_identity")
	var old := _parse_inventory(installed_proof.get("files"))
	var next := _parse_inventory(verified_descriptor.get("files"))
	if old.is_empty() or next.is_empty() or old["sha256"] != verified_descriptor.get("base_inventory_sha256") or next["sha256"] != verified_descriptor.get("target_inventory_sha256"):
		return _fallback("inventory_mismatch")
	var overlay: Variant = verified_descriptor.get("overlay")
	if not overlay is Dictionary or overlay.size() != 2 or not _hex(overlay.get("sha256"), 64):
		return _fallback("invalid_overlay")
	var overlay_bytes := _size(overlay.get("size"), MAX_TOTAL_BYTES)
	if overlay_bytes <= 0:
		return _fallback("invalid_overlay")
	var changes: Array = []
	var reuses: Array = []
	var deletes: Array = []
	var logical_bytes := 0
	var model_bytes := 0
	for key in next["keys"]:
		var to: Dictionary = next["files"][key]
		if old["files"].has(key):
			var from: Dictionary = old["files"][key]
			if from["path"] != to["path"]:
				return _fallback("case_only_change")
			if from["size"] == to["size"] and from["sha256"] == to["sha256"]:
				reuses.append(to)
				continue
		changes.append(to)
		logical_bytes += to["size"]
		if str(key).ends_with(".gguf"):
			model_bytes += to["size"]
	for key in old["keys"]:
		if not next["files"].has(key):
			deletes.append(old["files"][key]["path"])
	if changes.is_empty():
		return _fallback("empty_overlay")
	return {
		"mode": "components",
		"base_inventory_sha256": old["sha256"],
		"target_inventory_sha256": next["sha256"],
		"expected_overlay_bytes": overlay_bytes,
		"expected_overlay_sha256": overlay["sha256"],
		"changed_logical_bytes": logical_bytes,
		"changed_gguf_logical_bytes": model_bytes,
		"changed": changes, "reuse": reuses, "delete": deletes,
	}
