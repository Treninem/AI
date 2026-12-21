extends Node
## Opt-in Windows managed-v2 discovery only. No package download or activation.
## Call once per background check, and again from the explicit update click.
const Intake = preload("res://update/windows_managed_feed_intake.gd")
const Previous = preload("res://update/windows_component_previous.gd")
const Plan = preload("res://update/windows_component_plan.gd")
const API := "https://api.github.com/repos/Treninem/AI/releases/"
const LATEST := API + "latest"
const CDN := "https://release-assets.githubusercontent.com/"
const PAGE := "https://github.com/Treninem/AI/releases/"
const META_LIMIT := 2 * 1024 * 1024
const ASSET_NAMES := ["update.json", "update.sig"]
const BRIDGE_VERSION := "1.5.0.5"
const ROLE_BODY := "windows-retained-cache.v3.json"
const ROLE_SIGNATURE := "windows-retained-cache.v3.sig"
const ROLE_ASSETS := [ROLE_BODY, ROLE_SIGNATURE]
var _intake := Intake.new()
var _busy := false

func check(local_proof: Dictionary, verify: Callable) -> Dictionary:
	if not _windows():
		return {"ok": false, "reason": "windows_only"}
	if _busy:
		return {"ok": false, "reason": "check_in_progress"}
	_busy = true
	var result := await _check_once(local_proof, verify)
	_busy = false
	return result

func _windows() -> bool:
	return OS.get_name() == "Windows"

func _check_once(proof: Dictionary, verify: Callable) -> Dictionary:
	var attempt := _intake.begin_authoritative_check("stable")
	var meta := await _request(LATEST, "application/vnd.github+json", META_LIMIT)
	var release := _read_latest(meta)
	if release.is_empty() or not _intake.confirm_authoritative_latest(attempt, release["version"]):
		return _refuse(attempt, "invalid_official_latest")
	var raw := await _fetch_asset(release["assets"]["update.json"])
	if raw.is_empty():
		return _refuse(attempt, "latest_manifest_unavailable")
	var sig := await _fetch_asset(release["assets"]["update.sig"])
	if sig.is_empty():
		return _refuse(attempt, "latest_signature_unavailable")
	var result := _intake.accept_authoritative_response(attempt, raw, sig, verify, proof)
	if not result.get("ok", false):
		_intake.fail_authoritative_check(attempt)
	return result

func invalidate() -> void:
	_intake.invalidate()

func is_current(lease: String) -> bool:
	return _intake.is_current(lease)

func reauthorize_for_stage(lease: String, fresh_proof: Dictionary, verify: Callable) -> Dictionary:
	return _intake.reauthorize_for_stage(lease, fresh_proof, verify)

# User-confirmed transfer lane only. Does not publish or select an update.
# The freshly signed target bytes are kept from the existing /latest intent;
# separately pinned tag assets only supply its helper role and the installed bridge.
func load_ordinary_metadata(lease: String, installed: String, target: String, verify: Callable) -> Dictionary:
	if not _windows() or _busy or installed != BRIDGE_VERSION or target == installed or Plan._version(target).is_empty() \
			or not verify.is_valid() or not is_current(lease):
		return {}
	_busy = true
	var result := await _load_ordinary_metadata_once(lease, target, verify)
	_busy = false
	return result

func _load_ordinary_metadata_once(lease: String, target: String, verify: Callable) -> Dictionary:
	var bridge_release := _read_latest(await _request(API + "tags/v" + BRIDGE_VERSION, "application/vnd.github+json", META_LIMIT),
		ASSET_NAMES, BRIDGE_VERSION, true)
	if not is_current(lease) or bridge_release.is_empty():
		return {}
	var bridge := await _fetch_pinned_asset(bridge_release["assets"]["update.json"])
	if not is_current(lease) or bridge.is_empty():
		return {}
	var bridge_sig := await _fetch_pinned_asset(bridge_release["assets"]["update.sig"])
	if not is_current(lease) or bridge_sig.is_empty() or not verify.call(bridge, bridge_sig):
		return {}
	var target_release := _read_latest(await _request(API + "tags/v" + target, "application/vnd.github+json", META_LIMIT),
		ROLE_ASSETS, target, true)
	if not is_current(lease) or target_release.is_empty():
		return {}
	var role := await _fetch_pinned_asset(target_release["assets"][ROLE_BODY])
	if not is_current(lease) or role.is_empty():
		return {}
	var role_sig := await _fetch_pinned_asset(target_release["assets"][ROLE_SIGNATURE])
	if not is_current(lease) or role_sig.is_empty() or not verify.call(role, role_sig):
		return {}
	# The native caller independently checks all three detached signatures,
	# the signed target/bridge/helper digest bindings, current image and consent.
	return {"bridge": bridge, "bridge_signature": bridge_sig, "role": role, "role_signature": role_sig}

func _fetch_pinned_asset(asset: Dictionary) -> PackedByteArray:
	var raw := await _fetch_asset(asset)
	var hash := HashingContext.new()
	if raw.is_empty() or hash.start(HashingContext.HASH_SHA256) != OK or hash.update(raw) != OK \
			or "sha256:" + hash.finish().hex_encode() != asset.get("digest"):
		return PackedByteArray()
	return raw

func _refuse(attempt: int, reason: String) -> Dictionary:
	_intake.fail_authoritative_check(attempt)
	return {"ok": false, "reason": reason}

func _github_id(value: Variant) -> String:
	# Godot's JSON numeric values are doubles; never format an inexact ID.
	if not (value is int or value is float) or not is_finite(float(value)):
		return ""
	if value <= 0 or value >= 9007199254740992 or float(int(value)) != float(value):
		return ""
	return str(int(value))

func _read_latest(response: Dictionary, wanted: Array = ASSET_NAMES, exact_version: String = "",
		require_digest: bool = false) -> Dictionary:
	var raw: PackedByteArray = response.get("body", PackedByteArray())
	if response.get("code", 0) != 200 or raw.is_empty() or raw.size() > META_LIMIT:
		return {}
	var json := raw.get_string_from_utf8()
	if json.to_utf8_buffer() != raw or not _intake._unambiguous_json(json):
		return {}
	var item: Variant = JSON.parse_string(json)
	if not item is Dictionary or not item.get("draft") is bool or item["draft"] or not item.get("prerelease") is bool or item["prerelease"]:
		return {}
	var release_id := _github_id(item.get("id"))
	var tag: Variant = item.get("tag_name")
	if release_id.is_empty() or not tag is String or not tag.begins_with("v") or Plan._version(tag.substr(1)).is_empty():
		return {}
	if (not exact_version.is_empty() and tag != "v" + exact_version) or item.get("url") != API + release_id \
			or item.get("html_url") != PAGE + "tag/" + tag:
		return {}
	if not item.get("published_at") is String or str(item["published_at"]).is_empty():
		return {}
	var assets: Variant = item.get("assets")
	if not assets is Array or assets.size() > 1000:
		return {}
	var selected := {}
	var ids := {}
	for asset in assets:
		if not asset is Dictionary:
			return {}
		var name: Variant = asset.get("name")
		if not name in wanted:
			continue
		var asset_id := _github_id(asset.get("id"))
		var size := _github_id(asset.get("size"))
		var limit: int = Previous.MAX_MANIFEST if name == "update.json" else (16384 if name == ROLE_BODY else Previous.MAX_SIGNATURE)
		if selected.has(name) or ids.has(asset_id) or asset_id.is_empty() or size.is_empty() or size.to_int() > limit:
			return {}
		if name == "update.sig" and size.to_int() < Previous.MIN_SIGNATURE:
			return {}
		if (name == ROLE_SIGNATURE or (require_digest and name == "update.sig")) and size.to_int() != 512:
			return {}
		var asset_digest: Variant = asset.get("digest")
		if require_digest and (not asset_digest is String or not asset_digest.begins_with("sha256:") \
				or not _lower_sha256(asset_digest.substr(7))):
			return {}
		if asset.get("state") != "uploaded" or asset.get("url") != API + "assets/" + asset_id \
				or asset.get("browser_download_url") != PAGE + "download/" + tag + "/" + name:
			return {}
		ids[asset_id] = true
		selected[name] = {"url": API + "assets/" + asset_id, "size": size.to_int()}
		if require_digest:
			selected[name]["digest"] = asset_digest
	return {"version": tag.substr(1), "assets": selected} if selected.size() == wanted.size() else {}

func _lower_sha256(value: String) -> bool:
	if value.length() != 64:
		return false
	for i in range(64):
		if not "0123456789abcdef".contains(value[i]):
			return false
	return true

func _fetch_asset(asset: Dictionary) -> PackedByteArray:
	var reply := await _request(asset["url"], "application/octet-stream", asset["size"])
	if reply.get("code") == 302:
		var url := _approved_cdn_location(reply.get("headers", PackedStringArray()))
		if url.is_empty():
			return PackedByteArray()
		reply = await _request(url, "application/octet-stream", asset["size"])
	var raw: PackedByteArray = reply.get("body", PackedByteArray())
	return raw if reply.get("code") == 200 and raw.size() == asset["size"] else PackedByteArray()

func _approved_cdn_location(headers: PackedStringArray) -> String:
	var candidate := ""
	var count := 0
	for header in headers:
		var colon := header.find(":")
		if colon >= 0 and header.left(colon).strip_edges().to_lower() == "location":
			candidate = header.substr(colon + 1).strip_edges()
			count += 1
	return candidate if count == 1 and _cdn_remainder(candidate) != "" else ""

func _cdn_remainder(url: String) -> String:
	if not url.begins_with(CDN) or url.length() > 8192:
		return ""
	var suffix := url.substr(CDN.length())
	var shape := RegEx.new()
	if shape.compile("^github-production-release-asset/1338731166/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\?[A-Za-z0-9_~!$&'()*+,;=:@/?%.-]+$") != OK:
		return ""
	return "/" + suffix if shape.search(suffix) != null else ""

func _request(url: String, mime: String, cap: int) -> Dictionary:
	# HTTPClient does not follow redirects. No proxy config, credentials,
	# custom TLS roots, inherited authorization headers or signed URL logging.
	if not is_inside_tree() or cap <= 0 or cap > Previous.MAX_MANIFEST:
		return {}
	var host := "api.github.com"
	var path := ""
	var asset_suffix := url.substr((API + "assets/").length()) if url.begins_with(API + "assets/") else ""
	var tag_prefix := API + "tags/v"
	var exact_tag := url.begins_with(tag_prefix) and not Plan._version(url.substr(tag_prefix.length())).is_empty()
	if url == LATEST or exact_tag or (not asset_suffix.is_empty() and _github_id(asset_suffix.to_int()) == asset_suffix):
		path = url.substr("https://api.github.com".length())
	else:
		host = "release-assets.githubusercontent.com"
		path = _cdn_remainder(url)
	if path.is_empty():
		return {}
	var client := HTTPClient.new()
	if client.connect_to_host(host, 443, TLSOptions.client()) != OK:
		return {}
	var end_ms := Time.get_ticks_msec() + 25000
	while client.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		if Time.get_ticks_msec() >= end_ms or client.poll() != OK:
			return {}
		await get_tree().process_frame
	if client.get_status() != HTTPClient.STATUS_CONNECTED:
		return {}
	var headers := PackedStringArray(["Accept: " + mime, "User-Agent: TRENVOQ-Updater", "Cache-Control: no-cache", "Accept-Encoding: identity"])
	if host == "api.github.com":
		headers.append("X-GitHub-Api-Version: 2022-11-28")
	if client.request(HTTPClient.METHOD_GET, path, headers) != OK:
		return {}
	while client.get_status() == HTTPClient.STATUS_REQUESTING:
		if Time.get_ticks_msec() >= end_ms or client.poll() != OK:
			return {}
		await get_tree().process_frame
	if not client.has_response():
		return {}
	var code := client.get_response_code()
	var response_headers := client.get_response_headers()
	if code != 200:
		return {"code": code, "headers": response_headers}
	var reported := client.get_response_body_length()
	if reported > cap:
		return {}
	var bytes := PackedByteArray()
	while client.get_status() == HTTPClient.STATUS_BODY:
		if Time.get_ticks_msec() >= end_ms or client.poll() != OK:
			return {}
		var chunk := client.read_response_body_chunk()
		if chunk.size() > cap - bytes.size():
			return {}
		bytes.append_array(chunk)
		if chunk.is_empty():
			await get_tree().process_frame
	if not client.get_status() in [HTTPClient.STATUS_CONNECTED, HTTPClient.STATUS_DISCONNECTED] or (reported >= 0 and bytes.size() != reported) or (reported < 0 and client.get_status() != HTTPClient.STATUS_CONNECTED):
		return {}
	return {"code": code, "body": bytes}
