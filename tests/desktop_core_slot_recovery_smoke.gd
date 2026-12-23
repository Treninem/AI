extends SceneTree

class Fixture extends DesktopLocalRuntime:
	var owned := true
	var probes := 0
	var stops := 0
	var mode := "idle"

	func seed(selected: String) -> void:
		server_pid = 424242
		_owned_process_start = "fixture"
		_abandoned_slot_pid = server_pid
		_abandoned_slot_start = _owned_process_start
		mode = selected

	func _owned_process_matches() -> bool:
		return owned

	func _request_json(_path: String, _method: HTTPClient.Method, _payload: Dictionary, _timeout: float) -> Dictionary:
		probes += 1
		await get_tree().process_frame
		if mode == "replace":
			server_pid += 1
		if mode == "peer":
			_active_core_uses += 1
		if mode == "unknown":
			return {"ok": true, "data": [{}]}
		return {"ok": true, "data": [{"id": 0, "is_processing": mode != "idle"}]}

	func stop(_force := false) -> void:
		stops += 1
		server_pid = 0
		_abandoned_slot_pid = 0
		_abandoned_slot_start = ""

class BusyOwnedChild extends DesktopLocalRuntime:
	func _request_json(_path: String, _method: HTTPClient.Method, _payload: Dictionary, _timeout: float) -> Dictionary:
		await get_tree().process_frame
		return {"ok": true, "data": [{"id": 0, "is_processing": true}]}

func _initialize() -> void:
	call_deferred("_run")

func _require(ok: bool, label: String) -> bool:
	if not ok:
		push_error("SLOT_RECOVERY_FAIL " + label)
		quit(1)
	return ok

func _run() -> void:
	for case in ["idle", "busy", "unknown", "replace", "peer", "unowned", "other_stream", "other_use", "starting"]:
		var f := Fixture.new()
		root.add_child(f)
		f.seed(case)
		f._active_core_uses = 1
		if case == "unowned": f.owned = false
		if case == "other_stream": f._active_streams.append(HTTPClient.new())
		if case == "other_use": f._active_core_uses = 2
		if case == "starting": f.starting = true
		var start := Time.get_ticks_msec()
		var result := await f._recover_abandoned_slot(1)
		var elapsed := Time.get_ticks_msec() - start
		print("SLOT_RECOVERY_CASE ", case, " ", result, " probes=", f.probes, " stops=", f.stops, " elapsed=", elapsed)
		if case == "idle":
			if not _require(result == "released" and f.stops == 0 and f._abandoned_slot_pid == 0 and f.server_pid > 0, case): return
		elif case in ["busy", "unknown"]:
			if not _require(result == "retired" and f.stops == 1 and f.server_pid == 0 and elapsed >= SLOT_RECOVERY_MIN() and elapsed < 3200, case): return
		elif case in ["replace", "peer"]:
			if not _require(result == "deferred" and f.stops == 0, case): return
		elif case == "unowned":
			if not _require(result == "already_exited" and f.stops == 0 and f.probes == 0, case): return
		else:
			if not _require(result.is_empty() and f.stops == 0 and f.probes == 0, case): return
		f.queue_free()
		await process_frame
	# Real owned process and a separate unrelated child fixture. Only the
	# /slots response is simulated, to reproduce a slot that never releases.
	if OS.get_name() == "Linux":
		var f := BusyOwnedChild.new()
		root.add_child(f)
		var owned := OS.create_process("/bin/sleep", ["10"], false)
		var unrelated := OS.create_process("/bin/sleep", ["10"], false)
		if not _require(owned > 0 and unrelated > 0, "real process fixture startup"): return
		f.server_pid = owned
		f._owned_process_start = f._linux_process_start(owned)
		f._abandoned_slot_pid = owned
		f._abandoned_slot_start = f._owned_process_start
		f._active_core_uses = 1
		var outcome := await f._recover_abandoned_slot(1)
		var owned_gone := f._linux_process_start(owned).is_empty()
		var peer_alive := OS.is_process_running(unrelated)
		if OS.is_process_running(unrelated): OS.kill(unrelated)
		if OS.is_process_running(owned): OS.kill(owned)
		print("SLOT_RECOVERY_REAL_CHILD ", outcome, " owned_gone=", owned_gone, " unrelated_alive=", peer_alive)
		if not _require(outcome == "retired" and owned_gone and peer_alive, "real process retirement"): return
		f.queue_free()
		await process_frame
	print("TRENVOQ_SLOT_RECOVERY_SMOKE_PASS")
	quit(0)

func SLOT_RECOVERY_MIN() -> int:
	return DesktopLocalRuntime.SLOT_RECOVERY_GRACE_MSEC - 30
