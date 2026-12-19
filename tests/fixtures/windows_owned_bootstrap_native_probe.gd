extends Node

func _ready() -> void:
	var service := Engine.get_singleton("TrenvoqWindowsManagedNative")
	if not OS.has_feature("trenvoq_owned_bootstrap_fixture") or service == null or service.managed_update_ready():
		_fail("missing isolated compiled fixture")
		return
	var root := OS.get_environment("TRENVOQ_NATIVE_PROOF_WIRE").replace("\\", "/").simplify_path()
	var runner := OS.get_environment("RUNNER_TEMP").replace("\\", "/").simplify_path()
	if not root.is_absolute_path() or runner.is_empty() or not root.to_lower().begins_with(runner.to_lower() + "/"):
		_fail("fixture wire outside runner")
		return
	var bundle := FileAccess.get_file_as_bytes(root.path_join("bundle.json"))
	var bsig := FileAccess.get_file_as_bytes(root.path_join("bundle.sig"))
	var target := FileAccess.get_file_as_bytes(root.path_join("target.json"))
	var tsig := FileAccess.get_file_as_bytes(root.path_join("target.sig"))
	if bundle.is_empty() or target.is_empty() or bsig.size() != 512 or tsig.size() != 512:
		_fail("fixture envelope missing")
		return
	var inventory: Dictionary = service.scan_managed_install()
	if inventory.is_empty() or inventory.get("version") != "1.5.0.5" or inventory.get("files", []).size() != 3:
		_fail("actual default install native inventory")
		return
	var bytes_hash := FileAccess.get_sha256(OS.get_executable_path())
	var rows: Array = inventory["files"]
	if rows[0].get("sha256") != bytes_hash or rows[0].get("path") != "AuroraFox.exe" \
			or rows[1].get("state") != "missing" or rows[2].get("state") != "missing":
		_fail("native scanner byte/shape mismatch")
		return
	var bad := bsig.duplicate()
	bad[0] = bad[0] ^ 1
	var wrong := FileAccess.get_file_as_bytes(root.path_join("wrong-bundle.json"))
	var wrong_sig := FileAccess.get_file_as_bytes(root.path_join("wrong-bundle.sig"))
	if service.check_bootstrap_fixture(bundle, bad, target, tsig) != 0 \
			or service.check_bootstrap_fixture(PackedByteArray(), bsig, target, tsig) != 0 \
			or service.check_bootstrap_fixture(wrong, wrong_sig, target, tsig) != 0:
		_fail("missing, modified or valid-but-mismatched envelope granted pins")
		return
	if OS.has_feature("trenvoq_owned_resume_fixture"):
		if not _check_owned_resume(service, root, bundle, bsig, target, tsig):
			return
		get_tree().quit(0)
		return
	var test_status: int = service.check_bootstrap_fixture(bundle, bsig, target, tsig)
	if test_status != 2 or service.managed_update_ready():
		_fail("real native pins/materializer did not finish, result=" + str(test_status))
		return
	print("TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_COMBINED_OK exact_05=true scanner=true protected_materialization=true signed_target=true helper_started=false ready=false")
	get_tree().quit(0)

func _check_owned_resume(service: Object, root: String, bundle: PackedByteArray, bsig: PackedByteArray, target: PackedByteArray, tsig: PackedByteArray) -> bool:
	var bridge := FileAccess.get_file_as_bytes(root.path_join("bridge.json"))
	var bridge_sig := FileAccess.get_file_as_bytes(root.path_join("bridge.sig"))
	var bad_sig := bridge_sig.duplicate()
	if bad_sig.size() != 512:
		_fail("missing exact bridge signature")
		return false
	bad_sig[0] = bad_sig[0] ^ 1
	var bad_size := tsig.slice(0, 511)
	var counts_before: int = service.fixture_owned_resume_counts()
	if counts_before != 0:
		_fail("unexpected prior execution")
		return false
	if (service.check_owned_resume_fixture(bridge, bad_sig, bundle, bsig, target, tsig) != 0
			or service.check_owned_resume_fixture(bridge, bridge_sig, bundle, bsig, target, bad_size) != 0
			or service.fixture_owned_resume_counts() != counts_before):
		_fail("invalid or truncated evidence launched helper")
		return false
	var wants_stage := OS.get_environment("TRENVOQ_OWNED_STAGE_REVIEW") == "1"
	if wants_stage != service.has_method("fixture_owned_stage_review_native"):
		_fail("explicit native review stage does not match fixture intent")
		return false
	var mode := OS.get_environment("TRENVOQ_OWNED_RESUME_MODE")
	var wanted := 1 if mode == "busy" else 2
	if mode != "busy" and mode != "released":
		_fail("fixture run mode absent")
		return false
	var result: int = service.check_owned_resume_fixture(bridge, bridge_sig, bundle, bsig, target, tsig)
	var expected_counts: int = 0 if mode == "busy" else ((1 << 32) | 1)
	var lease_status: int = service.fixture_owned_resume_lease_status()
	var expected_lease_status: int = 0xc0000043 if mode == "busy" else 0
	if (result != wanted or service.fixture_owned_resume_counts() != expected_counts
			or lease_status != expected_lease_status or service.managed_update_ready()):
		_fail("owned resume mismatch mode=%s status=%s lease_ntstatus=%x" % [mode, result, lease_status])
		return false
	if mode == "busy":
		print("TRENVOQ_WINDOWS_APP_OWNED_RESUME_BUSY_DENIED spawned=0 resumed=0 invalid_evidence_denied=true")
	elif wants_stage:
		print("TRENVOQ_WINDOWS_APP_OWNED_STAGE_REVIEW_CLOSED spawned=1 resumed=1 invalid_evidence_denied=true active=false ready=false")
	else:
		print("TRENVOQ_WINDOWS_APP_OWNED_RESUME_PARSED_ONLY spawned=1 resumed=1 invalid_evidence_denied=true activation=false ready=false")
	return true

func _fail(reason: String) -> void:
	printerr("TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_FAIL ",reason)
	get_tree().quit(1)
