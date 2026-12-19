extends SceneTree
const Scan = preload("res://update/windows_component_preflight.gd")

func _initialize() -> void:
	var row := {"path": "AuroraFox.exe", "size": 82944.0, "sha256": "1".repeat(64)}
	var recipe := {"current": "1.5.0.4", "base_files": [row]}
	var nonce := "2".repeat(64)
	var body := {"ok": true, "phase": "Scan", "nonce": nonce, "component_capable": true,
		"reparse_free": true, "files": [row]}
	if not Scan._encode_rows([row]).contains('"size":82944}') and not Scan._encode_rows([row]).contains('"size":82944,'):
		_fail("permit emits noninteger JSON token")
		return
	var proof := Scan._accept_output(JSON.stringify(body), nonce, recipe)
	if proof.get("version") != "1.5.0.4" or proof.get("files", []).is_empty():
		_fail("valid scanner proof rejected")
		return
	for bad in [body.merged({"nonce": "3".repeat(64)}, true), body.merged({"phase": "VerifyStaging"}, true),
			body.merged({"ok": false}, true), body.merged({"files": []}, true), body.merged({"reparse_free": false}, true)]:
		if not Scan._accept_output(JSON.stringify(bad), nonce, recipe).is_empty():
			_fail("unexpected proof")
			return
	var frac := row.merged({"size": 3.25}, true)
	if not Scan._encode_rows([frac]).is_empty():
		_fail("fractional permit unexpectedly encoded")
		return
	print("WINDOWS_COMPONENT_PREFLIGHT_CONTRACT_OK")
	quit(0)

func _fail(label: String) -> void:
	printerr("WINDOWS_COMPONENT_PREFLIGHT_CONTRACT_FAIL ", label)
	quit(1)
