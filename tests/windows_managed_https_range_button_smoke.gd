extends SceneTree
const Feed = preload("res://update/windows_managed_github_feed.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")
const V = preload("res://update/windows_managed_latest_plan.gd")
const T = preload("res://update/windows_managed_https_transfer.gd")
const SIZE := 32
var owned_cache: MemoryCache
var transfer: LocalTransport
var busy := false
var key: CryptoKey
var crypto := Crypto.new()
var present_api := "kept-installed-api".to_utf8_buffer()
var optional_data := "previous-release-computer-file".to_utf8_buffer()

class FakeFeed extends Feed:
	signal update_offer_changed
	signal sidebar_update_busy_changed(busy: bool)
	var latest_info := {"version": "1.5.0.6"}
	var result := {}
	var proof: Dictionary
	var verifier: Callable
	var run_transfer: Callable
	var locked := false
	var refused := 0
	func has_sidebar_update_offer() -> bool:
		return true
	func is_sidebar_update_busy() -> bool:
		return locked
	func install_sidebar_update() -> Dictionary:
		if locked:
			refused += 1
			return {"ok": false}
		locked = true
		result = await check(proof, verifier)
		if result.get("ok", false):
			var auth := reauthorize_for_stage(result["lease"], proof, verifier)
			result = {"ok": await run_transfer.call(auth)}
		locked = false
		return result
	var replies: Dictionary = {}
	var seen: Array[String] = []
	func _windows() -> bool:
		return true
	func _request(url: String, _mime: String, _cap: int) -> Dictionary:
		seen.append(url)
		return replies.get(url, {})

class MiniMain extends Control:
	func _set_status(_message: String, _temporary := false, _warning := false) -> void:
		pass

func _initialize() -> void:
	run.call_deferred()

func _hash(data: PackedByteArray) -> PackedByteArray:
	var sha := HashingContext.new()
	sha.start(HashingContext.HASH_SHA256)
	sha.update(data)
	return sha.finish()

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
	var manifest := {"schema_version": 2, "channel": "stable", "version": version,
		"windows_managed": {"schema": V.SCHEMA, "target_version": version, "target_commit": "a".repeat(40),
		"min_compatible_version": "1.5.0.5", "layout": V.LAYOUT, "managed_files": rows, "blobs": blobs}}
	var raw := JSON.stringify(manifest).to_utf8_buffer()
	var sig := crypto.sign(HashingContext.HASH_SHA256, _hash(raw), key)
	return {"raw": raw, "signature": sig, "exe": _hash(exe).hex_encode()}


func _verify(raw: PackedByteArray, sig: PackedByteArray) -> bool:
	return crypto.verify(HashingContext.HASH_SHA256, _hash(raw), sig, key)

func _proof() -> Dictionary:
	return {"version": "1.5.0.5", "layout": V.LAYOUT, "component_capable": true, "reparse_free": true,
		"files": [{"path": V.APP, "state": "present", "sha256": "a".repeat(64), "size": SIZE},
			{"path": "api/install_api.ps1", "state": "present", "sha256": _hash(present_api).hex_encode(), "size": present_api.size()},
			{"path": "computer/install_computer.ps1", "state": "present", "sha256": _hash(optional_data).hex_encode(), "size": optional_data.size()}]}


func _reply(feed: FakeFeed, version: String, signature: Dictionary, cdn: String) -> void:
	var assets: Array = []
	for i in range(2):
		var name: String = Feed.ASSET_NAMES[i]
		var api := Feed.API + "assets/" + str(i+1)
		var data: PackedByteArray = signature["raw"] if i == 0 else signature["signature"]
		assets.append({"id": i+1, "name": name, "size": data.size(), "state": "uploaded", "url": api,
			"browser_download_url": Feed.PAGE + "download/v" + version + "/" + name})
		feed.replies[api] = {"code": 200, "body": data}
	feed.replies[Feed.API + "assets/1"] = {"code": 302, "headers": PackedStringArray(["Location: " + cdn])}
	feed.replies[cdn] = {"code": 200, "body": signature["raw"]}
	feed.replies[Feed.LATEST] = {"code": 200, "body": JSON.stringify({"id": 7, "tag_name": "v" + version,
		"url": Feed.API + "7", "html_url": Feed.PAGE + "tag/v" + version, "published_at": "2026-01-01T00:00:00Z",
		"draft": false, "prerelease": false, "assets": assets}).to_utf8_buffer()}


class LocalTransport extends T:
	var port := 0
	var seen: Array[int] = []
	func _stream(url: String, size: int, offset: int, writer: Callable, valid: Callable) -> Dictionary:
		if url != V.ROOT_URL + "v1.5.0.99/tq-v2-" + ("c".repeat(32)).sha256_text() + ".part-000":
			return {}
		seen.append(offset)
		var client := HTTPClient.new()
		client.read_chunk_size = BLOCK
		if client.connect_to_host("127.0.0.1", port) != OK:
			return {}
		return await _receive(client, "/owned-fixture", size, offset, writer, valid)

class MemoryCache extends RefCounted:
	var bytes := PackedByteArray()
	var display_calls: Array[bool] = []
	var verify: Callable
	var expected := ""
	var open := false
	var sealed := false
	func begin_managed_cache(raw: PackedByteArray, sig: PackedByteArray, _digest: String, latest: String) -> bool:
		if open or latest != "1.5.0.99" or not verify.call(raw, sig):
			return false
		open = true
		return true
	func managed_part_offset(hash: String, index: int) -> int:
		return bytes.size() if open and index == 0 and expected == hash else -1
	func append_managed_part(hash: String, index: int, offset: int, chunk: PackedByteArray) -> bool:
		if not open or expected != hash or index != 0 or offset != bytes.size() or bytes.size() + chunk.size() > SIZE:
			return false
		bytes.append_array(chunk)
		return true
	func finish_managed_part(hash: String, index: int) -> bool:
		sealed = open and index == 0 and hash == expected and bytes.get_string_from_utf8().sha256_text() == hash and bytes.size() == SIZE
		return sealed
	func close_managed_cache(completed: bool) -> bool:
		open = false
		display_calls.append(completed)
		return completed and sealed

func _check(condition: bool, message: String) -> bool:
	if not condition:
		printerr("WINDOWS_MANAGED_NATIVE_RANGE_FAIL ", message)
		quit(1)
	return condition

func run() -> void:
	var port := OS.get_environment("TRENVOQ_SHORT_RANGE_PORT").to_int()
	if not _check(port > 0 and port <= 65535, "fixture loopback port not supplied"): return
	var feed := FakeFeed.new()
	root.add_child(feed)
	var main := MiniMain.new()
	root.add_child(main)
	# Keep test key entirely process local.
	key = crypto.generate_rsa(2048)
	var signed := _emit_manifest("1.5.0.99", 99)
	var cdn := Feed.CDN + "github-production-release-asset/1338731166/88d1abf0-7782-4a63-a5bf-9b1950cae936?sig=example"
	_reply(feed, "1.5.0.99", signed, cdn)
	feed.proof = _proof()
	feed.verifier = _verify
	transfer = LocalTransport.new()
	transfer.port = port
	root.add_child(transfer)
	owned_cache = MemoryCache.new()
	owned_cache.expected = ("c".repeat(32)).sha256_text()
	owned_cache.verify = _verify
	feed.run_transfer = func(auth: Dictionary) -> bool:
		return await transfer.obtain(auth, owned_cache, func() -> bool: return feed.locked and feed.is_current(auth.get("lease", "")))
	var initial := await feed.check(feed.proof, feed.verifier)
	if not _check(initial.get("ok", false) and transfer.seen.is_empty(), "background metadata only"): return
	var button := Layout._make_update_button(main, feed, "DesktopSidebarUpdateButton", Vector2(36, 36))
	main.add_child(button)
	button.pressed.emit()
	button.pressed.emit()
	while feed.locked:
		await process_frame
	if not _check(feed.refused == 1 and not feed.result.get("ok", false) and owned_cache.bytes.size() == 11 and not owned_cache.sealed,
			"drop preserves exactly 11 bytes, reentry refused"): return
	button.pressed.emit()
	while feed.locked:
		await process_frame
	if not _check(feed.result.get("ok", false) and transfer.seen == [0,11] and owned_cache.bytes.size() == 32 and owned_cache.display_calls == [false,true] and owned_cache.sealed, "explicit resume exact file"): return
	if not _check(not transfer._validate_body(200, PackedStringArray(["Content-Length: 21"]), 21, 32, 11)
			and not transfer._validate_body(206, PackedStringArray(["Content-Length: 21", "Content-Encoding: gzip"]), 21, 32, 11), "bad headers fail"): return
	print("WINDOWS_MANAGED_NATIVE_RANGE_BUTTON_OK requests=2 offset=11 transfer_bytes=32 cache_only=true")
	quit()
