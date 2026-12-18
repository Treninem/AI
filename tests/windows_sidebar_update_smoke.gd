extends SceneTree

class FixtureUpdater extends AuroraUpdateManager:
	var fixture_version := "90.0.0"
	var fixture_body := "Signed-fixture content"
	var signature_ok := true
	var corrupt_transfer := false
	var downloads := 0
	var helper_launches := 0

	func _uses_windows_update_button() -> bool:
		return true

	func _platform_asset(info: Dictionary) -> Dictionary:
		return info.get("assets", {}).get("windows", {})

	func _fetch_release_asset(name: String, _url: String) -> Dictionary:
		if name == "update.sig":
			var signature := PackedByteArray()
			signature.resize(512)
			return {"ok": true, "body": signature}
		var payload := {"version": fixture_version, "channel": "stable", "assets": {
			"windows": {"url": "https://example.invalid/update.zip", "sha256": fixture_body.sha256_text(), "size": fixture_body.length()}
		}}
		return {"ok": true, "code": 200, "body": JSON.stringify(payload).to_utf8_buffer()}

	func _verify_manifest_signature(_payload: PackedByteArray, _sig: PackedByteArray) -> bool:
		return signature_ok

	func _download_legacy_asset(_url: String, _size: int, absolute: String) -> Dictionary:
		downloads += 1
		var file := FileAccess.open(absolute, FileAccess.WRITE)
		if file == null:
			return {"ok": false, "error": "could not create fixture"}
		file.store_string("incorrect" if corrupt_transfer else fixture_body)
		file.close()
		return {"ok": true}

	func apply_downloaded_update(_manual := true) -> Dictionary:
		if not _has_matching_download():
			return {"ok": false}
		helper_launches += 1  # Test seam; never starts PowerShell or restarts Godot.
		return {"ok": true, "applying": true}


func _initialize() -> void:
	call_deferred("_run")


func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
	return condition


func _run() -> void:
	var fixture := FixtureUpdater.new()
	fixture.current_version = "89.0.0"
	var ok := true
	var notifications := {"offers": 0}
	fixture.update_offer_changed.connect(func(): notifications.offers += 1)
	fixture.signature_ok = false
	var result := await fixture.check_for_updates(false)
	ok = _require(not result.get("ok", true) and not fixture.has_sidebar_update_offer(), "Rejected signature must never create a button") and ok
	fixture.signature_ok = true
	result = await fixture.check_for_updates(false)
	ok = _require(result.get("available", false) and fixture.has_sidebar_update_offer() and fixture.downloads == 0
		and notifications.offers == 1, "Windows background check must offer, never download") and ok
	fixture.corrupt_transfer = true
	result = await fixture.install_sidebar_update()
	ok = _require(not result.get("ok", true) and fixture.helper_launches == 0
		and not fixture.is_sidebar_update_busy(), "A hash mismatch must allow retry, never launch the helper") and ok
	fixture.corrupt_transfer = false
	result = await fixture.install_sidebar_update()
	ok = _require(result.get("applying", false) and fixture.downloads == 2 and fixture.helper_launches == 1
		and fixture.is_sidebar_update_busy(), "Click must verify once, hand off once and prevent duplicate installs") and ok
	result = await fixture.install_sidebar_update()
	ok = _require(not result.get("ok", true) and fixture.helper_launches == 1, "Repeated click must not launch again") and ok
	if not fixture.downloaded_path.is_empty():
		DirAccess.remove_absolute(fixture.downloaded_path)
	fixture.free()

	# Simulate a fresh app run after a successful Windows helper restart.
	var restarted := FixtureUpdater.new()
	restarted.current_version = "90.0.0"
	result = await restarted.check_for_updates(false)
	ok = _require(result.get("ok", false) and not result.get("available", true)
		and not restarted.has_sidebar_update_offer() and restarted.downloads == 0, "Up-to-date restart must not offer again") and ok
	restarted.free()
	if ok:
		print("TRENVOQ_WINDOWS_SIDEBAR_UPDATE_SMOKE_OK")
	quit(0 if ok else 1)
