extends RefCounted
## A diagnostic response only. This code never grants product startup, reads
## user://, writes files, or chooses a generation. The parent must prove the
## exact owned kernel process and signed pinned image on its own.

const ROUTE := "trenvoq-v2-inert-preflight"
const FRAME := "TQ_INERT_RELEASE_PREFLIGHT_1\n"
const CONNECT_MS := 2000
const KEEP_SOCKET_MS := 6000

static func report_if_requested(tree: SceneTree) -> void:
	if not OS.has_feature("windows") or OS.has_feature("editor") \
			or not OS.has_feature("trenvoq_generation_secondary") \
			or DisplayServer.get_name() != "headless":
		return
	var route := _route(OS.get_cmdline_user_args())
	if route.is_empty():
		return
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	if not _version_ok(version):
		return

	var peer := StreamPeerTCP.new()
	# CLI supplies routing data only. This remains an inert secondary whether
	# the socket is missing, untrusted, or reports success.
	if peer.connect_to_host("127.0.0.1", route["port"]) != OK:
		return
	var deadline := Time.get_ticks_msec() + CONNECT_MS
	while Time.get_ticks_msec() < deadline:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTING:
			break
		await tree.process_frame
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		peer.disconnect_from_host()
		return
	var message := (FRAME + str(route["nonce"]) + "\n" + version + "\n").to_ascii_buffer()
	var sent := 0
	while sent < message.size() and Time.get_ticks_msec() < deadline:
		var result := peer.put_partial_data(message.slice(sent))
		if result[0] != OK:
			break
		sent += int(result[1])
		if sent < message.size():
			await tree.process_frame
	if sent == message.size():
		# Keep the reciprocal kernel 4-tuple available while the supervisor
		# confirms the same process/file before and after consuming the frame.
		await tree.create_timer(KEEP_SOCKET_MS / 1000.0).timeout
	peer.disconnect_from_host()

static func _route(args: PackedStringArray) -> Dictionary:
	if args.size() != 3 or args[0] != ROUTE:
		return {}
	var port := args[1]
	if not _decimal(port, 5) or int(port) < 1024 or int(port) > 65535:
		return {}
	if args[2].length() != 32:
		return {}
	for i in 32:
		if not "0123456789abcdef".contains(args[2][i]):
			return {}
	return {"port": int(port), "nonce": args[2]}

static func _version_ok(value: String) -> bool:
	var parts := value.split(".")
	if parts.size() != 4:
		return false
	for part in parts:
		if not _decimal(part, 5) or int(part) > 65535:
			return false
	return true

static func _decimal(value: String, cap: int) -> bool:
	if value.is_empty() or value.length() > cap or (value.length() > 1 and value[0] == "0"):
		return false
	for i in value.length():
		if not "0123456789".contains(value[i]):
			return false
	return true
