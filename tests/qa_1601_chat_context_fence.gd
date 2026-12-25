extends SceneTree

class DelayedWeb extends PublicWebManager:
	func process_user_message_tracked(_text: String, _on_destination: Callable) -> Dictionary:
		for i in 5: await get_tree().process_frame
		return {"handled":false}

func _initialize() -> void: _run.call_deferred()
func _require(ok: bool, label: String) -> bool:
	if not ok: push_error(label); quit(1)
	return ok
func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var previous := main.get("public_web") as Node
	main.set("public_web", DelayedWeb.new())
	previous.free()
	root.add_child(main)
	for i in 8: await process_frame
	var store := main.get("chats") as ChatStore
	store.create_chat()
	var second := store.active_chat_id
	store.create_chat()
	var first := store.active_chat_id
	main.call("_render_active_chat")
	var input := main.get("input") as TextEdit
	input.text = "Привет"
	main.call("_submit_current")
	if not _require(main.get("request_busy") == true, "request did not begin"): return
	main.call("_select_chat", second, "")
	if not _require(store.active_chat_id == first, "UI allowed request context to switch while in flight"): return
	for i in 20: await process_frame
	var a := store.get_chat(first).get("messages", []) as Array
	var b := store.get_chat(second).get("messages", []) as Array
	if not _require(a.size() == 2 and b.is_empty() and not main.get("request_busy"), "Response escaped to another chat or did not finish"): return
	main.call("_select_chat", second, "")
	if not _require(store.active_chat_id == second, "Regular navigation did not recover"): return
	print("TRENVOQ_CHAT_CONTEXT_FENCE_PASS active_request_locked=true response_original=true navigation_after=true")
	main.queue_free()
	await process_frame
	quit(0)
