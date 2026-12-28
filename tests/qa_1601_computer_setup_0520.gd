extends SceneTree

class FakeComputer extends ComputerClient:
	signal health_reply(value: Dictionary)
	var health_calls := 0
	var restarts := 0
	var installed := true
	var installer := "fixture-not-a-real-installer.ps1"
	func _ready() -> void: pass
	func health() -> Dictionary:
		health_calls += 1
		return await health_reply
	func runtime_is_installed() -> bool: return installed
	func installer_path() -> String: return installer
	func restart_backend() -> void: restarts += 1

class Overlay extends "res://scripts/computer_overlay.gd":
	signal wait_release
	var launches := 0
	var alive := false
	var next_pid := 721
	var held := true
	var waits := 0
	func _setup_supported() -> bool: return true
	func _installer_running(_pid: int) -> bool: return alive
	func _launch_installer(_args: PackedStringArray) -> int:
		launches += 1
		return next_pid
	func _setup_wait(seconds: float) -> void:
		waits += 1
		if held and seconds < 1:
			await wait_release
		else:
			await get_tree().process_frame

class Host extends Control:
	var tools: ToolRegistry
var overlay: Overlay
var fake: FakeComputer
var checks := 0
var failures := 0
func _init() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1
func run() -> void:
	root.size = Vector2i(1280,900)
	root.gui_embed_subwindows = true
	ComputerClient.set_computer_control_enabled(false)
	var host := Host.new()
	host.tools = ToolRegistry.new()
	root.add_child(host)
	overlay = Overlay.new()
	overlay.computer.free()
	fake = FakeComputer.new()
	overlay.computer = fake
	host.add_child(overlay)
	await create_timer(0.8).timeout
	fake.health_reply.emit({"ok":false})
	await process_frame
	# Previously timed-out owned PID is still alive: no new process or restart.
	overlay._setup_pid = 701
	overlay.alive = true
	overlay._setup_runtime()
	check(overlay.launches==0 and fake.restarts==0 and overlay._setup_pid==701,"live retained PID blocks duplicate")
	# Old PID exits, existing service restart awaits timer. Reentrant click must not launch.
	overlay.alive = false
	overlay._setup_runtime()
	check(overlay.setup_busy and overlay.setup_button.disabled and fake.restarts==1,"old PID restart owns setup")
	overlay._setup_runtime()
	check(overlay.launches==0 and fake.restarts==1,"no duplicate launch during prior restart")
	overlay.wait_release.emit()
	await process_frame
	check(overlay.setup_busy and overlay.setup_button.disabled,"old PID health check owns setup")
	var launches_before := overlay.launches
	overlay._setup_runtime()
	check(overlay.launches==launches_before,"no duplicate during prior health")
	fake.health_reply.emit({"ok":false})
	await process_frame
	check(not overlay.setup_busy and not overlay.setup_button.disabled,"failed check releases explicit retry")
	# Fresh installer exits then restarts; preserve ownership through both waits.
	overlay._setup_pid = 0
	overlay.setup_busy = false
	overlay.held = true
	var launches := overlay.launches
	overlay._setup_runtime()
	check(overlay.setup_busy and overlay.setup_button.disabled and overlay.launches==launches+1,"new installer owns restart")
	overlay.wait_release.emit()
	await process_frame
	check(overlay.setup_busy and overlay.setup_button.disabled,"new installer owns health check")
	launches = overlay.launches
	overlay._setup_runtime()
	check(overlay.launches==launches,"no second install during health")
	fake.health_reply.emit({"ok":true,"service":"aurorafox_computer_primitives","platform":"windows","computer_supported":true})
	await process_frame
	check(not overlay.setup_busy and not overlay.setup_button.disabled and not overlay.setup_button.visible,"healthy hides installer and releases busy")
	check(not ComputerClient.computer_control_enabled(),"installation never grants permission")
	# Failed process creation cannot leave a busy state.
	overlay._setup_pid=0
	overlay.setup_busy=false
	overlay.next_pid=-1
	overlay._setup_runtime()
	check(not overlay.setup_busy and not overlay.setup_button.disabled and overlay.status_label.text.contains("Не удалось"),"failed process creation reports failure")
	print("CHECKS=%s FAIL=%s" % [checks,failures])
	host.queue_free()
	await process_frame
	quit(0 if failures==0 else 1)
