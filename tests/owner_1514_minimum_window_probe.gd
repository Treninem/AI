extends SceneTree
const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")
func _initialize() -> void: _run.call_deferred()
func _frames(n: int=8) -> void:
	for i in range(n): await process_frame
var failed := false
func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _run() -> void:
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1100,700)
	root.content_scale_size=root.size
	var main=load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	if OS.get_name()!="Windows": Chrome.install(main)
	main.chats.add_message("user","Проверка размера")
	main.chats.add_message("assistant","Тестовый длинный ответ. ".repeat(20))
	main.call("_render_active_chat")
	for i in range(20):
		main.pending_attachments.append({"name":"Синтетический длинный файл %02d.txt"%i,"path":"fixture-%02d"%i})
	main.call("_refresh_attachment_bar")
	main.input.text="Первая строка\nВторая строка\nТретья строка\nЧетвёртая строка\nПятая строка\nШестая строка"
	main.input.text_changed.emit()
	main.call("_set_status","Проверка доступности интерфейса",false,true)
	var settings=main.get_node("SettingsOverlay")
	check(root.min_size==Vector2i(560,460),"Wrong production window minimum")
	var sizes: Array[Vector2i]=[Vector2i(560,460),Vector2i(600,460),Vector2i(620,480)]
	for dims in sizes:
		root.size=dims
		root.content_scale_size=dims
		main.call("_on_viewport_resized")
		await _frames(12)
		var bounds:=Rect2(Vector2.ZERO,Vector2(dims))
		var send:=main.find_child("ComposerActionButton",true,false) as Control
		var voice:=main.find_child("VoiceDock",true,false) as Control
		var menu:=main.find_child("TrenvoqTitleRow",true,false) as Control
		var scroll:ScrollContainer=main.message_scroll
		var inputrect:Rect2=main.input.get_global_rect()
		var all_inside:bool=bounds.encloses(inputrect) and bounds.encloses(send.get_global_rect()) and bounds.encloses(voice.get_global_rect()) and bounds.encloses(menu.get_global_rect())
		var output={"size":str(dims),"entry_width":roundi(inputrect.size.x),"entry_h":roundi(inputrect.size.y),"chat_h":roundi(scroll.size.y),"attach_h":roundi(main.attachment_scroll.size.y),"actions_fit":all_inside}
		var min_w:=100000.0
		var min_h:=100000.0
		var clips:=0
		for key in ["general","voice","files","autonomy","tools","updates","account","developer"]:
			settings.show_settings(key)
			await _frames(4)
			var page := settings.page_stack.get_current_tab_control() as ScrollContainer
			var inner:= page.get_child(0) as Control
			min_w=minf(min_w,page.size.x)
			min_h=minf(min_h,page.size.y)
			if inner.get_global_rect().end.x>page.get_global_rect().end.x+1 and not page.get_h_scroll_bar().visible:clips+=1
		settings.popup.hide()
		await _frames(4)
		output["settings_w"]=roundi(min_w)
		output["settings_h"]=roundi(min_h)
		output["settings_clips"]=clips
		print("MINIMUM ",JSON.stringify(output))
		check(all_inside and scroll.size.y>=100 and min_w>=300 and min_h>=300 and clips==0,"Minimum stress case insufficient: %s" % output)
		var capture := OS.get_environment("TRENVOQ_1514_MINIMUM_CAPTURE")
		if dims==Vector2i(560,460) and not capture.is_empty() and DisplayServer.get_name()!="headless":
			await create_timer(0.20).timeout
			await RenderingServer.frame_post_draw
			check(root.get_texture().get_image().save_png(capture)==OK,"Minimum stress screenshot unavailable")
	# Attempt a smaller actual client window without changing the logical canvas.
	root.content_scale_size=Vector2i.ZERO
	root.size=Vector2i(420,340)
	await _frames()
	print("MINIMUM_ATTEMPT actual=",root.size," configured floor=",root.min_size)
	check(root.size.x>=560 and root.size.y>=460,"Window shrank below production minimum")
	if not failed: print("TRENVOQ_MINIMUM_WINDOW_STRESS_OK")
	quit(1 if failed else 0)
