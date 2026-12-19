extends Node
const Bridge = preload("res://tests/fixtures/windows_managed_bridge/bridge.gd")
const RangePort = preload("res://tests/fixtures/windows_managed_bridge/loopback_range_port.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")
const V = preload("res://update/windows_managed_latest_plan.gd")
const JOINED_KEY_B64 := "@TQ_JOINED_PUBKEY@"
const SIZE := 262144
const CUT := 98304
var key: CryptoKey
var crypto := Crypto.new()
var wire := ""
var cache_root := ""
var port := 0
var exe_hash := ""
var old_hash := ""
var optional_hash := ""
var old_signed: Dictionary
var latest_signed: Dictionary
var present_api := "kept-installed-api".to_utf8_buffer()
var optional_data := "previous-release-computer-file".to_utf8_buffer()
var adapter: Node
var button: Button
var reads := 0
var stages := 0
var pointer_releases := 0

func _uses_native_pointer() -> bool:
	return OS.get_name() == "Windows" and not OS.has_feature("editor") and OS.has_feature("trenvoq_managed_native_pointer_fixture")

func _joined() -> bool:
	return _uses_native_pointer() and OS.has_feature("trenvoq_managed_joined_fixture")

func _joined_small_file(leaf: String, ceiling: int) -> PackedByteArray:
	var file := FileAccess.open(wire.path_join(leaf), FileAccess.READ)
	if file == null or file.get_length() < 1 or file.get_length() > ceiling:
		return PackedByteArray()
	var size := file.get_length()
	var bytes := file.get_buffer(size)
	return bytes if bytes.size() == size else PackedByteArray()

func _joined_reply() -> Dictionary:
	return {"version": "1.5.0.9", "raw": _joined_small_file("latest.json", 32768),
		"signature": _joined_small_file("latest.sig", 512)}

func _joined_proof() -> Variant:
	return JSON.parse_string(_joined_small_file("proof.json", 4096).get_string_from_utf8())

func _joined_part(part: Dictionary, destination: String) -> Dictionary:
	var name := str(part.get("name", ""))
	var expected := int(part.get("size", 0))
	var accepted := RegEx.create_from_string("^tq-v2-[0-9a-f]{64}[.]part-[0-9]{3}$")
	if not _joined() or not _cache_guard(destination) or accepted.search(name) == null or expected < 1 or expected > 16777216:
		return {"ok": false}
	var src := FileAccess.open(wire.path_join(name), FileAccess.READ)
	if src == null or src.get_length() != expected:
		return {"ok": false}
	var dst := FileAccess.open(destination, FileAccess.WRITE)
	if dst == null:
		return {"ok": false}
	while src.get_position() < expected:
		var len := mini(65536, expected - src.get_position())
		var chunk := src.get_buffer(len)
		if chunk.size() != len or not dst.store_buffer(chunk):
			return {"ok": false}
	dst.close()
	return {"ok": true}

func _joined_stage(v: String, raw: PackedByteArray, sig: PackedByteArray, plan: Dictionary, paths: Dictionary) -> bool:
	if not _joined() or stages != 0 or pointer_releases != 1 or v != "1.5.0.9" or not _verify(raw, sig) or plan.get("latest") != v or paths.size() != 2:
		return false
	var hex := RegEx.create_from_string("^[0-9a-f]{64}$")
	for sha in paths:
		if hex.search(str(sha)) == null or not _cache_guard(paths[sha]) or FileAccess.get_sha256(paths[sha]) != sha:
			return false
		var sealed := wire.path_join("sealed-" + str(sha))
		if FileAccess.file_exists(sealed) or DirAccess.copy_absolute(paths[sha], sealed) != OK:
			return false
	stages += 1
	return true

func _record_pointer(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		pointer_releases += 1

func _click_fixture(phase: int) -> bool:
	if not _uses_native_pointer():
		button.pressed.emit()
		if phase == 1:
			button.pressed.emit()
		return true
	if not button.visible or button.disabled or pointer_releases != phase - 1:
		return false
	if not _save(wire.path_join("pointer-" + str(phase)), PackedByteArray([phase])):
		return false
	var until := Time.get_ticks_msec() + 10000
	while pointer_releases < phase and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	return pointer_releases == phase and (adapter.is_sidebar_update_busy() or (_joined() and stages == 1))


class MiniMain extends Control:
	func _set_status(_message: String, _temporary := false, _warning := false) -> void:
		pass

func _ready() -> void:
	run.call_deferred()

func _stop(reason: String) -> void:
	printerr("WINDOWS_MANAGED_LOOPBACK_FAIL ", reason)
	get_tree().quit(1)

func _hash(data: PackedByteArray) -> PackedByteArray:
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	sha.update(data)
	return sha.finish()

func _save(path: String, data: PackedByteArray) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	var ok := f.store_buffer(data)
	f.close()
	return ok

func _emit_manifest(version: String, fill: int) -> Dictionary:
	var exe := PackedByteArray()
	exe.resize(SIZE)
	exe.fill(fill)
	var files := {V.APP: exe, "api/install_api.ps1": present_api, "computer/install_computer.ps1": optional_data}
	var rows: Array = []
	var blobs := {}
	for name in files:
		var data: PackedByteArray = files[name]
		var sha := _hash(data).hex_encode()
		var tag := "v" + version if name == V.APP else "v1.5.0.6"
		var part := "tq-v2-%s.part-000" % sha
		var url := V.ROOT_URL + tag + "/" + part
		rows.append({"path": name, "size": data.size(), "sha256": sha})
		blobs[sha] = {"release_ref": tag, "parts": [{"name": part, "url": url, "size": data.size(), "sha256": sha}]}
		if not _save(wire.path_join(tag + "-" + part), data):
			return {}
	var manifest := {"schema_version": 2, "channel": "stable", "version": version,
		"windows_managed": {"schema": V.SCHEMA, "target_version": version, "target_commit": "a".repeat(40),
		"min_compatible_version": "1.5.0.5", "layout": V.LAYOUT, "managed_files": rows, "blobs": blobs}}
	var raw := JSON.stringify(manifest).to_utf8_buffer()
	var sig := crypto.sign(HashingContext.HASH_SHA256, _hash(raw), key)
	if not _save(wire.path_join(version + ".json"), raw) or not _save(wire.path_join(version + ".sig"), sig):
		return {}
	return {"raw": raw, "signature": sig, "exe": _hash(exe).hex_encode()}

func _get_loop(route: String, limit: int) -> PackedByteArray:
	if route not in ["/latest", "/feed/1.5.0.6.json", "/feed/1.5.0.6.sig", "/feed/1.5.0.99.json", "/feed/1.5.0.99.sig"]:
		return PackedByteArray()
	var req := HTTPRequest.new()
	req.timeout = 5.0
	req.max_redirects = 0
	req.body_size_limit = limit
	add_child(req)
	var status := req.request("http://127.0.0.1:%d%s" % [port, route])
	if status != OK:
		req.queue_free()
		return PackedByteArray()
	var result: Array = await req.request_completed
	req.queue_free()
	if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
		return PackedByteArray()
	return result[3]

func _latest_reply() -> Dictionary:
	reads += 1
	var meta: Variant = JSON.parse_string((await _get_loop("/latest", 128)).get_string_from_utf8())
	if not meta is Dictionary or meta.get("version") not in ["1.5.0.6", "1.5.0.99"]:
		return {}
	var v: String = meta["version"]
	var raw := await _get_loop("/feed/" + v + ".json", 32768)
	var sig := await _get_loop("/feed/" + v + ".sig", 8192)
	return {"version": v, "raw": raw, "signature": sig}

func _verify(raw: PackedByteArray, sig: PackedByteArray) -> bool:
	return crypto.verify(HashingContext.HASH_SHA256, _hash(raw), sig, key)

func _proof() -> Dictionary:
	return {"version": "1.5.0.5", "layout": V.LAYOUT, "component_capable": true, "reparse_free": true,
		"files": [{"path": V.APP, "state": "present", "sha256": "a".repeat(64), "size": SIZE},
			{"path": "api/install_api.ps1", "state": "present", "sha256": _hash(present_api).hex_encode(), "size": present_api.size()},
			{"path": "computer/install_computer.ps1", "state": "missing"}]}

func _cache_guard(path: String) -> bool:
	return (path == cache_root or path.begins_with(cache_root + "/")) and not path.contains("..")

func _stage_only(v: String, raw: PackedByteArray, sig: PackedByteArray, plan: Dictionary, paths: Dictionary) -> bool:
	if stages or v != "1.5.0.99" or raw != latest_signed["raw"] or sig != latest_signed["signature"] or not _verify(raw, sig) or plan.get("latest") != v or paths.size() != 2 or not paths.has(exe_hash) or not paths.has(optional_hash):
		return false
	for sha in [exe_hash, optional_hash]:
		if not _cache_guard(paths[sha]) or FileAccess.get_sha256(paths[sha]) != sha:
			return false
	stages += 1
	return true

func _wait_idle() -> bool:
	var until := Time.get_ticks_msec() + 12000
	while adapter.is_sidebar_update_busy() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	return not adapter.is_sidebar_update_busy()

func _records() -> Array:
	var result: Array = []
	for line in FileAccess.get_file_as_string(wire.path_join("requests.jsonl")).split("\n", false):
		var row: Variant = JSON.parse_string(line)
		if row is Dictionary:
			result.append(row)
	return result

func run() -> void:
	var is_win := OS.get_name() == "Windows"
	var scratch := OS.get_environment("APPDATA" if is_win else "XDG_DATA_HOME").replace("\\", "/").simplify_path()
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path()
	wire = OS.get_environment("TRENVOQ_LOOP_WIRE").replace("\\", "/").simplify_path()
	var bench := scratch.get_base_dir()
	var runner := OS.get_environment("RUNNER_TEMP").replace("\\", "/").simplify_path()
	if not RangePort.permitted() or not Bridge.fixture_build() or not scratch.is_absolute_path() or scratch.get_file() != "trenvoq-managed-bridge-test-profile" or wire != bench.path_join("wire") or not profile.to_lower().begins_with(scratch.to_lower() + "/") or (is_win and not bench.to_lower().begins_with(runner.to_lower() + "/")):
		_stop("not an isolated fixture export/profile")
		return
	if _joined():
		await _run_joined()
		return
	port = int(FileAccess.get_file_as_string(wire.path_join("port.txt")).strip_edges())
	if port < 1 or port > 65535:
		_stop("invalid isolated port")
		return
	cache_root = ProjectSettings.globalize_path("user://updates")
	key = crypto.generate_rsa(2048)
	old_signed = _emit_manifest("1.5.0.6", 6)
	latest_signed = _emit_manifest("1.5.0.99", 99)
	if old_signed.is_empty() or latest_signed.is_empty():
		_stop("cannot write fixture signed bytes")
		return
	exe_hash = latest_signed["exe"]
	old_hash = old_signed["exe"]
	optional_hash = _hash(optional_data).hex_encode()
	var reader := RangePort.new()
	reader.port = port
	add_child(reader)
	adapter = Bridge.new()
	adapter.authoritative_reply = _latest_reply
	adapter.verify_fixture = _verify
	adapter.read_fixture_proof = _proof
	adapter.fake_part_transfer = reader.fetch_selected_fixture_part
	adapter.fixture_storage_guard = _cache_guard
	adapter.fixture_stage = _stage_only
	add_child(adapter)
	var main := MiniMain.new()
	add_child(main)
	button = Layout._make_update_button(main, adapter, "DesktopSidebarUpdateButton", Vector2(36, 36))
	main.add_child(button)
	if _uses_native_pointer():
		if DisplayServer.get_name() == "headless":
			_stop("native pointer requires a visible fixture window")
			return
		button.position = Vector2(24, 24)
		button.size = Vector2(80, 80)
		button.gui_input.connect(_record_pointer)
		get_window().grab_focus()
	await get_tree().process_frame
	var discovered: Dictionary = await adapter.discover()
	if not discovered.get("ok", false) or not button.visible or reads != 1 or _records().size() != 1:
		_stop("initial 06 discovery did not show a badge without transfer")
		return
	if not await _click_fixture(1) or not await _wait_idle() or stages != 0 or not button.visible or reads != 2:
		_stop("first loopback drop was not isolated to one click")
		return
	var partial := ProjectSettings.globalize_path("user://updates/managed-v2").path_join(exe_hash).path_join("p-000.partial")
	var f := FileAccess.open(partial, FileAccess.READ)
	var length := f.get_length() if f != null else -1
	if f != null:
		f.close()
	if length != CUT:
		_stop("HTTP drop did not retain the exact prefix")
		return
	if not await _click_fixture(2) or not await _wait_idle() or stages != 1 or button.visible or reads != 3:
		_stop("real sidebar retry failed to stage once")
		return
	await get_tree().create_timer(0.1).timeout
	var exe_requests: Array = []
	var historical := 0
	for row in _records():
		if row.get("kind") == "latest":
			continue
		if str(row.get("path")).contains(exe_hash):
			exe_requests.append(row)
		elif str(row.get("path")).contains(optional_hash) and str(row.get("path")).begins_with("/part/v1.5.0.6/"):
			historical += 1
		else:
			_stop("unexpected early or unselected package request")
			return
	if exe_requests.size() != 2 or historical != 1 or exe_requests[0].get("range") != "" or exe_requests[0].get("written") != CUT or exe_requests[1].get("range") != "bytes=%d-" % CUT or exe_requests[1].get("written") != SIZE - CUT:
		_stop("loopback Range/request accounting differs")
		return
	if _uses_native_pointer():
		if pointer_releases != 2:
			_stop("missing real sidebar pointer release")
			return
		print("TRENVOQ_WINDOWS_SIDEBAR_POINTER_OK native_input=2 transport=loopback payload=synthetic active=false")
	print("WINDOWS_MANAGED_LOOPBACK_BUTTON_OK selected=2 metadata=3 range=%d stage=1 transport=loopback activated=false" % CUT)
	get_tree().quit(0)


func _run_joined() -> void:
	cache_root = ProjectSettings.globalize_path("user://updates")
	key = CryptoKey.new()
	if key.load_from_string(Marshalls.base64_to_utf8(JOINED_KEY_B64), true) != OK:
		_stop("compiled joined host public key rejected")
		return
	adapter = Bridge.new()
	adapter.authoritative_reply = _joined_reply
	adapter.verify_fixture = _verify
	adapter.read_fixture_proof = _joined_proof
	adapter.fake_part_transfer = _joined_part
	adapter.fixture_storage_guard = _cache_guard
	adapter.fixture_stage = _joined_stage
	add_child(adapter)
	var main := MiniMain.new()
	add_child(main)
	button = Layout._make_update_button(main, adapter, "DesktopSidebarUpdateButton", Vector2(36, 36))
	main.add_child(button)
	button.position = Vector2(24, 24)
	button.size = Vector2(80, 80)
	button.gui_input.connect(_record_pointer)
	get_window().grab_focus()
	await get_tree().process_frame
	var discovered: Dictionary = await adapter.discover()
	if not discovered.get("ok", false) or not button.visible or stages != 0:
		_stop("parent-owned joined offer not discovered")
		return
	if not await _click_fixture(1) or not await _wait_idle() or stages != 1 or button.visible:
		_stop("parent-owned joined click did not seal exact cache")
		return
	print("TRENVOQ_WINDOWS_JOINED_SIDEBAR_CACHE_OK native_input=1 signed_parent_feed=true staged_native=false transport=local_fixture")
	get_tree().quit(0)
