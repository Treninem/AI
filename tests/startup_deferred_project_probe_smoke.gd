extends SceneTree

var calls: Array[String] = []

class BootstrapProbe extends AuroraAutonomousCoordinator:
	var modes: Array[bool] = []
	var initial_requested := false
	func _ready() -> void:
		pass
	func _bind_existing() -> void:
		pass
	func _minimum_integration_ready() -> bool:
		return true
	func _register_coordination_tools() -> void:
		pass
	func synchronize_all(include_project_observations := true) -> Dictionary:
		modes.append(include_project_observations)
		return {"compatible": true}
	func _run_initial_cycle() -> void:
		initial_requested = true

func _initialize() -> void:
	call_deferred("_run")

func _probe(label: String, value: Dictionary, _args: Dictionary) -> Dictionary:
	calls.append(label)
	return value

func _need(ok: bool, label: String) -> bool:
	if not ok:
		push_error("Deferred project observation failed: " + label)
		quit(44)
	return ok

func _run() -> void:
	var coordinator := AuroraAutonomousCoordinator.new()
	var tools := ToolRegistry.new()
	coordinator.tools = tools
	tools.register_tool("git_status", "fixture", {}, func(args): return _probe("git", {"ok": true}, args))
	tools.register_tool("project_index_status", "fixture", {}, func(args): return _probe("index_status", {"ok": true, "files": 0}, args))
	tools.register_tool("index_project", "fixture", {}, func(args): return _probe("index", {"ok": true}, args))
	var startup := {}
	await coordinator._collect_windows_project_observations(startup, false)
	if not _need(calls.is_empty(), "startup did not invoke any project tool"): return
	if not _need(startup == {"project_observations_deferred":true}, "explicit deferred state, not fabricated success"): return
	var cycle := {}
	await coordinator._collect_windows_project_observations(cycle, true)
	if not _need(calls == ["git","index_status","index"], "ordinary cycle retains all original probes and order"): return
	if not _need(cycle.has("git_status") and cycle.has("project_index") and cycle.has("project_index_refresh"), "full observations retained"): return
	calls.clear()
	tools.register_tool("project_index_status", "fixture", {}, func(args): return _probe("index_status", {"ok": true, "files": 9}, args))
	var indexed := {}
	await coordinator._collect_windows_project_observations(indexed, true)
	if not _need(calls == ["git","index_status"] and not indexed.has("project_index_refresh"), "already indexed avoids duplicate refresh"): return
	var bootstrap := BootstrapProbe.new()
	bootstrap.tools = tools
	bootstrap.autonomous_enabled = true
	bootstrap.set_master_authorized(true)
	root.add_child(bootstrap)
	await bootstrap._bootstrap()
	if not _need(bootstrap.modes == [false], "real bootstrap selects limited report"): return
	if not _need(bootstrap._timer != null and not bootstrap._timer.is_stopped(), "authorized timer starts without expensive project probes"): return
	await process_frame
	if not _need(bootstrap.initial_requested, "normal initial cycle scheduled"): return
	bootstrap.research.free()
	bootstrap.free()
	coordinator.research.free()
	coordinator.free()
	tools.free()
	print("TRENVOQ_STARTUP_PROJECT_OBSERVATIONS_DEFERRED_OK fixture_only=true")
	quit(0)
