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
	var action := main.find_child("ComposerActionButton",true,false) as Button
	var mic := main.find_child("VoiceMicButton",true,false) as Button
	var field := main.find_child("MessageInput",true,false) as TextEdit
	check(action!=null and main.find_children("ComposerActionButton","Button",true,false).size()==1 and action.pressed.get_connections().size()==1 and action.get_parent().find_children("*","Button",true,false).size()==1 and mic!=null and action!=mic,"one action and separate microphone")
	check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "voice" and mic.visible,"empty draft")
	var action_rect := action.get_global_rect()
	var mic_rect := mic.get_global_rect()
	check(action.tooltip_text=="Начать голосовой чат" and action.accessibility_name=="Начать голосовой чат","voice name")
	field.text="проверка"
	await process_frame
	check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "send" and mic.visible and action.accessibility_name=="Отправить" and action.tooltip_text=="Отправить" and action.pressed.get_connections().size()==1,"typed draft controls")
	check(action.get_global_rect()==action_rect and mic.get_global_rect()==mic_rect,"same voice/send rectangle")
	field.clear()
	await process_frame
	check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "voice" and action.accessibility_name=="Начать голосовой чат","clear returns idle")
	main.pending_attachments.append({"name":"Проверка.txt","path":"","kind":"text"})
	main.call("_refresh_attachment_bar")
	await process_frame
	check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "send","file-only draft still sendable")
	check(not mic.get_global_rect().intersects(action.get_global_rect()),"dictation separate")
	main.pending_attachments.clear()
	main.call("_refresh_attachment_bar")
	await process_frame
	check(action.is_visible_in_tree() and action.get_meta(&"composer_action_mode", "") == "voice","file removed returns idle")
	main.queue_free()
	await process_frame
	print("RESULT ",passes,"/",passes+failures)
	quit(0 if failures==0 else 1)
