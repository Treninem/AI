extends SceneTree
# Actual composer, overlay, manager and protocol parser. Only sidecar transport is inert.
class FixtureBridge extends AuroraVoiceBridge:
	var commands: Array[Dictionary] = []
	var allow_ack := true
	func _ready() -> void:
		set_process(false)
		_sidecar_ready=true
		_capture_protocol_ready=true
	func _supports_windows_sidecar() -> bool:
		return true
	func _ensure_sidecar_ready() -> bool:
		return _sidecar_ready
	func _connect_ws() -> void:
		pass
	func _start_backend_if_installed() -> void:
		pass
	func send_command(_command:String, data:Dictionary={}) -> void:
		commands.append(data.duplicate(true))
	func ack_last(success:bool)->void:
		var data: Dictionary=commands.back()
		_handle_packet(JSON.stringify({"event":"mode_result","request_id":data.request_id,"session_id":data.session_id,"mode":data.mode,"ok":success}))
var n:=0
var ok:=0
func _initialize()->void:
	call_deferred("_run")
func ck(label:String,value:bool)->void:
	n+=1;ok+=int(value);print(label,"=","PASS" if value else "FAIL")
func frames(num:int=4)->void:
	for i in range(num): await process_frame
func _run()->void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1050,620)
	var manager:=root.get_node("AuroraVoice") as AuroraVoiceManager
	var main=load("res://main.tscn").instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var overlay=main.get_node("VoiceOverlay")
	var live:=main.find_child("ComposerActionButton",true,false) as Button
	var mic:=main.find_child("VoiceMicButton",true,false) as Button
	var status:=main.find_child("MainStatus",true,false) as Label
	ck("actual_buttons",live!=null and mic!=null and live!=mic and main.find_children("ComposerActionButton","Button",true,false).size()==1 and live.get_meta(&"composer_action_mode","")=="voice" and not live.pressed.get_connections().is_empty() and not mic.pressed.get_connections().is_empty())
	live.pressed.emit()
	await frames()
	ck("unsupported_live_terminal_notice",status.text.contains("Не удалось начать голосовой чат") and not overlay.is_live_voice_active() and overlay.live_response_token().is_empty())
	mic.pressed.emit()
	await frames()
	ck("unsupported_dictation_notice",status.text.contains("Голосовой модуль недоступен") and not overlay.is_dictation_busy())
	var original:=manager.bridge
	var fake:=FixtureBridge.new()
	manager.add_child(fake)
	manager.bridge=fake
	live.pressed.emit()
	await frames()
	ck("start_command_one",fake.commands.size()==1 and fake.commands[0].mode=="continuous")
	ck("pending_is_not_ready",overlay.is_live_voice_active() and overlay.live_response_token().is_empty() and status.text.contains("Запускаю голосовой чат"))
	fake.ack_last(true)
	await frames()
	ck("ready_after_ack",overlay.is_live_voice_active() and not overlay.live_response_token().is_empty() and status.text.contains("Голосовой чат включён"))
	ck("stop_control_visible",live.is_visible_in_tree() and live.get_meta(&"composer_action_mode", "") == "stop" and live.tooltip_text=="Завершить голосовой чат")
	live.pressed.emit()
	await frames()
	ck("stop_command_and_retire",fake.commands.size()==2 and fake.commands[1].mode=="off" and not overlay.is_live_voice_active() and overlay.live_response_token().is_empty())
	fake.ack_last(true)
	await frames()
	ck("confirmed_stop_notice",status.text.contains("Голосовой чат завершён") and fake.capture_available_for_new_session())
	ck("start_control_restored",live.is_visible_in_tree() and live.get_meta(&"composer_action_mode", "") == "voice" and live.tooltip_text=="Начать голосовой чат")
	live.pressed.emit()
	await frames()
	ck("second_start_new_session",fake.commands.size()==3 and fake.commands[2].session_id!=fake.commands[0].session_id)
	fake.ack_last(false)
	await frames()
	ck("reject_start_cleanup",fake.commands.size()==4 and fake.commands[3].mode=="off")
	fake.ack_last(true)
	await frames()
	ck("rejected_start_terminal",not overlay.is_live_voice_active() and overlay.live_response_token().is_empty() and status.text.contains("Не удалось начать голосовой чат") and fake.capture_available_for_new_session())
	# A failed OFF acknowledgement must offer an explicit stop retry, not a dead Start action.
	live.pressed.emit()
	await frames()
	fake.ack_last(true)
	await frames()
	live.pressed.emit()
	await frames()
	fake.ack_last(false)
	await frames()
	ck("uncertain_stop_notice",status.text.contains("Остановку микрофона ещё не удалось подтвердить") and not overlay.is_live_voice_active() and not fake.capture_available_for_new_session())
	ck("uncertain_stop_control",live.is_visible_in_tree() and live.get_meta(&"composer_action_mode", "") == "stop" and live.tooltip_text.contains("останов") and live.tooltip_text.contains("Повтор"))
	var before:=fake.commands.size()
	live.pressed.emit()
	await frames()
	var retry_sent: bool=fake.commands.size()==before+1 and fake.commands.back().mode=="off"
	ck("click_retries_off_not_start",retry_sent)
	if retry_sent:
		fake.ack_last(true)
		await frames()
	ck("explicit_retry_confirmed",fake.capture_available_for_new_session() and live.get_meta(&"composer_action_mode","")=="voice" and live.tooltip_text=="Начать голосовой чат" and status.text.contains("Голосовой чат завершён"))
	manager.bridge=original
	main.queue_free()
	fake.android_runtime.free()
	fake.queue_free()
	await frames()
	print("RESULT ",ok,"/",n)
	quit(0 if n==ok else 1)
