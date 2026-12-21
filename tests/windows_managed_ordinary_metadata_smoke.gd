extends SceneTree
const Feed = preload("res://update/windows_managed_github_feed.gd")
class Fake extends Feed:
	var replies := {}
	var current := true
	var invalidate_at := ""
	var calls: Array[String] = []
	func _windows() -> bool:
		return true
	func is_current(lease: String) -> bool:
		return current and lease == "fresh"
	func _request(url: String, _mime: String, _cap: int) -> Dictionary:
		calls.append(url)
		if url == invalidate_at:
			current = false
		return replies.get(url, {})
func _initialize() -> void:
	run.call_deferred()
func sha(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return "sha256:" + ctx.finish().hex_encode()
func entry(feed: Fake, id: int, tag: String, name: String, bytes: PackedByteArray) -> Dictionary:
	var url := Feed.API + "assets/" + str(id)
	feed.replies[url] = {"code": 200, "body": bytes}
	return {"id": id, "name": name, "size": bytes.size(), "url": url, "state": "uploaded",
		"digest": sha(bytes), "browser_download_url": Feed.PAGE + "download/v" + tag + "/" + name}
func release(feed: Fake, version: String, rows: Array) -> void:
	var meta := {"id": 8, "url": Feed.API + "8", "html_url": Feed.PAGE + "tag/v" + version,
		"tag_name": "v" + version, "published_at": "2026-01-01", "draft": false, "prerelease": false, "assets": rows}
	feed.replies[Feed.API + "tags/v" + version] = {"code": 200, "body": JSON.stringify(meta).to_utf8_buffer()}
func run() -> void:
	var f := Fake.new()
	root.add_child(f)
	var bridge := "{}".to_utf8_buffer()
	var role := '{"purpose":"fixture"}'.to_utf8_buffer()
	var sig := PackedByteArray()
	sig.resize(512)
	sig.fill(12)
	var verify := func(body: PackedByteArray, signature: PackedByteArray) -> bool:
		return (body == bridge or body == role) and signature == sig
	release(f, "1.5.0.5", [entry(f, 1, "1.5.0.5", "update.json", bridge), entry(f, 2, "1.5.0.5", "update.sig", sig)])
	var role_rows := [entry(f, 3, "1.5.0.12", Feed.ROLE_BODY, role), entry(f, 4, "1.5.0.12", Feed.ROLE_SIGNATURE, sig)]
	release(f, "1.5.0.12", role_rows)
	var accepted := await f.load_ordinary_metadata("fresh", "1.5.0.5", "1.5.0.12", verify)
	assert(accepted.get("bridge") == bridge and accepted.get("role_signature") == sig and f.calls.size() == 6 and not f.calls.has(Feed.LATEST))
	f.calls.clear()
	assert((await f.load_ordinary_metadata("fresh", "1.5.0.4", "1.5.0.12", verify)).is_empty() and f.calls.is_empty())
	var legacy: Dictionary = f.replies[Feed.API + "tags/v1.5.0.5"]
	assert(not f._read_latest(legacy).is_empty())
	var malformed_tag := "../latest"
	assert((await f.load_ordinary_metadata("fresh", "1.5.0.5", malformed_tag, verify)).is_empty() and f.calls.is_empty())
	role_rows[0]["digest"] = "sha256:" + "0".repeat(64)
	release(f, "1.5.0.12", role_rows)
	assert((await f.load_ordinary_metadata("fresh", "1.5.0.5", "1.5.0.12", verify)).is_empty())
	role_rows[0]["digest"] = sha(role)
	release(f, "1.5.0.12", role_rows + [role_rows[0]])
	assert((await f.load_ordinary_metadata("fresh", "1.5.0.5", "1.5.0.12", verify)).is_empty())
	release(f, "1.5.0.12", role_rows)
	var false_sig := PackedByteArray()
	false_sig.resize(512)
	role_rows[1] = entry(f, 4, "1.5.0.12", Feed.ROLE_SIGNATURE, false_sig)
	release(f, "1.5.0.12", role_rows)
	assert((await f.load_ordinary_metadata("fresh", "1.5.0.5", "1.5.0.12", verify)).is_empty())
	f.invalidate_at = Feed.API + "assets/1"
	assert((await f.load_ordinary_metadata("fresh", "1.5.0.5", "1.5.0.12", verify)).is_empty())
	print("ORDINARY_ROLE_FIXED_TAG_DIGEST_DETACHED_SIGNATURE_AND_STALE_OFFER_OK")
	quit()
