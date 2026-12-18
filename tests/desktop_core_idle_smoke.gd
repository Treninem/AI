extends SceneTree

class SimulatedCore extends DesktopLocalRuntime:
	var launches := 0
	var stops := 0
	func _ensure_server(_model_absolute_path: String) -> Dictionary:
		if server_pid == 0:
			launches += 1
			server_pid = 42
		return {"ok": true}
	func stop(_force := false) -> void:
		stops += 1
		server_pid = 0

func _initialize() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
	return ok

func _run() -> void:
	var core := SimulatedCore.new()
	root.add_child(core)
	var ok := _require(core.launches == 0 and core._idle_timer.is_stopped(), "idle timer must not launch Core")
	await core.ensure_server("synthetic")
	var deadline := core._last_core_use_msec + DesktopLocalRuntime.IDLE_RELEASE_MSEC
	ok = _require(not core._idle_release_due(deadline - 1) and core._idle_release_due(deadline), "wrong precise idle threshold") and ok
	core._begin_core_use()
	ok = _require(not core._idle_release_due(deadline + 1) and core._idle_timer.is_stopped(), "must not release during a request") and ok
	core._finish_core_use()
	deadline = core._last_core_use_msec + DesktopLocalRuntime.IDLE_RELEASE_MSEC
	core.starting = true
	ok = _require(not core._idle_release_due(deadline + 1), "must not release during warmup") and ok
	core.starting = false
	var stream := HTTPClient.new()
	core._active_streams.append(stream)
	ok = _require(not core._idle_release_due(deadline + 1), "must not release during stream activity") and ok
	core._active_streams.clear()
	core._last_core_use_msec = Time.get_ticks_msec() - DesktopLocalRuntime.IDLE_RELEASE_MSEC
	core._on_idle_timeout()
	ok = _require(core.stops == 1 and core.launches == 1, "idle timeout should stop, not relaunch") and ok
	await core.ensure_server("synthetic")
	ok = _require(core.launches == 2, "subsequent explicit use should start again") and ok
	core.queue_free()
	await process_frame
	if OS.get_name() == "Linux":
		ok = (await _run_linux_owned_process()) and ok
	if ok:
		print("DESKTOP_CORE_IDLE_SMOKE_PASS")
	quit(0 if ok else 1)

func _run_linux_owned_process() -> bool:
	# Two short local sleep fixtures, not a model or network service.
	var core := DesktopLocalRuntime.new()
	root.add_child(core)
	var owned := OS.create_process("/bin/sleep", ["8"], false)
	var other := OS.create_process("/bin/sleep", ["8"], false)
	if owned <= 0 or other <= 0:
		push_error("Could not start test fixture processes")
		for pid in [owned, other]:
			if pid > 0: OS.kill(pid)
		return false
	core.server_pid = owned
	core._owned_process_start = core._linux_process_start(owned)
	var ok := _require(core._owned_process_matches(), "owned fixture process identity unavailable")
	core._last_core_use_msec = Time.get_ticks_msec() - DesktopLocalRuntime.IDLE_RELEASE_MSEC
	core._on_idle_timeout()
	await create_timer(0.1).timeout
	ok = _require(core._linux_process_start(owned).is_empty() and OS.is_process_running(other), "idle release must kill only the owned child") and ok
	# Simulate a stale PID: this fixture is still live but the recorded identity differs.
	core.server_pid = other
	core._owned_process_start = "mismatching-start"
	core._on_idle_timeout()
	ok = _require(OS.is_process_running(other), "must not kill a mismatched process") and ok
	if not core._linux_process_start(owned).is_empty(): OS.kill(owned)
	if OS.is_process_running(other): OS.kill(other)
	core.queue_free()
	await process_frame
	return ok
