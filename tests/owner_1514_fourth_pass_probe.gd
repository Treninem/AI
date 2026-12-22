extends SceneTree

var failed := false
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func _initialize() -> void:
	_run.call_deferred()

func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame

func _row(main: Node,id: String) -> Node:
	for n in main.chat_list.find_children("*","HBoxContainer",true,false):
		if not n.is_queued_for_deletion() and n.get_meta(&"chat_id","")==id:
			return n
	return null

func _run() -> void:
	root.gui_embed_subwindows=true
	root.size=Vector2i(1000,650)
	root.content_scale_size=root.size
	root.get_node("AuroraUpdate").set_auto_check(false)
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(30)
	var store = main.chats
	var first: String=store.active_chat_id
	store.add_message("user","Первый вопрос")
	store.add_message("assistant","Первый ответ")
	var second: String=store.create_chat("Второй чат")
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	await _frames()
	_row(main,first).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	main.input.text="НЕОТПРАВЛЕННЫЙ ЧЕРНОВИК"
	main.call("_set_desktop_reply","Важная цитата")
	await _frames()
	_row(main,second).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	check(main._chat_drafts.size()==1 and not main.can_auto_apply_update(),"Automatic update ignored inactive draft")
	_row(main,first).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	check(main.input.text=="НЕОТПРАВЛЕННЫЙ ЧЕРНОВИК" and main._desktop_reply_quote=="Важная цитата","Switch lost quote or draft")
	main.input.clear()
	main.call("_set_desktop_reply","Ж".repeat(4500))
	check(main._desktop_reply_quote=="Важная цитата" and main.status.tooltip_text.contains("4000"),"Long quote silently replaced valid quote")
	main.call("_clear_desktop_reply")
	main.call("_stage_desktop_forward",first,second,"Ж".repeat(4500))
	check(store.active_chat_id==first and main.input.text.is_empty(),"Oversized forward switched chat or made partial draft")
	check(main.can_auto_apply_update(),"Idle gate did not recover after clearing draft")
	# Check separate new-chat modes when switching, without submitting any request.
	_row(main,second).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	var work_btn := main.find_child("WelcomeWorkButton",true,false) as Button
	var chat_btn := main.find_child("WelcomeChatButton",true,false) as Button
	work_btn.pressed.emit()
	await _frames()
	var prior_mode: bool=main.call("_inline_work_selected",store.get_chat(second))
	main.call("_new_chat")
	await _frames()
	var third: String=store.active_chat_id
	chat_btn.pressed.emit()
	await _frames()
	_row(main,second).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	check(prior_mode and main.call("_inline_work_selected",store.get_chat(second)) and not main.call("_inline_work_selected",store.get_chat(third)),"New chat mode changed an earlier empty conversation")
	check(work_btn.icon.resource_path.ends_with("work-on.png") and chat_btn.icon.resource_path.ends_with("chat-off.png"),"Mode icons disagree with selected conversation")
	var capture := OS.get_environment("TRENVOQ_1514_FOURTH_PASS_CAPTURE")
	if not capture.is_empty() and DisplayServer.get_name() != "headless":
		await create_timer(0.20).timeout
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(capture)==OK,"Mode indicator screenshot unavailable")
	store.save_all()
	var restored=load("res://scripts/chat_store.gd").new()
	restored.load_all()
	check(restored.get_chat(second).get("inline_work_mode",false) and not restored.get_chat(third).get("inline_work_mode",true),"Mode selection not durable")
	restored.free()
	if not failed: print("TRENVOQ_FOURTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
