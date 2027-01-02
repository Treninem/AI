extends SceneTree
var failed := false
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func _initialize() -> void: _run.call_deferred()
func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame

func _run() -> void:
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(560,460)
	root.content_scale_size=root.size
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	main.chats.add_message("user","Проверка вложений")
	main.call("_render_active_chat")
	await _frames()
	var path := ProjectSettings.globalize_path("user://fixture-attachment.txt")
	var f := FileAccess.open(path,FileAccess.WRITE)
	f.store_string("Синтетический текст")
	f.close()
	var alternate := path.get_base_dir()+"/./"+path.get_file()
	await main.call("_ingest_files",PackedStringArray([path,alternate]))
	await _frames()
	check(main.pending_attachments.size()==1 and path.simplify_path()==alternate.simplify_path(),"Duplicate attachment path was accepted")
	var long_path := ProjectSettings.globalize_path("user://fixture-large.txt")
	f=FileAccess.open(long_path,FileAccess.WRITE)
	f.resize(2200000)
	f.close()
	await main.call("_ingest_files",PackedStringArray([long_path]))
	await _frames()
	check(not main.pending_attachments.back().get("analyzed") and main.status.tooltip_text.contains("анализ при отправке"),"Unanalyzed attachment falsely presented ready")
	# Dummy metadata, no file reads or model calls for the layout stress case.
	for i in range(20):
		main.pending_attachments.append({"name":"Синтетический-длинный-файл-%02d.txt"%i,"path":"dummy-%02d"%i})
	main.call("_refresh_attachment_bar")
	await _frames(18)
	var input: TextEdit=main.input
	var send := main.find_child("ComposerActionButton",true,false) as Control
	var bounds := Rect2(Vector2.ZERO,Vector2(root.size))
	var attachment_view := main.attachment_scroll as ScrollContainer
	check(bounds.encloses(input.get_global_rect()) and bounds.encloses(send.get_global_rect()) and attachment_view!=null and attachment_view.get_v_scroll_bar().visible and attachment_view.size.y<=102,"Many attachments hide composer or cannot scroll")
	var capture := OS.get_environment("TRENVOQ_1514_SEVENTH_PASS_CAPTURE")
	if not capture.is_empty() and DisplayServer.get_name()!="headless":
		await create_timer(0.20).timeout
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(capture)==OK,"Attachment layout screenshot unavailable")
	attachment_view.scroll_vertical=int(attachment_view.get_v_scroll_bar().max_value)
	await _frames()
	check(attachment_view.scroll_vertical>0,"Last attachments unreachable")
	main.pending_attachments.clear()
	main.call("_refresh_attachment_bar")
	await _frames()
	check(not attachment_view.visible and bounds.encloses(input.get_global_rect()),"Empty attachment strip retains space")
	if not failed: print("TRENVOQ_SEVENTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
