extends RefCounted
## Pure, inactive policy. Facts must come from native, handle-bound verification
## performed under one held admission lease. Never build them from argv, env, or
## a manifest merely read from disk. This module does not open or modify anything.

const Boot = preload("res://update/windows_generation_boot_policy.gd")
const EXE := "AuroraFox.exe"
const GENERATION_DIR := ".tq-generations"
const MODEL_RELATIVE := "core_runtime/engine/aurorafox-core.gguf"
const MODEL_LENGTH := 1282439264
const MODEL_SHA256 := "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"

enum Slot { UNKNOWN, ROOT_05, PREVIOUS, TARGET }

class OpenImage extends RefCounted:
	# Adapter obtains these from open native handles, not unprocessed user paths.
	var final_path := ""
	var volume_id := ""
	var file_id := ""
	var length: int = 0
	var sha256 := ""

class ImagePin extends RefCounted:
	# Authenticated local install policy or signed generation inventory.
	var slot := Slot.UNKNOWN
	var generation_name := ""
	var length: int = 0
	var sha256 := ""

class Evidence extends RefCounted:
	var lifecycle: Boot.Evidence
	var pinned_root_final_path := ""
	var pinned_root_volume_id := ""
	var pinned_root_file_id := ""
	var observed_root_final_path := ""
	var observed_root_volume_id := ""
	var observed_root_file_id := ""
	var observed_image: OpenImage
	var expected_image: ImagePin
	# All pin, root, generation parent and running executable proof derives from
	# one held lease + handle walk with reparse denial, verified install owner/ACL.
	var installation_handle_chain_verified := false
	var image_handle_matches_running_process := false
	var image_pin_authenticated := false
	# Separate model read-only proof; never accept an outcome from path existence.
	var shared_model_handle_chain_verified := false
	var verified_model: OpenImage

static func resolve(e: Evidence) -> Dictionary:
	if e == null or e.lifecycle == null or e.observed_image == null or e.expected_image == null:
		return {}
	if not e.installation_handle_chain_verified or not e.image_handle_matches_running_process or not e.image_pin_authenticated:
		return {}
	var root := e.pinned_root_final_path
	if not _safe_canonical_root(root) or root != e.observed_root_final_path:
		return {}
	var volume := e.pinned_root_volume_id
	if volume.is_empty() or volume != e.observed_root_volume_id or not root.begins_with(volume + "/"):
		return {}
	if e.pinned_root_file_id.is_empty() or e.pinned_root_file_id != e.observed_root_file_id:
		return {}
	var decision := Boot.decide(e.lifecycle)
	var action := int(decision.get("action", Boot.Action.HOLD))
	var pin := e.expected_image
	var image := e.observed_image
	if not _valid_slot(action, e.lifecycle, pin.slot):
		return {}
	if not _valid_sha(pin.sha256) or pin.length <= 0 or pin.length != image.length or pin.sha256 != image.sha256:
		return {}
	if image.volume_id != volume or image.file_id.is_empty():
		return {}
	var generation_root := root
	if pin.slot == Slot.ROOT_05:
		if not pin.generation_name.is_empty():
			return {}
	else:
		if not _valid_generation_name(pin.generation_name):
			return {}
		generation_root += "/" + GENERATION_DIR + "/" + pin.generation_name
	# Exact canonical identity form from adapter; no case-folding or suffix-only match.
	if image.final_path != generation_root + "/" + EXE:
		return {}
	if action == Boot.Action.PROBE_NEW_GENERATION:
		# A probation probe can identify its executable generation but cannot
		# acquire the shared install/model paths for ordinary services.
		return {"action": action, "generation_root": generation_root}
	var model_path := ""
	var model := e.verified_model
	if (e.shared_model_handle_chain_verified and model != null and not model.file_id.is_empty()
			and model.volume_id == volume and model.length == MODEL_LENGTH and model.sha256 == MODEL_SHA256
			and model.final_path == root + "/" + MODEL_RELATIVE):
		model_path = model.final_path
	return {"action": action, "generation_root": generation_root, "install_root": root, "shared_model": model_path}

static func _valid_slot(action: int, lifecycle: Boot.Evidence, slot: Slot) -> bool:
	match action:
		Boot.Action.RUN_LEGACY_MAIN:
			return slot == Slot.ROOT_05
		Boot.Action.PROBE_NEW_GENERATION:
			return slot == Slot.TARGET
		Boot.Action.RUN_ACTIVE:
			match lifecycle.pointer:
				Boot.Pointer.ROOT_05: return slot == Slot.ROOT_05
				Boot.Pointer.PREVIOUS: return slot == Slot.PREVIOUS
				Boot.Pointer.TARGET: return slot == Slot.TARGET
	return false

static func _safe_canonical_root(path: String) -> bool:
	# Rich Windows canonical paths/handle metadata are normalized by the native
	# adapter into an internal slash-separated volume-GUID identity key.
	if not path.begins_with("volume{"):
		return false
	var parts := path.split("/")
	if parts.size() < 2:
		return false
	var volume := parts[0]
	if volume.length() != 44 or not volume.ends_with("}"):
		return false
	for i in range(7, 43):
		if i in [15, 20, 25, 30]:
			if volume[i] != "-": return false
		elif not "0123456789abcdef".contains(volume[i]):
			return false
	for part in parts.slice(1):
		if part.is_empty() or part == "." or part == ".." or part.ends_with(".") or part.ends_with(" "):
			return false
		for forbidden in ["\\", ":", "?", "*", "<", ">", "|", "\""]:
			if part.contains(forbidden): return false
		for n in part.length():
			if part.unicode_at(n) < 32: return false
	return true

static func _valid_generation_name(name: String) -> bool:
	if not name.begins_with("generation-") or name.length() != 27:
		return false
	var digits := name.substr(11)
	if digits == "0".repeat(16):
		return false
	for n in digits.length():
		if not "0123456789".contains(digits[n]):
			return false
	return true

static func _valid_sha(s: String) -> bool:
	if s.length() != 64:
		return false
	for n in s.length():
		if not "0123456789abcdef".contains(s[n]):
			return false
	return true
