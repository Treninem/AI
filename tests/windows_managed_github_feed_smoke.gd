extends SceneTree
const Feed = preload("res://update/windows_managed_github_feed.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")
const V = preload("res://update/windows_managed_latest_plan.gd")
const SIZE := 32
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
	func has_sidebar_update_offer() -> bool:
		return true
	func is_sidebar_update_busy() -> bool:
		return false
	func install_sidebar_update() -> Dictionary:
		result = await check(proof, verifier)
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
			{"path": "computer/install_computer.ps1", "state": "missing"}]}


func _check(condition: bool, message: String) -> bool:
	if not condition:
		printerr("MANAGED_GITHUB_FEED_FAIL ", message)
		quit(1)
	return condition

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

func run() -> void:
	var feed := FakeFeed.new()
	root.add_child(feed)
	var main := MiniMain.new()
	root.add_child(main)
	feed.proof = _proof()
	feed.verifier = _verify
	var button := Layout._make_update_button(main, feed, "DesktopSidebarUpdateButton", Vector2(36, 36))
	main.add_child(button)
	key = crypto.generate_rsa(2048)
	var signed_old := _emit_manifest("1.5.0.6", 6)
	var signed_new := _emit_manifest("1.5.0.99", 99)
	var cdn := Feed.CDN + "github-production-release-asset/1338731166/88d1abf0-7782-4a63-a5bf-9b1950cae936?sig=example%20fixture"
	_reply(feed, "1.5.0.6", signed_old, cdn)
	var prior := await feed.check(_proof(), _verify)
	if not _check(prior.get("ok", false), "discovery"): return
	_reply(feed, "1.5.0.99", signed_new, cdn)
	feed.seen.clear()
	button.pressed.emit()
	if not _check(feed.result.get("ok", false) and feed.result["plan"]["latest"] == "1.5.0.99", "click joined exact latest"): return
	if not _check(feed.seen == [Feed.LATEST, Feed.API + "assets/1", cdn, Feed.API + "assets/2"], "exact order, no packages"): return
	if not _check(not feed.is_current(prior["lease"]), "old lease invalidated"): return
	var check := feed.reauthorize_for_stage(feed.result["lease"], _proof(), _verify)
	if not _check(check.get("ok", false) and check["raw"] == signed_new["raw"], "intake preserves original bytes"): return
	_reply(feed, "1.5.0.99", signed_old, cdn)
	button.pressed.emit()
	if not _check(not feed.result.get("ok", false), "valid signature for stale version never selected"): return
	_reply(feed, "1.5.0.99", signed_new, "https://release-assets.githubusercontent.com.evil.invalid/a")
	feed.seen.clear()
	button.pressed.emit()
	if not _check(not feed.result.get("ok", false) and feed.seen.size() == 2, "foreign redirect never fetched"): return
	var foreign_repo := cdn.replace("/1338731166/", "/42/")
	if not _check(feed._approved_cdn_location(PackedStringArray(["Location: " + foreign_repo])).is_empty(), "different repo on same CDN rejected"): return
	var headers := PackedStringArray(["Location: " + cdn, "location: " + cdn])
	if not _check(feed._approved_cdn_location(headers).is_empty(), "ambiguous redirect rejected"): return
	print("MANAGED_GITHUB_FEED_BUTTON_OK target=1.5.0.99 cases=5 requests=4 no_payload")
	quit()
