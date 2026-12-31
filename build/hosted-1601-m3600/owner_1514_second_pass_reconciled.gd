extends SceneTree

var failed := false

func check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)

func _initialize() -> void:
	_run.call_deferred()

func _frames(n: int = 5) -> void:
	for i in range(n): await process_frame

func _row(main: Node, id: String) -> Node:
	for row in main.chat_list.find_children("*", "HBoxContainer", true, false):
		if not row.is_queued_for_deletion() and row.get_meta(&"chat_id", "") == id:
			return row
	return null

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Use a new disposable history profile.")
		quit(2)
		return
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	var store = main.chats
	var first: String = store.active_chat_id
	store.rename_chat(first, "Первая")
	store.add_message("user","Первое сообщение")
	var second: String = store.create_chat("Вторая")
	store.add_message("user","Другой вопрос", [{"name":"needle-one.txt","path":"fixture-one.txt"},{"name":"needle-two.txt","path":"fixture-two.txt"}])
	store.add_message("user","needle text again")
	var third: String = store.create_chat("Третья")
	main.call("_refresh_chat_list")
	main.call("_render_active_chat")
	await _frames()
	var matches: Array = store.search("needle")
	check(matches.size()==1 and matches[0].id==second,"Search duplicates a conversation")
	var row = _row(main,first)
	if row == null:
		push_error("First row not found")
		quit(2)
		return
	row.get_node("ChatSelectButton").pressed.emit()
	await _frames()
	main.input.text = "Личный черновик первого чата"
	main.pending_attachments = [{"name":"private-first.txt","path":"fixture-only.txt"}]
	_row(main,second).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	check(main.input.text.is_empty() and main.pending_attachments.is_empty() and store.active_chat_id==second,"Other chat inherited draft")
	_row(main,first).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	check(main.input.text=="Личный черновик первого чата" and main.pending_attachments.size()==1,"Original draft not restored")
	root.size = Vector2i(560,460)
	root.content_scale_size = root.size
	main.call("_on_viewport_resized")
	await _frames()
	# The compact layout intentionally collapses history; stale callbacks from
	# hidden rows must be rejected, then exercise the actual visible user path.
	var sidebar := main.find_child("Sidebar",true,false) as Control
	var toggle := main.find_child("DesktopSidebarToggle",true,false) as Button
	check(sidebar != null and toggle != null,"History toggle unavailable")
	if sidebar == null or toggle == null:
		quit(2)
		return
	check(not sidebar.visible,"Compact history did not collapse")
	var popup = _row(main,second).get_node("ChatRowMenu").get_popup()
	popup.id_pressed.emit(2)
	await _frames()
	check(main.get_node_or_null("ChatDeleteConfirmation")==null and not store.get_chat(second).is_empty(),"Hidden stale action opened deletion or removed chat")
	toggle.pressed.emit()
	await _frames()
	var visible_row := _row(main,second) as Control
	check(sidebar.is_visible_in_tree() and visible_row != null and visible_row.is_visible_in_tree() and main.call("_chat_row_current",visible_row),"Compact visible history path unavailable")
	if visible_row == null or not sidebar.is_visible_in_tree():
		quit(2)
		return
	popup = visible_row.get_node("ChatRowMenu").get_popup()
	popup.id_pressed.emit(2)
	await _frames()
	var confirm = main.get_node_or_null("ChatDeleteConfirmation")
	check(confirm != null and not store.get_chat(second).is_empty(),"Deletion needs confirmation")
	if confirm != null:
		check(confirm.size.x <= root.size.x and confirm.size.y <= root.size.y, "Delete confirmation exceeds compact window")
		var capture := OS.get_environment("TRENVOQ_1514_SECOND_PASS_CAPTURE")
		if not capture.is_empty() and DisplayServer.get_name() != "headless":
			await create_timer(0.20).timeout
			await RenderingServer.frame_post_draw
			check(root.get_texture().get_image().save_png(capture)==OK,"Unable to capture delete confirmation")
		confirm.canceled.emit()
		await _frames()
		check(not store.get_chat(second).is_empty(),"Cancel deleted chat")
		_row(main,second).get_node("ChatRowMenu").get_popup().id_pressed.emit(2)
		await _frames()
		confirm = main.get_node_or_null("ChatDeleteConfirmation")
		check(confirm != null and not store.get_chat(second).is_empty(),"Second deletion must require a fresh confirmation")
		if confirm != null:
			confirm.confirmed.emit()
			await _frames()
	check(store.active_chat_id==first and store.get_chat(second).is_empty() and main.input.text=="Личный черновик первого чата","Deleting nonactive chat switched chat or lost draft")
	# Creating a blank chat must not send or transfer the old draft.
	main.call("_new_chat")
	await _frames()
	var new_id: String = store.active_chat_id
	check(new_id!=first and main.input.text.is_empty() and main.pending_attachments.is_empty(),"New chat inherited text or files")
	_row(main,first).get_node("ChatSelectButton").pressed.emit()
	await _frames()
	check(main.input.text=="Личный черновик первого чата" and main.pending_attachments.size()==1,"New chat lost source draft")
	# Test a storage interruption, not a live user profile.
	store.save_all()
	var path := ProjectSettings.globalize_path("user://aurorafox_chats.json")
	var old := FileAccess.get_file_as_string(path)
	var moved := DirAccess.rename_absolute(path,path+".tmp")
	var recovery = load("res://scripts/chat_store.gd").new()
	recovery.load_all()
	check(moved==OK and recovery.chats.size()==3 and recovery.active_chat_id==first and FileAccess.get_file_as_string(path)==old,"History not recovered after interrupted save")
	recovery.free()
	# Restore fixture before normal teardown.
	if FileAccess.file_exists(path+".tmp"):
		DirAccess.rename_absolute(path+".tmp",path)
	# A failed temporary write must leave the prior committed bytes in place.
	var tmp := path + ".tmp"
	check(DirAccess.make_dir_absolute(tmp)==OK,"Could not simulate unavailable temp output")
	store.save_all()
	check(FileAccess.get_file_as_string(path)==old and not store.storage_error.is_empty(),"Storage failure lost or silently overwrote previous history")
	check(DirAccess.remove_absolute(tmp)==OK,"Could not clear fixture directory")
	store.save_all()
	check(store.storage_error.is_empty(),"Healthy retry did not clear storage error")
	# Corrupt files with no valid recovery candidate are never replaced by an empty history.
	var broken := "not valid JSON"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(broken)
	file.close()
	var invalid = load("res://scripts/chat_store.gd").new()
	invalid.load_all()
	invalid.create_chat()
	invalid.save_all()
	check(not invalid.storage_error.is_empty() and FileAccess.get_file_as_string(path)==broken,"Unreadable history was silently overwritten")
	invalid.free()
	var restore := FileAccess.open(path,FileAccess.WRITE)
	restore.store_string(old)
	restore.close()
	if not failed: print("TRENVOQ_SECOND_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
