extends SceneTree

const Location = preload("res://update/windows_generation_location_policy.gd")
const Boot = preload("res://update/windows_generation_boot_policy.gd")
const VOL := "volume{12345678-abcd-1234-aabb-123456789abc}"
const ROOT := VOL + "/Users/Evgeniy/AppData/Local/Programs/AuroraFox"
const GEN := "generation-0000000000000042"
const HASH := "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

var checks := 0
var failures := 0

func _init() -> void:
	var e := _evidence()
	var out := Location.resolve(e)
	_expect(out.get("install_root") == ROOT and out.get("generation_root") == ROOT, "root 05 anchor")
	_expect(out.get("shared_model") == ROOT + "/" + Location.MODEL_RELATIVE, "fixed original model")
	e.lifecycle.v1 = Boot.V1.EXACT_PENDING
	e.lifecycle.launch = Boot.Launch.V1_PROBATION
	e.lifecycle.admission = Boot.Admission.VERIFIED_V1_BOUND
	e.lifecycle.legacy_same_pid_receipt_bound = true
	_expect(Location.resolve(e).get("action") == Boot.Action.RUN_LEGACY_MAIN, "verified v1 remains root")
	e.lifecycle.legacy_same_pid_receipt_bound = false
	_deny(e, "legacy receipt not actually verified")

	e = _evidence()
	_child(e)
	_expect(Location.resolve(e).get("generation_root") == ROOT + "/.tq-generations/" + GEN, "committed child location")
	_expect(Location.resolve(e).get("shared_model") == ROOT + "/" + Location.MODEL_RELATIVE, "child reuses installed model")
	e.verified_model.final_path = e.observed_image.final_path.get_base_dir() + "/" + Location.MODEL_RELATIVE
	_expect(Location.resolve(e).get("shared_model") == "", "model copy in child must never be selected")
	e.verified_model.final_path = ROOT + "/" + Location.MODEL_RELATIVE
	e.verified_model.sha256 = HASH
	_expect(Location.resolve(e).get("shared_model") == "", "modified original model refused")
	e.verified_model.sha256 = Location.MODEL_SHA256
	e.shared_model_handle_chain_verified = false
	_expect(Location.resolve(e).get("shared_model") == "", "model ancestry must also be verified")

	e = _evidence()
	_child(e)
	e.lifecycle.v2 = Boot.V2.TRIAL
	e.lifecycle.pointer = Boot.Pointer.ROOT_05
	e.lifecycle.launch = Boot.Launch.V2_PROBATION
	e.lifecycle.admission = Boot.Admission.VERIFIED_V2_BOUND
	e.lifecycle.trial_launch_bound = true
	out = Location.resolve(e)
	_expect(out.get("action") == Boot.Action.PROBE_NEW_GENERATION and not out.has("install_root")
		and not out.has("shared_model"), "trial does not yield runtime paths")
	e.lifecycle.trial_launch_bound = false
	_deny(e, "unexpected process cannot probe")

	e = _evidence()
	e.lifecycle.admission = Boot.Admission.OTHER_OWNS
	_deny(e, "lease loser receives no paths")
	e = _evidence()
	e.image_handle_matches_running_process = false
	_deny(e, "arbitrary good executable path does not prove self-image")
	e = _evidence()
	e.installation_handle_chain_verified = false
	_deny(e, "missing native chain authority")
	e = _evidence()
	e.image_pin_authenticated = false
	_deny(e, "unsigned pin")
	e = _evidence()
	e.observed_root_file_id = "same-spelling-different-object"
	_deny(e, "same path cannot conceal changed installation handle identity")
	e = _evidence()
	e.observed_image.volume_id = "volume{12345678-abcd-1234-aabb-123456789abd}"
	_deny(e, "wrong executable volume")
	e = _evidence()
	e.observed_root_final_path += "-other"
	_deny(e, "wrong canonical root path")
	e = _evidence()
	e.observed_image.length += 1
	_deny(e, "artifact length mismatch")
	e = _evidence()
	e.observed_image.sha256 = "b".repeat(64)
	_deny(e, "artifact digest mismatch")
	e = _evidence()
	e.expected_image.generation_name = GEN
	_deny(e, "root cannot masquerade as child")
	for bad in ["../" + GEN, "generation-0000000000000000", GEN + ":stream", GEN.to_upper(), ""]:
		e = _evidence()
		_child(e)
		e.expected_image.generation_name = bad
		e.observed_image.final_path = ROOT + "/.tq-generations/" + bad + "/AuroraFox.exe"
		_deny(e, "invalid generation key " + bad)
	e = _evidence()
	_child(e)
	e.expected_image.slot = Location.Slot.PREVIOUS
	_deny(e, "valid bytes from wrong committed pointer slot")
	e = _evidence()
	_child(e)
	e.observed_image.final_path = ROOT + "/sibling/.tq-generations/" + GEN + "/AuroraFox.exe"
	_deny(e, "suffix match cannot escape exact layout")
	e = _evidence()
	e.pinned_root_final_path += "/../AuroraFox"
	e.observed_root_final_path = e.pinned_root_final_path
	e.observed_image.final_path = e.pinned_root_final_path + "/AuroraFox.exe"
	_deny(e, "relative traversal even in matching path claims")
	e = _evidence()
	e.lifecycle.v2 = Boot.V2.UNKNOWN
	_deny(e, "unknown lifecycle")
	_expect(Location.resolve(null).is_empty(), "absent evidence")
	if failures == 0:
		print("TRENVOQ_WINDOWS_GENERATION_LOCATION_POLICY_OK checks=", checks, " native=false filesystem=false")
	quit(1 if failures else 0)

func _evidence() -> Location.Evidence:
	var e := Location.Evidence.new()
	e.lifecycle = Boot.Evidence.new()
	e.lifecycle.installation_verified = true
	e.lifecycle.admission = Boot.Admission.OWNED_NORMAL
	e.lifecycle.v1 = Boot.V1.EXACT_COMMITTED
	e.lifecycle.v2 = Boot.V2.NO_JOURNAL
	e.lifecycle.pointer = Boot.Pointer.ROOT_05
	e.lifecycle.pointer_authoritative = true
	e.lifecycle.active_generation_verified = true
	e.pinned_root_final_path = ROOT
	e.observed_root_final_path = ROOT
	e.pinned_root_volume_id = VOL
	e.observed_root_volume_id = VOL
	e.pinned_root_file_id = "00000042"
	e.observed_root_file_id = "00000042"
	e.observed_image = Location.OpenImage.new()
	e.observed_image.final_path = ROOT + "/AuroraFox.exe"
	e.observed_image.volume_id = VOL
	e.observed_image.file_id = "00000044"
	e.observed_image.length = 99
	e.observed_image.sha256 = HASH
	e.expected_image = Location.ImagePin.new()
	e.expected_image.slot = Location.Slot.ROOT_05
	e.expected_image.length = 99
	e.expected_image.sha256 = HASH
	e.shared_model_handle_chain_verified = true
	e.verified_model = Location.OpenImage.new()
	e.verified_model.final_path = ROOT + "/" + Location.MODEL_RELATIVE
	e.verified_model.volume_id = VOL
	e.verified_model.file_id = "00000045"
	e.verified_model.length = Location.MODEL_LENGTH
	e.verified_model.sha256 = Location.MODEL_SHA256
	e.installation_handle_chain_verified = true
	e.image_handle_matches_running_process = true
	e.image_pin_authenticated = true
	return e

func _child(e: Location.Evidence) -> void:
	e.lifecycle.v2 = Boot.V2.COMMITTED
	e.lifecycle.pointer = Boot.Pointer.TARGET
	e.lifecycle.target_generation_verified = true
	e.lifecycle.trial_accepted = true
	e.expected_image.slot = Location.Slot.TARGET
	e.expected_image.generation_name = GEN
	e.observed_image.final_path = ROOT + "/.tq-generations/" + GEN + "/AuroraFox.exe"

func _expect(condition: bool, detail: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(detail)

func _deny(e: Location.Evidence, detail: String) -> void:
	_expect(Location.resolve(e).is_empty(), detail)
