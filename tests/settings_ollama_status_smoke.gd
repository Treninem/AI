extends SceneTree

var failed := false
func _initialize() -> void:
	_run.call_deferred()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failed = true

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await process_frame
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("developer")
	await create_timer(0.3).timeout
	var check := settings.popup.find_child("SettingsCheckOptionalOllama", true, false) as Button
	var state := settings.popup.find_child("SettingsOptionalOllamaStatus", true, false) as Label
	var ai := main.get("ai") as AIClient
	var before := ai.ollama_fallback_enabled()
	ai.compatibility_url = "http://127.0.0.1:1"
	_expect(check != null and check.is_visible_in_tree() and not check.disabled and state != null, "Probe must work independently of request toggle")
	if failed:
		quit(1)
		return
	check.pressed.emit()
	_expect(check.disabled and state.text.begins_with("Проверяю"), "Missing progress label")
	for _pulse in range(90):
		if not check.disabled:
			break
		await create_timer(0.05).timeout
	_expect(not check.disabled and state.text.begins_with("Не удалось подключиться"), "Missing no-server message: " + state.text)
	_expect(before == ai.ollama_fallback_enabled(), "Checking modified preference")
	var label := AuroraSettingsOverlay._optional_ollama_status_text({"server":true,"error":"Configured optional Ollama model is not installed"},"qwen3:8b")
	_expect(label.contains("не установлена"), "Missing-model status lost")
	_expect(AuroraSettingsOverlay._optional_ollama_status_text({"ok":true},"qwen3:8b").contains("найдена и проверена"), "Verified-model status lost")
	print("TRENVOQ_OLLAMA_STATUS_", "FAIL" if failed else "PASS", " rendered=false")
	quit(1 if failed else 0)
