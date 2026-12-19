extends RefCounted
## Component success uses a different, derived location from the old ZIP flow.
## Do not accept an output path from the startup command line.
const Plan = preload("res://update/windows_component_plan.gd")

static func claim_path(args: PackedStringArray, version: String, executable: String) -> Dictionary:
	if args.size() not in [3, 4] or args[0] != "--trenvoq-component-ready" or args[1] != version or Plan._version(version).is_empty() or not Plan._hex(args[2], 64):
		return {}
	var exe := executable.replace("\\", "/").simplify_path()
	if not exe.is_absolute_path() or exe.get_file().to_lower() != "aurorafox.exe":
		return {}
	var install := exe.get_base_dir()
	var parent := install.get_base_dir()
	if parent.is_empty() or parent == install:
		return {}
	# Mirrors Open-TrenvoqComponentReplaceLease: canonical Windows separators.
	var id := install.replace("/", "\\").to_lower().sha256_text()
	var tx := parent.path_join(".tq-upd-" + id.substr(0, 32))
	if args.size() == 4:
		var allowed := PackedStringArray()
		for generation in range(1, 9):
			allowed.append("generation-%04d" % generation)
		if args[3] not in allowed:
			return {}
		tx = tx.path_join(args[3])
	return {"exe": exe, "dir": tx, "version": version, "nonce": args[2], "record": tx.path_join("prepared.json"),
		"receipt": tx.path_join("r-" + args[2].substr(0, 32) + ".ok")}

static func matches_record(claim: Dictionary, raw: String) -> bool:
	if raw.is_empty() or raw.to_utf8_buffer().size() > 8192:
		return false
	var record: Variant = JSON.parse_string(raw)
	if not record is Dictionary or record.size() != 8:
		return false
	return record.get("target") == claim.get("version") and record.get("nonce") == claim.get("nonce") and \
		str(record.get("live", "")).replace("\\", "/").to_lower() == str(claim.get("exe", "")).to_lower() and \
		Plan._hex(record.get("manifest"), 64)

static func prepare(args: PackedStringArray, version: String, executable: String) -> Dictionary:
	var claim := claim_path(args, version, executable)
	if claim.is_empty():
		return {}
	var input := FileAccess.open(claim["record"], FileAccess.READ)
	if input == null:
		return {}
	var matches := matches_record(claim, input.get_as_text()) if input.get_length() <= 8192 else false
	input.close()
	return claim if matches else {}
