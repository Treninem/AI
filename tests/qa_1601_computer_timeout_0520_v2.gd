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
	# Exercise the actual 120-poll loop without a real OS process or delay.
	overlay.alive = true
	overlay._setup_runtime()
	check(overlay.setup_busy and overlay.setup_button.disabled and overlay._setup_pid==721,"active installer blocks UI")
	overlay._setup_runtime()
	check(overlay.launches==1,"active process cannot be relaunched")
	for i in range(125): await process_frame
	check(not overlay.setup_busy and not overlay.setup_button.disabled and overlay._setup_pid==721 and overlay.waits==120,"poll deadline retains uncertain PID")
	check(overlay.setup_button.text=="Проверить установку" and overlay.status_label.text.contains("ещё не завершена"),"timeout offers check, not false completion")
	var checked := fake.health_calls
	overlay._refresh_health()
	check(fake.health_calls==checked,"unretired installer blocks ordinary health")
	if fake.health_calls != checked: fake.health_reply.emit({"ok":false})
	overlay._setup_runtime()
	check(overlay.launches==1 and fake.restarts==0 and overlay._setup_pid==721,"timed-out live PID cannot be relaunched")
	overlay.alive=false
	overlay._setup_runtime()
	check(overlay.setup_busy and overlay.setup_button.disabled and fake.restarts==1,"late exit enters owned restart")
	checked=fake.health_calls
	overlay._refresh_health()
	check(fake.health_calls==checked,"ordinary health blocked during owned restart")
	if fake.health_calls != checked: fake.health_reply.emit({"ok":false})
	overlay.wait_release.emit()
	await process_frame
	check(overlay.setup_busy and fake.health_calls==checked+1,"exact one owned health after restart")
	overlay._refresh_health()
	check(fake.health_calls==checked+1,"ordinary health blocked during owned check")
	fake.health_reply.emit({"ok":false})
	await process_frame
	check(not overlay.setup_busy and overlay._setup_pid==0 and not overlay.setup_button.disabled,"owned check completes once")
	check(not ComputerClient.computer_control_enabled(),"no permission granted")
	print("CHECKS=%s FAIL=%s" % [checks,failures])
	host.queue_free()
	await process_frame
	quit(0 if failures==0 else 1)
