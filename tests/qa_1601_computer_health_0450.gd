extends SceneTree

class FakeComputer extends ComputerClient:
	signal resolve(id: int, reply: Dictionary)
	var issued := 0
	func _ready() -> void: pass
	func health() -> Dictionary:
		issued += 1
		var own := issued
		while true:
			var receipt: Array = await resolve
			if receipt[0] == own:
				return receipt[1]
		return {}

class Host extends Control:
	var tools: ToolRegistry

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
	# Only inert labels in the actual registry; never call a computer action.
	for k in ["computer_action", "computer_screenshot", "computer_windows"]:
		host.tools.tools[k] = {}
	root.add_child(host)
	var overlay = load("res://scripts/computer_overlay.gd").new()
	overlay.computer.free()
	var fake := FakeComputer.new()
	overlay.computer = fake
	host.add_child(overlay)
	await create_timer(0.8).timeout
	var good := {"ok":true,"service":"aurorafox_computer_primitives","platform":"windows","computer_supported":true,"authenticated_channel_configured":true}
	fake.resolve.emit(1, {"ok":true,"computer_supported":false,"platform":"linux"})
	await process_frame
	check(overlay.status_label.text.contains("недоступен на этой платформе"), "unsupported not service-ready")
	check(not ComputerClient.computer_control_enabled() and not overlay.enabled_toggle.button_pressed, "health never grants permission")
	for bad in [{"ok":"true"}, {"ok":1}, {"ok":true}, {"ok":true,"computer_supported":true,"platform":"windows","service":"other"}, {"ok":true,"computer_supported":"true","platform":"windows","service":"aurorafox_computer_primitives"}]:
		overlay._refresh_health()
		fake.resolve.emit(fake.issued, bad)
		await process_frame
		check(not overlay.status_label.text.contains("Служба отвечает"), "malformed receipt %s not ready" % str(checks))
	overlay._refresh_health()
	fake.resolve.emit(fake.issued, good)
	await process_frame
	check(overlay.status_label.text.contains("Служба отвечает") and overlay.status_label.text.contains("не проверен"), "healthy indicates service only")
	check(not ComputerClient.computer_control_enabled(), "healthy still permission-off")
	overlay._refresh_health()
	var old := fake.issued
	overlay._refresh_health()
	fake.resolve.emit(fake.issued, {"ok":false})
	await process_frame
	var recent: String = overlay.status_label.text
	fake.resolve.emit(old, good)
	await process_frame
	check(overlay.status_label.text == recent and recent.contains("не отвечает"), "late success cannot overwrite newer failure")
	overlay._refresh_health()
	old = fake.issued
	overlay._refresh_health()
	fake.resolve.emit(fake.issued, good)
	await process_frame
	recent = overlay.status_label.text
	fake.resolve.emit(old, {"ok":false})
	await process_frame
	check(overlay.status_label.text == recent and recent.contains("Служба отвечает"), "late failure cannot overwrite newer success")
	overlay._refresh_health()
	old = fake.issued
	overlay.setup_busy = true
	overlay.status_label.text = "Подготовка выполняется"
	fake.resolve.emit(old, good)
	await process_frame
	check(overlay.status_label.text == "Подготовка выполняется", "in-flight health cannot overwrite active setup")
	overlay.setup_busy = false
	overlay._refresh_health()
	old = fake.issued
	overlay._setup_pid = 777
	overlay.status_label.text = "Предыдущая установка ещё выполняется"
	fake.resolve.emit(old, {"ok":false})
	await process_frame
	check(overlay.status_label.text == "Предыдущая установка ещё выполняется", "in-flight health cannot overwrite retained installer")
	overlay._setup_pid = 0
	overlay.popup.show()
	overlay.enabled_toggle.button_pressed = true
	check(ComputerClient.computer_control_enabled(), "explicit permission enabled")
	overlay.enabled_toggle.button_pressed = false
	check(not ComputerClient.computer_control_enabled(), "explicit revocation preserved")
	var close: Button = overlay.popup.find_child("ComputerAgentDone",true,false)
	overlay.popup.show()
	close.pressed.emit()
	check(not overlay.popup.visible, "actual close control hides own panel")
	print("CHECKS=%s FAIL=%s" % [checks,failures])
	host.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)
