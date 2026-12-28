extends SceneTree

class FakeClient extends ComputerClient:
	var calls := 0
	var pending := false
	var result: Dictionary
	signal delivered
	func _ready() -> void:
		pass
	func health() -> Dictionary:
		calls += 1
		var captured := result.duplicate(true)
		if pending:
			await delivered
		return captured

class TestOverlay extends "res://scripts/computer_overlay_compat.gd":
	func _ready() -> void:
		pass
	func _computer_primitives_ready() -> bool:
		return true

var failures := 0
var checks := 0
func check(label: String, ok: bool) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("M2020_ASSERT ", label, " ", "PASS" if ok else "FAIL")

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var panel := TestOverlay.new()
	var fake := FakeClient.new()
	panel.computer.free()
	panel.computer = fake
	panel.add_child(fake)
	root.add_child(panel)
	panel.main = Control.new()
	root.add_child(panel.main)
	panel._build_panel()
	fake.result = {"ok": true, "computer_supported": false, "platform": "linux"}
	await panel._refresh_health()
	check("unsupported_not_ready", not "Служба отвечает" in panel.status_label.text and "недоступ" in panel.status_label.text)
	fake.result = {"ok": "false", "computer_supported": true}
	await panel._refresh_health()
	check("text_ok_not_ready", not "Служба отвечает" in panel.status_label.text)
	fake.result = {"ok": true, "computer_supported": "true"}
	await panel._refresh_health()
	check("text_support_not_ready", not "Служба отвечает" in panel.status_label.text)
	fake.result = {"ok": true}
	await panel._refresh_health()
	check("missing_support_not_ready", not "Служба отвечает" in panel.status_label.text)
	fake.result = {"ok": true, "computer_supported": true, "service": "aurorafox_computer_primitives", "platform": "windows"}
	await panel._refresh_health()
	check("valid_health_not_action_proof", "Служба отвечает" in panel.status_label.text and "не проверено" in panel.status_label.text)
	fake.result = {"ok": false, "computer_supported": true}
	await panel._refresh_health()
	check("error_not_ready", not "Служба отвечает" in panel.status_label.text)
	fake.pending = true
	fake.result = {"ok": true, "computer_supported": true, "service": "aurorafox_computer_primitives", "platform": "windows"}
	var prior := fake.calls
	panel._refresh_health()
	panel._refresh_health()
	check("one_health_request", fake.calls == prior + 1)
	check("pending_not_old_ready", "Провер" in panel.status_label.text)
	panel.setup_busy = true
	panel.status_label.text = "Подготовка…"
	fake.pending = false
	fake.delivered.emit()
	await process_frame
	check("old_result_not_overwrite_install", panel.status_label.text == "Подготовка…")
	panel.setup_busy = false
	fake.result = {"ok": false}
	await panel._refresh_health()
	check("retry_after_discard", not "Служба отвечает" in panel.status_label.text)
	check("permission_unchanged", not panel.enabled and not panel.enabled_toggle.button_pressed and panel.auto_toggle.disabled)
	# Distinct holdout: spoofed and incomplete identities must not show health.
	fake.result = {"ok": true, "computer_supported": true, "service": "other"}
	await panel._refresh_health()
	check("wrong_service_not_green", not "Служба отвечает" in panel.status_label.text)
	fake.result = {"ok": true, "computer_supported": true, "service": 17}
	await panel._refresh_health()
	check("wrong_identity_type_not_green", not "Служба отвечает" in panel.status_label.text)
	fake.result = {"ok": true, "computer_supported": true}
	await panel._refresh_health()
	check("missing_identity_not_green", not "Служба отвечает" in panel.status_label.text)
	fake.pending = true
	fake.result = {"ok": true, "computer_supported": true, "service": "aurorafox_computer_primitives", "platform": "windows"}
	prior = fake.calls
	panel._refresh_health()
	check("setup_disabled_pending", panel.setup_button.disabled)
	panel._refresh_health()
	check("repeat_check_coalesced", fake.calls == prior + 1)
	fake.pending = false
	fake.delivered.emit()
	await process_frame
	check("setup_reenabled_terminal", not panel.setup_button.disabled)
	check("status_not_action_verified_even_success", "не проверено" in panel.status_label.text)
	# Independent receipt-shape holdout; the real service publishes platform.
	for platform_value in [null, 1, true, [], {}, "Windows", "linux"]:
		fake.result = {"ok": true, "computer_supported": true, "service": "aurorafox_computer_primitives"}
		if platform_value != null:
			fake.result["platform"] = platform_value
		await panel._refresh_health()
		check("platform_type_or_value_" + str(platform_value), not "Служба отвечает" in panel.status_label.text)
	# Exercise the real Linux client without any actual backend request.
	var real := ComputerClient.new()
	panel.add_child(real)
	panel.computer = real
	await panel._refresh_health()
	check("real_linux_client_unsupported", "недоступен на этой платформе" in panel.status_label.text)
	check("real_unsupported_setup_hidden", not panel.setup_button.visible)
	check("real_permission_still_off", not ComputerClient.computer_control_enabled())
	print("M2020_RESULT ", checks, " ", failures)
	panel.queue_free()
	panel.main.queue_free()
	await process_frame
	quit(0 if failures == 0 else 1)
