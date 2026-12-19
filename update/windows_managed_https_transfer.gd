extends Node
## A Windows service owns all cache handles and independently authorizes the
## signed plan. This driver passes bounded bytes, never destination paths.
const Cache = preload("res://update/windows_managed_blob_cache.gd")
const Feed = preload("res://update/windows_managed_github_feed.gd")
const Version = preload("res://update/windows_managed_latest_plan.gd")
const BLOCK := 64 * 1024
const DEADLINE := 300000
const NATIVE_METHODS := [&"begin_managed_cache", &"managed_part_offset", &"append_managed_part",
	&"finish_managed_part", &"close_managed_cache"]
var _running := false
var _routes := Feed.new()

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_routes.free()

func obtain(authorization: Dictionary, service: Object, valid: Callable) -> bool:
	if _running or not valid.is_valid() or not valid.call() or not is_instance_valid(service):
		return false
	var plan: Variant = authorization.get("plan")
	if not plan is Dictionary:
		return false
	var selection := Cache.new()._validated_selection(plan)
	if selection.is_empty() or not authorization.get("raw") is PackedByteArray or not authorization.get("signature") is PackedByteArray \
			or authorization.get("latest") != plan.get("latest") or not authorization.get("manifest_sha256") is String:
		return false
	for method in NATIVE_METHODS:
		if not service.has_method(method):
			return false
	_running = true
	# Passing signed bytes and binding facts, not a plan to trust. Receiver
	# derives the authorized downloads independently from held inventory.
	var begun: Variant = service.call(&"begin_managed_cache", authorization["raw"], authorization["signature"],
		authorization["manifest_sha256"], authorization["latest"])
	var verified := false
	if begun is bool and begun:
		verified = await _obtain(selection["assets"], service, valid)
		if is_instance_valid(service):
			var closed: Variant = service.call(&"close_managed_cache", verified and valid.call())
			verified = verified and closed is bool and closed
		else:
			verified = false
	_running = false
	return verified and valid.call()

func _obtain(assets: Dictionary, service: Object, valid: Callable) -> bool:
	var hashes := assets.keys()
	hashes.sort()
	for hash in hashes:
		var parts: Array = assets[hash]["parts"]
		for index in range(parts.size()):
			if not valid.call() or not is_instance_valid(service):
				return false
			var part: Dictionary = parts[index]
			var size: int = part["size"]
			var offset: Variant = service.call(&"managed_part_offset", hash, index)
			if not offset is int or offset < 0 or offset > size:
				return false
			if offset < size:
				var writer := func(pos: int, data: PackedByteArray) -> bool:
					if not valid.call() or not is_instance_valid(service) or data.is_empty() or data.size() > BLOCK:
						return false
					var written: Variant = service.call(&"append_managed_part", hash, index, pos, data)
					return written is bool and written
				if not await _transfer(part["url"], size, offset, writer, valid):
					return false
			if not valid.call() or not is_instance_valid(service):
				return false
			var finished: Variant = service.call(&"finish_managed_part", hash, index)
			if not finished is bool or not finished:
				return false
	return true

func _transfer(url: String, size: int, offset: int, writer: Callable, valid: Callable) -> bool:
	var answer := await _stream(url, size, offset, writer, valid)
	if answer.get("code", 0) == 302 and valid.call():
		var redirect := _routes._approved_cdn_location(answer.get("headers", PackedStringArray()))
		if redirect.is_empty():
			return false
		answer = await _stream(redirect, size, offset, writer, valid)
	return answer.get("ok", false)

func _stream(url: String, size: int, offset: int, writer: Callable, valid: Callable) -> Dictionary:
	if not is_inside_tree() or not valid.call() or size <= 0 or size > Version.CHUNK_BYTES or offset < 0 or offset >= size:
		return {}
	var host := "github.com"
	var path := ""
	if url.begins_with(Version.ROOT_URL):
		var route := RegEx.new()
		if route.compile("^v[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+/tq-v2-[0-9a-f]{64}\\.part-[0-9]{3}$") != OK \
				or route.search(url.substr(Version.ROOT_URL.length())) == null:
			return {}
		path = url.substr("https://github.com".length())
	else:
		host = "release-assets.githubusercontent.com"
		path = _routes._cdn_remainder(url)
	if path.is_empty():
		return {}
	var client := HTTPClient.new()
	client.read_chunk_size = BLOCK
	if client.connect_to_host(host, 443, TLSOptions.client()) != OK:
		return {}
	return await _receive(client, path, size, offset, writer, valid)

func _receive(client: HTTPClient, path: String, size: int, offset: int, writer: Callable, valid: Callable) -> Dictionary:
	var end_ms := Time.get_ticks_msec() + DEADLINE
	while client.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		if not valid.call() or Time.get_ticks_msec() >= end_ms or client.poll() != OK:
			return {}
		await get_tree().process_frame
	if client.get_status() != HTTPClient.STATUS_CONNECTED:
		return {}
	var request := PackedStringArray(["User-Agent: TRENVOQ-Updater", "Accept: application/octet-stream", "Accept-Encoding: identity"])
	if offset > 0:
		request.append("Range: bytes=%d-" % offset)
	if client.request(HTTPClient.METHOD_GET, path, request) != OK:
		return {}
	while client.get_status() == HTTPClient.STATUS_REQUESTING:
		if not valid.call() or Time.get_ticks_msec() >= end_ms or client.poll() != OK:
			return {}
		await get_tree().process_frame
	if not client.has_response():
		return {}
	var code := client.get_response_code()
	var headers := client.get_response_headers()
	if code == 302:
		return {"code": 302, "headers": headers}
	if not _validate_body(code, headers, client.get_response_body_length(), size, offset):
		return {}
	var pos := offset
	while client.get_status() == HTTPClient.STATUS_BODY:
		if not valid.call() or Time.get_ticks_msec() >= end_ms or client.poll() != OK:
			return {}
		var bytes := client.read_response_body_chunk()
		if not bytes.is_empty():
			if bytes.size() > size - pos or bytes.size() > BLOCK or not writer.call(pos, bytes):
				return {}
			pos += bytes.size()
		await get_tree().process_frame
	return {"ok": valid.call() and pos == size and client.get_status() in
		[HTTPClient.STATUS_CONNECTED, HTTPClient.STATUS_DISCONNECTED]}

func _validate_body(code: int, headers: PackedStringArray, reported: int, size: int, offset: int) -> bool:
	if offset < 0 or offset >= size or reported != size - offset or code != (200 if offset == 0 else 206):
		return false
	var seen := {}
	for header in headers:
		var colon := header.find(":")
		if colon <= 0:
			return false
		var field := header.left(colon).strip_edges().to_lower()
		if field not in ["content-encoding", "content-length", "content-range", "transfer-encoding"]:
			continue
		if seen.has(field):
			return false
		seen[field] = header.substr(colon + 1).strip_edges()
	if seen.has("transfer-encoding") or seen.get("content-encoding", "identity") != "identity" \
			or seen.get("content-length") != str(size - offset):
		return false
	return not seen.has("content-range") if offset == 0 else seen.get("content-range") == "bytes %d-%d/%d" % [offset, size-1, size]
