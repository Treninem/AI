extends SceneTree
var passes := 0
var failures := 0
func check(ok:bool,label:String)->void:
	if ok: passes += 1
	else:
		failures += 1
		print("FAIL ",label)
func _initialize()->void:
	call_deferred("_run")
func _run()->void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1050,620)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("general")
	await process_frame
	var checks := settings.popup.find_children("*","CheckButton",true,false)
	check(checks.size()>=12,"switch inventory")
	for node in checks:
		var b := node as CheckButton
		var focus := b.get_theme_stylebox(&"focus") as StyleBoxFlat
		check(b.has_meta(&"settings_compact") and b.custom_minimum_size.y==25, "compact switch "+b.text)
		check(focus!=null and focus.get_border_width_min()==1 and focus.bg_color.is_equal_approx(Color("#a76af518")),"distinct focus "+b.text)
		check(not b.clip_text and not b.tooltip_text.is_empty(),"readable access "+b.text)
	settings.popup.hide()
	await process_frame
	var voice := main.find_child("DesktopLiveVoiceButton",true,false) as Button
	var send := main.find_child("SendButton",true,false) as Button
	var mic := main.find_child("VoiceMicButton",true,false) as Button
	var field := main.find_child("MessageInput",true,false) as TextEdit
	check(voice!=null and send!=null and mic!=null and voice!=mic,"distinct three controls")
	check(voice.visible and not send.visible and mic.visible,"empty draft")
	check(voice.get_parent()!=send.get_parent(),"no shared voice/send slot")
	check(voice.tooltip_text=="Начать голосовой чат" and voice.accessibility_name=="Голосовой чат","voice name")
	field.text="проверка"
	await process_frame
	check(voice.visible and send.visible and mic.visible,"typed draft controls")
	check(not voice.get_global_rect().intersects(send.get_global_rect()),"no overlap voice/send")
	field.clear()
	await process_frame
	check(voice.visible and not send.visible,"clear returns idle")
	main.pending_attachments.append({"name":"Проверка.txt","path":"","kind":"text"})
	main.call("_refresh_attachment_bar")
	await process_frame
	check(voice.visible and send.visible,"file-only draft still sendable")
	check(not mic.get_global_rect().intersects(voice.get_global_rect()),"dictation separate")
	main.pending_attachments.clear()
	main.call("_refresh_attachment_bar")
	await process_frame
	check(voice.visible and not send.visible,"file removed returns idle")
	main.queue_free()
	await process_frame
	print("RESULT ",passes,"/",passes+failures)
	quit(0 if failures==0 else 1)
