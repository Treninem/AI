extends SceneTree
const Chrome=preload("res://scripts/trenvoq_window_chrome_preview.gd")
var failed:=false
func check(ok:bool,label:String)->void:
	if not ok:
		failed=true
		push_error(label)
func _initialize()->void:_run.call_deferred()
func _frames(n:int=8)->void:
	for i in range(n):await process_frame
func _run()->void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.gui_embed_subwindows=true
	root.size=Vector2i(560,460)
	root.content_scale_size=root.size
	var main=load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(12)
	if OS.get_name()!="Windows":Chrome.install(main)
	await _frames()
	main.pending_attachments=[{"name":"Отчёт-работа-2026.txt","path":"fixture-a"},{"name":"Смета-итоговая.csv","path":"fixture-b"}]
	main.call("_refresh_attachment_bar")
	await _frames()
	for item in main.attachment_bar.get_children():
		check(item.size.x>=140 and not item.text.is_empty() and not item.accessibility_name.is_empty(),"Attachment names invisible")
	var close := main.find_child("PreviewCaptionControls",true,false).get_child(2) as Button
	close.pressed.emit()
	await _frames()
	var dialog:=main.get_node_or_null("DesktopCloseConfirmation") as ConfirmationDialog
	check(dialog!=null and dialog.visible and main.pending_attachments.size()==2,"Close discarded draft without warning")
	var capture := OS.get_environment("TRENVOQ_1514_VISUAL_REVIEW_CAPTURE")
	if not capture.is_empty() and DisplayServer.get_name()!="headless":
		await create_timer(0.20).timeout
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(capture)==OK,"Close confirmation screenshot unavailable")
	if dialog!=null:
		dialog.canceled.emit()
		dialog.hide()
	await _frames()
	check(main.pending_attachments.size()==2,"Cancelling close discarded attachment draft")
	main.pending_attachments.clear()
	main.call("_refresh_attachment_bar")
	if not failed:print("TRENVOQ_VISUAL_REVIEW_REGRESSION_OK")
	quit(1 if failed else 0)
