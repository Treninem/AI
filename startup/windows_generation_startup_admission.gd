extends RefCounted
## Windows installed startup boundary. This slice deliberately has NO positive
## secondary admission. Only a future in-process native adapter may grant it.
## Environment, command-line flags, readiness files and path strings never
## authorize a secondary process. The fixed path/feature checks can only deny.

enum Admission { UNDECIDED, LEGACY_ROOT, HOLD }
const SECONDARY_FEATURE := "trenvoq_generation_secondary"
const STORE_NAME := ".tq-generations"
const RESERVED_NAMES := [STORE_NAME, "active", "owner.lease"]
const HOLD_EXIT := 78
static var _decision := Admission.UNDECIDED

static func allows_product_services() -> bool:
	# Leave non-Windows and Godot development/tool runs alone. The Windows
	# exported template cannot become an editor via user arguments.
	if not OS.has_feature("windows") or OS.has_feature("editor"):
		return true
	if _decision == Admission.UNDECIDED:
		_decision = _measure()
	return _decision == Admission.LEGACY_ROOT

static func _measure() -> Admission:
	# This feature is baked into future generation secondary exports. It
	# remains a denial even if that executable is copied or renamed.
	if OS.has_feature(SECONDARY_FEATURE):
		return Admission.HOLD
	var installed_image := OS.get_executable_path().replace("\\", "/")
	if _reserved_path(installed_image):
		return Admission.HOLD
	# Read names only, never pointer contents, user://, or claims from disk.
	# An unreadable root cannot establish absence of reserved v2 state.
	var root := installed_image.get_base_dir()
	var dir := DirAccess.open(root)
	if dir == null:
		return Admission.HOLD
	dir.include_hidden = true
	if dir.list_dir_begin() != OK:
		return Admission.HOLD
	var entry := dir.get_next()
	while not entry.is_empty():
		if entry.to_lower() in RESERVED_NAMES:
			dir.list_dir_end()
			return Admission.HOLD
		entry = dir.get_next()
	dir.list_dir_end()
	# Stock04's exact same-PID v1 handoff is unchanged: the Main scene
	# will perform its existing receipt checks. Absence of v2 is not a
	# receipt, proof, or shortcut for that existing mechanism.
	return Admission.LEGACY_ROOT

static func _reserved_path(image: String) -> bool:
	if not image.is_absolute_path() or image.get_base_dir().is_empty():
		return true
	for part in image.split("/", false):
		if part.to_lower() == STORE_NAME:
			return true
	return false
