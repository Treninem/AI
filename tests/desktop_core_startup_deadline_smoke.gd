extends SceneTree

class FixtureCore extends DesktopLocalRuntime:
	var ticks := 1000
	var elapsed := 60
	var reply_ok := false
	var owned := true
	var ending := ""
	var timeouts: Array[float] = []

	func _startup_ticks_ms() -> int:
		return ticks

	func _owned_process_matches() -> bool:
		return owned

	func _request_json(_path: String, _method: HTTPClient.Method, _payload: Dictionary, timeout: float) -> Dictionary:
		timeouts.append(timeout)
		ticks += elapsed
		if ending == "replaced":
			server_pid += 1
		elif ending == "exited":
			owned = false
		return {"ok": reply_ok}

	func stop(_force := false) -> void:
		pass # This fixture has no real process.

func _init() -> void:
	call_deferred("_run")

func _case(elapsed: int, ok: bool, ending: String, expected: String, expected_count: int) -> bool:
	var fixture := FixtureCore.new()
	root.add_child(fixture)
	fixture.starting = true
	fixture.server_pid = 321
	fixture.elapsed = elapsed
	fixture.reply_ok = ok
	fixture.ending = ending
	var result := await fixture._wait_for_start_health(321, 1100)
	# The remaining 100ms cap is passed to HTTP, not a full second.
	var good := result == expected and fixture.timeouts.size() == expected_count and is_equal_approx(fixture.timeouts[0], 0.1)
	if expected_count == 2:
		good = good and is_equal_approx(fixture.timeouts[1], 0.04)
	if not good:
		push_error("Startup deadline mismatch: %s %s" % [result, fixture.timeouts])
	fixture.queue_free()
	await process_frame
	return good

func _run() -> void:
	var ok := await _case(60, false, "", "timeout", 2)
	ok = (await _case(60, true, "", "ready", 1)) and ok
	ok = (await _case(100, true, "", "timeout", 1)) and ok
	ok = (await _case(60, true, "replaced", "cancelled", 1)) and ok
	ok = (await _case(60, true, "exited", "exited", 1)) and ok
	if ok:
		print("TRENVOQ_CORE_START_DEADLINE_OK probe_caps=true late_ready_rejected=true replacement_safe=true")
	quit(0 if ok else 1)
