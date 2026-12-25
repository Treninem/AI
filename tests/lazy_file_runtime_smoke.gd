extends SceneTree

class FixtureClient extends FileIntelligenceClient:
	var launches := 0
	var port := 0
	var server := TCPServer.new()
	var requests: Array[String] = []

	func runtime_is_installed() -> bool:
		return true

	func _desktop_service_supported() -> bool:
		return true

	func _desktop_service_url() -> String:
		return "http://127.0.0.1:%d" % port

	func _start_backend_if_installed() -> void:
		if server.is_listening():
			return
		launches += 1
		assert(server.listen(port, "127.0.0.1") == OK)

	func _process(_delta: float) -> void:
		if not server.is_listening() or not server.is_connection_available():
			return
		var peer := server.take_connection()
		peer.set_no_delay(true)
		# HTTPRequest sends its request after the TCP connection is accepted.
		while peer.get_available_bytes() == 0:
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				return
			await get_tree().process_frame
		var path := peer.get_utf8_string(peer.get_available_bytes()).split(" ")[1]
		requests.append(path)
		var data := '{"ok":true,"backend":"AuroraFileIntelligence"}'
		peer.put_data(("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n%s" % [data.length(), data]).to_utf8_buffer())
		peer.disconnect_from_host()

func _init() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
		quit(1)
	return ok

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var probe := TCPServer.new()
	if not _require(probe.listen(0, "127.0.0.1") == OK, "Could not reserve a loopback-only fixture port"):
		return
	var client := FixtureClient.new()
	client.port = probe.get_local_port()
	probe.stop()
	root.add_child(client)
	await process_frame
	if not _require(client.launches == 0, "Boot started a File Intelligence subprocess"):
		return
	var passive := await client._request("/health", HTTPClient.METHOD_GET, {}, 1.0, false, false)
	if not _require(not passive.get("ok", true) and client.launches == 0, "Passive health started File Intelligence"):
		return
	var result := await client._request("/analyze", HTTPClient.METHOD_POST, {}, 2.0)
	if not _require(result.get("ok", false) and client.launches == 1 and client.requests == ["/ready", "/analyze"], "Cold operation did not start once and wait for readiness: %s %s" % [result, client.requests]):
		return
	result = await client._request("/analyze", HTTPClient.METHOD_POST, {}, 2.0)
	if not _require(result.get("ok", false) and client.launches == 1, "An already-running service was started again"):
		return
	client.server.stop()
	result = await client._request("/analyze", HTTPClient.METHOD_POST, {}, 2.0)
	if not _require(result.get("ok", false) and client.launches == 2, "Next use did not restart after idle stop"):
		return
	client.server.stop()
	print("TRENVOQ_FILE_RUNTIME_LAZY_OK boot=false passive=false cold_launch=once reuse=true restart=true")
	quit(0)
