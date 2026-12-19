extends SceneTree

# Deterministic host admission for the HTTP fixture. The real memory policy is
# exercised separately by the table below, without relying on runner load.
class FixtureAI extends AIClient:
	func _optional_ollama_memory_blocked() -> bool:
		return false

	func _optional_ollama_fits_model(inventory: Dictionary) -> bool:
		return int(inventory.get("model_bytes", 0)) == 1

func _initialize() -> void:
	call_deferred("_run")

func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
	return condition

func _run() -> void:
	var model := "fixture:q4"
	var url := OS.get_environment("AURORA_TEST_OLLAMA_LOOPBACK")
	if not url.begins_with("http://127.0.0.1:"):
		quit(2)
		return
	const GIB := 1024 * 1024 * 1024
	var room := {"physical": 8 * GIB, "available": 5 * GIB}
	var resources_ok := _require(AIClient._optional_ollama_resources_blocked({"physical": 4 * GIB, "available": 4 * GIB}, {}), "4 GiB device must not start Ollama")
	resources_ok = _require(AIClient._optional_ollama_resources_blocked({"physical": 8 * GIB, "available": 3 * GIB}, {}), "low available memory must block Ollama") and resources_ok
	resources_ok = _require(AIClient._optional_ollama_resources_blocked(room, {"running": true}), "active local Core must block Ollama") and resources_ok
	resources_ok = _require(AIClient._optional_ollama_resources_blocked(room, {"starting": true}), "starting Core must block Ollama") and resources_ok
	resources_ok = _require(not AIClient._optional_ollama_resources_blocked(room, {}), "adequate idle host should permit explicit compatibility") and resources_ok
	var ai := AIClient.new()
	root.add_child(ai)
	ai.configure(url, model + "-missing")
	var status := await ai.ollama_status()
	var ok := _require(bool(status.get("server", false)) and not bool(status.get("ok", true)), "HTTP 200 without exact model must not be ready") and resources_ok
	ai.configure(url, AIClient.LEGACY_OLLAMA_DEFAULT_MODEL)
	status = await ai.ollama_status()
	ok = _require(bool(status.get("model_installed", false)) and not bool(status.get("ok", true)), "a mutable default tag with wrong digest must not be ready") and ok
	ai.configure(url, model)
	status = await ai.ollama_status()
	ok = _require(bool(status.get("ok", false)) and status.get("model_digest") == "fixture-digest", "exact installed model and reported digest not found") and ok
	var normal := [{"role":"user","content":"synthetic ordinary route"}]
	var explicit := [{"role":"user","content":"synthetic explicit route"}]
	ai.set_ollama_fallback(false)
	var off := await ai.chat_with_compatibility(explicit)
	ok = _require(not str(off.get("runtime","")).begins_with("ollama"), "OFF called optional adapter") and ok
	ai.set_ollama_fallback(true)
	ok = _require(await ai.compatibility_available(), "ON should report exact model available") and ok
	var primary := await ai.chat(normal)
	ok = _require(not str(primary.get("runtime","")).begins_with("ollama"), "ON altered normal chat route") and ok
	var on := await ai.chat_with_compatibility(explicit)
	ok = _require(on.get("runtime") == "ollama_legacy" and on.get("content") == "synthetic optional result", "ON did not reach explicit compatibility route") and ok
	ai.set_ollama_fallback(false)
	ai.queue_free()
	await process_frame
	var reloaded := AIClient.new()
	root.add_child(reloaded)
	ok = _require(not reloaded.ollama_fallback_enabled(), "OFF did not persist across client construction") and ok
	reloaded.queue_free()
	await process_frame
	var app = load("res://main.tscn").instantiate()
	app.ai.free()
	app.ai = FixtureAI.new()
	root.add_child(app)
	await process_frame
	app.ai.configure(url, model)
	app.input.text = "/ollama synthetic OFF UI question"
	await app._submit_current()
	var off_ui: Dictionary = app.chats.get_active_chat().messages.back()
	ok = _require(off_ui.metadata.response_origin == "optional_local_ollama_unavailable", "UI bypassed OFF") and ok
	app.ai.set_ollama_fallback(true)
	app.ai.configure("http://127.0.0.1:1@127.0.0.1", model)
	app.input.text = "/ollama synthetic remote UI question"
	await app._submit_current()
	var remote_ui: Dictionary = app.chats.get_active_chat().messages.back()
	ok = _require(remote_ui.metadata.response_origin == "optional_local_ollama_unavailable" and remote_ui.content.contains("127.0.0.1"), "UI accepted non-canonical endpoint") and ok
	app.ai.configure(url, model + "-missing")
	app.input.text = "/ollama synthetic missing UI question"
	await app._submit_current()
	var missing_ui: Dictionary = app.chats.get_active_chat().messages.back()
	ok = _require(missing_ui.metadata.response_origin == "optional_local_ollama_unavailable", "UI tried a missing model") and ok
	app.ai.configure(url, model)
	app.input.text = "/ollama synthetic UI question only"
	await app._submit_current()
	var on_ui: Dictionary = app.chats.get_active_chat().messages.back()
	ok = _require(on_ui.metadata.response_origin == "optional_local_ollama" and on_ui.metadata.active_model == model and not app.request_busy, "UI failed to attribute optional reply") and ok
	ok = _require(app.agent._active_chat_context().is_empty(), "Unreviewed helper exchange leaked into native Core chat context") and ok
	app.queue_free()
	await process_frame
	if ok:
		print("OLLAMA_OPTIONAL_TOGGLE_FIXTURE_PASS")
	quit(0 if ok else 1)
