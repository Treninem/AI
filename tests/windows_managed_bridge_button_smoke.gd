extends SceneTree
const FixtureBridge = preload("res://tests/fixtures/windows_managed_bridge/bridge.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")
const V = preload("res://update/windows_managed_latest_plan.gd")

signal late_release
var crypto := Crypto.new()
var key: CryptoKey
var adapter: Node
var button: Button
var replies := 0
var late_open := false
var finished: Array[Dictionary] = []
var requested: Array[String] = []
var late_result: Dictionary = {}
var bytes_by_sha := {}
var offers := {}
var root_path := ""

class MainStub extends Control:
	func _set_status(_message: String, _silent := false, _warning := false) -> void:
		pass

func fingerprint(data: PackedByteArray) -> PackedByteArray:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	return h.finish()

func signed_reply(target: String) -> Dictionary:
	var rows: Array = []
	var blobs := {}
	var files := {V.APP: ("exe-" + target).to_utf8_buffer(),
		"api/install_api.ps1": "already installed API".to_utf8_buffer(),
		"computer/install_computer.ps1": "previous immutable computer setup".to_utf8_buffer()}
	for path in files:
		var data: PackedByteArray = files[path]
		var hash := fingerprint(data).hex_encode()
		bytes_by_sha[hash] = data
		var ref := "v" + target if path == V.APP else "v1.5.0.6"
		var name := "tq-v2-%s.part-000" % hash
		rows.append({"path": path, "sha256": hash, "size": data.size()})
		blobs[hash] = {"release_ref": ref, "parts": [{"name": name, "url": V.ROOT_URL + ref + "/" + name, "size": data.size(), "sha256": hash}]}
	var manifest := {"schema_version": 2, "channel": "stable", "version": target, "mandatory": false,
		"windows_managed": {"schema": V.SCHEMA, "target_version": target, "target_commit": "a".repeat(40),
		"min_compatible_version": "1.5.0.5", "layout": V.LAYOUT, "managed_files": rows, "blobs": blobs}}
	var raw := JSON.stringify(manifest).to_utf8_buffer()
	return {"version": target, "raw": raw, "signature": crypto.sign(HashingContext.HASH_SHA256, fingerprint(raw), key)}

func check_signature(raw: PackedByteArray, sig: PackedByteArray) -> bool:
	return crypto.verify(HashingContext.HASH_SHA256, fingerprint(raw), sig, key)

func safe_path(path: String) -> bool:
	return not path.contains("..") and (path == root_path or path.begins_with(root_path + "/"))

func inventory() -> Dictionary:
	var api := "already installed API".to_utf8_buffer()
	return {"version": "1.5.0.5", "layout": V.LAYOUT, "component_capable": true, "reparse_free": true,
		"files": [{"path": V.APP, "state": "present", "sha256": "e".repeat(64), "size": 10},
			{"path": "api/install_api.ps1", "state": "present", "sha256": fingerprint(api).hex_encode(), "size": api.size()},
			{"path": "computer/install_computer.ps1", "state": "missing"}]}

func latest_reply() -> Dictionary:
	replies += 1
	var slot := replies
	if slot == 2:
		late_open = true
		await late_release
	if slot >= 3:
		await process_frame
	return offers["99"] if slot >= 3 else offers["06"]

func fake_transfer(part: Dictionary, path: String) -> Dictionary:
	requested.append(part["url"])
	var data: PackedByteArray = bytes_by_sha[part["sha256"]]
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"ok": false}
	file.store_buffer(data)
	file.close()
	await process_frame
	return {"ok": true}

func delayed_discovery() -> void:
	late_result = await adapter.discover()

func check(ok: bool, why: String) -> bool:
	if not ok:
		printerr("WINDOWS_MANAGED_BRIDGE_FAIL ", why)
		quit(1)
	return ok

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	# Fixture cache integration must never use a real profile, even with editor.
	var variable := "APPDATA" if OS.get_name() == "Windows" else "XDG_DATA_HOME"
	var scratch := OS.get_environment(variable).replace("\\", "/").simplify_path()
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	if not check(FixtureBridge.fixture_build() and scratch.is_absolute_path() and scratch.get_file().begins_with("trenvoq-managed-bridge-test-") and profile.to_lower().begins_with(scratch.to_lower() + "/"), "fixture not on explicitly isolated profile"):
		return
	root_path = ProjectSettings.globalize_path("user://updates")
	key = crypto.generate_rsa(2048)
	offers["06"] = signed_reply("1.5.0.6")
	offers["99"] = signed_reply("1.5.0.99")
	adapter = FixtureBridge.new()
	adapter.authoritative_reply = latest_reply
	adapter.verify_fixture = check_signature
	adapter.read_fixture_proof = inventory
	adapter.fake_part_transfer = fake_transfer
	adapter.fixture_storage_guard = safe_path
	adapter.fixture_ready.connect(func(result: Dictionary): finished.append(result))
	root.add_child(adapter)
	var main := MainStub.new()
	root.add_child(main)
	button = Layout._make_update_button(main, adapter, "DesktopSidebarUpdateButton", Vector2(36, 36))
	main.add_child(button)
	await process_frame
	var old: Dictionary = await adapter.discover()
	if not check(old.get("ok", false) and button.visible and requested.is_empty() and replies == 1, "discovery must display 06 without fetching bytes"):
		return
	delayed_discovery()
	if not check(late_open and replies == 2 and requested.is_empty(), "previous response did not wait"):
		return
	button.pressed.emit()
	button.pressed.emit()
	var deadline := Time.get_ticks_msec() + 3000
	while finished.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	if not check(finished.size() == 1 and replies == 3 and not button.visible, "exact once fixture stage, one click check"):
		return
	late_release.emit()
	await process_frame
	await process_frame
	var answer: Dictionary = finished[0]
	var wanted_exe := fingerprint("exe-1.5.0.99".to_utf8_buffer()).hex_encode()
	var wanted_script := fingerprint("previous immutable computer setup".to_utf8_buffer()).hex_encode()
	var old_exe := fingerprint("exe-1.5.0.6".to_utf8_buffer()).hex_encode()
	var transferred: Array = answer["downloaded_hashes"]
	if not check(late_result.get("error") == "superseded" and not button.visible and answer["fixture_only"] and answer["latest"] == "1.5.0.99" and
			transferred.size() == 2 and wanted_exe in transferred and wanted_script in transferred and not old_exe in transferred and requested.size() == 2, "stale signed 06 attempted to replace 99 or wrong content requested"):
		return
	for url in requested:
		if not check(url.contains(wanted_exe) or url.contains(wanted_script), "unselected transfer"):
			return
	var repeated: Dictionary = await adapter.discover()
	var blocked: Dictionary = await adapter.install_sidebar_update()
	if not check(not repeated.get("ok", true) and not blocked.get("ok", true) and requested.size() == 2 and finished.size() == 1, "same target consumed twice"):
		return
	print("WINDOWS_MANAGED_BRIDGE_BUTTON_OK real_button=true no_background_download=true click_latest=99 stale_06=true requests=2 activating=false")
	quit(0)
