extends RefCounted
## Exact legacy startup or independently verified native committed handoff.
## Probation, foreign providers, paths and on-disk readyness never admit Main.
enum Admission { UNDECIDED, LEGACY_ROOT, HOLD, OWNED_COMMITTED }
const NATIVE_CLASS := "TrenvoqWindowsManagedNative"
const COMMITTED_CLAIM := &"owned_generation_startup_state"
const ROOT_ABSENCE_PROBE := &"probe_ordinary_root_no_selector"
const NATIVE_COMMITTED := 3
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
	return _decision == Admission.LEGACY_ROOT or (
		_decision == Admission.OWNED_COMMITTED and _native_committed())

static func _measure() -> Admission:
	var installed_image := OS.get_executable_path().replace("\\", "/")
	if OS.has_feature(SECONDARY_FEATURE) or _reserved_path(installed_image):
		if not _exact_generation_slot(installed_image):
			return Admission.HOLD
		return Admission.OWNED_COMMITTED if _native_committed() else Admission.HOLD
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
	# The native managed workspace does not live beside AuroraFox.exe.
	# Require positive evidence that its exact selector is absent. This is
	# an additional refusal condition, not a way to restore or activate.
	if not _native_root_selector_absent():
		return Admission.HOLD
	# Stock04's same-PID v1 handoff still performs its existing receipt.
	return Admission.LEGACY_ROOT

static func _native_root_selector_absent() -> bool:
	if not Engine.has_singleton(NATIVE_CLASS) or not ClassDB.class_exists(NATIVE_CLASS):
		return false
	var provider := Engine.get_singleton(NATIVE_CLASS)
	if provider == null or provider.get_class() != NATIVE_CLASS or provider.get_script() != null:
		return false
	if not ClassDB.class_has_method(NATIVE_CLASS, ROOT_ABSENCE_PROBE, true):
		return false
	var verified: Variant = provider.call(ROOT_ABSENCE_PROBE)
	return typeof(verified) == TYPE_BOOL and verified == true

static func _native_committed() -> bool:
	# A no-argument native endpoint must independently prove exact current
	# process, immutable signed EXE, original owner lease and durable commit.
	# Until such an issuer exists and the real provider is enabled, HOLD.
	if not Engine.has_singleton(NATIVE_CLASS) or not ClassDB.class_exists(NATIVE_CLASS):
		return false
	var provider := Engine.get_singleton(NATIVE_CLASS)
	if provider == null or provider.get_class() != NATIVE_CLASS or provider.get_script() != null:
		return false
	if not ClassDB.class_has_method(NATIVE_CLASS, COMMITTED_CLAIM, true):
		return false
	var enabled: Variant = provider.call(&"managed_update_ready")
	if typeof(enabled) != TYPE_BOOL or not enabled:
		return false
	var state: Variant = provider.call(COMMITTED_CLAIM)
	return typeof(state) == TYPE_INT and state == NATIVE_COMMITTED

static func _exact_generation_slot(image: String) -> bool:
	if not image.is_absolute_path() or image.get_file() != "AuroraFox.exe":
		return false
	var dir := image.get_base_dir()
	var slot := dir.get_file()
	if slot.length() != 27 or not slot.begins_with("generation-"):
		return false
	var number := slot.substr(11)
	if number == "0000000000000000":
		return false
	for c in number:
		if c < "0" or c > "9":
			return false
	return dir.get_base_dir().get_file() == STORE_NAME

static func _reserved_path(image: String) -> bool:
	if not image.is_absolute_path() or image.get_base_dir().is_empty():
		return true
	for part in image.split("/", false):
		if part.to_lower() == STORE_NAME:
			return true
	return false
