extends SceneTree
const Handoff = preload("res://update/windows_component_handoff.gd")

func _initialize() -> void:
	var base := [{"path": "AuroraFox.exe", "size": 6.0, "sha256": "a".repeat(64)}]
	var changed := {"path": "AuroraFox.exe", "size": 7.0, "sha256": "b".repeat(64)}
	var asset := {"size": 139.0, "sha256": "c".repeat(64)}
	var plan := {"mode": "components", "changed": [changed], "delete": [], "expected_overlay_bytes": 139, "expected_overlay_sha256": asset["sha256"]}
	var packet := {"version": "1.5.0.5", "windows_component_plan": plan,
		"windows_component_recipe": {"base_version": "1.5.0.4", "target_version": "1.5.0.5"},
		"windows_component_base_files": base, "selected_asset": asset}
	var digest := "d".repeat(64)
	var nonce := "e".repeat(64)
	var job := Handoff.make_request(packet, digest, nonce)
	var ok: bool = not job.is_empty() and job.get("package_bytes") is int and job.get("job_nonce") == nonce
	ok = ok and job["spec"]["old_bytes"] is int and job["spec"]["new_bytes"] is int and job["spec"]["manifest_sha256"] == digest
	var wrong_base := packet.merged({"windows_component_base_files": []}, true)
	var wrong_overlay := packet.merged({"selected_asset": asset.merged({"size": 138}, true)}, true)
	var wrong_change := packet.merged({"windows_component_plan": plan.merged({"delete": ["core.gguf"]}, true)}, true)
	ok = ok and Handoff.make_request(wrong_base, digest, nonce).is_empty()
	ok = ok and Handoff.make_request(wrong_overlay, digest, nonce).is_empty()
	ok = ok and Handoff.make_request(wrong_change, digest, nonce).is_empty()
	ok = ok and Handoff.make_request(packet, "", nonce).is_empty()
	ok = ok and Handoff.make_request(packet, digest, "../outside").is_empty()
	if ok:
		print("WINDOWS_COMPONENT_HANDOFF_REQUEST_OK")
	else:
		printerr("WINDOWS_COMPONENT_HANDOFF_REQUEST_FAIL")
	quit(0 if ok else 1)
