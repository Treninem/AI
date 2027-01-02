extends SceneTree
# Exact Main UI from the checked-out product; ONLY the voice acknowledgement transport is inert.
# This is a rendered Windows GUI fixture, not physical microphone capture or an installed EXE claim.
class FakeVoice extends Node:
	signal start_ack(ok:bool)
	signal stop_ack(ok:bool)
	var settings:Dictionary={}
	var bridge=null
	var starts:=0
	var stops:=0
	func start_listening()->bool:
		starts+=1
		return await start_ack
	func stop_listening()->bool:
		stops+=1
		return await stop_ack
	func stop()->void:pass
class FixtureOverlay extends "res://scripts/voice_overlay_compat.gd":
	var fake:=FakeVoice.new()
	func _voice()->Node:return fake
	func _ready()->void:
		add_child(fake)
		await super._ready()
var main:Control
var overlay:FixtureOverlay
var action:Button
var mic:Button
var slot:Control
var action_id:=0
var out:String
var rows:Array=[]
var checks:=0
var failures:=0
func ck(label:String,good:bool):
	checks+=1
	if not good: failures+=1;print("FAIL ",label)
func frames(n:=6):
	for i in range(n):await process_frame
func state(label:String,want:String,role_name:String,disabled:=false):
	await frames()
	var visible_buttons:Array=[]
	for node in slot.find_children("*","Button",true,false):
		if node.is_visible_in_tree():visible_buttons.append(node)
	var rect=slot.get_global_rect();var mr=mic.get_global_rect();var br=action.get_global_rect()
	ck(label+" one physical visible button",visible_buttons.size()==1 and visible_buttons[0]==action)
	ck(label+" same node identity",action.get_instance_id()==action_id and action.name=="ComposerActionButton" and main.find_child("ComposerActionButton",true,false)==action)
	ck(label+" mode metadata",str(action.get_meta("composer_action_mode",""))==want)
	ck(label+" accessible role label",action.accessibility_name==role_name and action.tooltip_text==role_name)
	ck(label+" same fixed slot",action.get_parent()==slot and br==rect and br.size==Vector2(32,30))
	ck(label+" fixed separate mic",mic.is_visible_in_tree() and mr.size==Vector2(37,30) and absf(br.position.x-mr.end.x-1.0)<=1.0 and absf(mr.end.y-br.end.y)<=1.0)
	ck(label+" enabled state",action.disabled==disabled)
	rows.append({"case":label,"node_name":str(action.name),"node_id":action_id,"mode":str(action.get_meta("composer_action_mode","")),"expected":want,"accessibility_name":action.accessibility_name,"disabled":action.disabled,"tooltip":action.tooltip_text,"slot":[rect.position.x,rect.position.y,rect.size.x,rect.size.y],"mic":[mr.position.x,mr.position.y,mr.size.x,mr.size.y]})
func capture(name:String):
	await RenderingServer.frame_post_draw
	var im:Image=root.get_texture().get_image()
	ck(name+" actual rendered viewport",im!=null and not im.is_empty() and im.get_width()>=560 and im.get_height()>=460)
	if im==null or im.is_empty():return
	var path:=out.path_join(name+".png")
	ck(name+" captured",im.save_png(path)==OK)
	rows.append({"capture":name,"sha256":FileAccess.get_sha256(path),"width":im.get_width(),"height":im.get_height(),"physical_microphone":false,"transport":"acknowledged inert synthetic"})
func _initialize():run.call_deferred()
func run():
	if OS.get_name()!="Windows" or DisplayServer.get_name()=="headless" or OS.get_environment("TQ1610_VOICE_FIXTURE")!="ACKNOWLEDGED_INERT_WINDOWS":quit(90);return
	out=OS.get_environment("TQ1610_VOICE_OUT")
	if out.is_empty() or not DirAccess.dir_exists_absolute(out):quit(91);return
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1000,620);root.content_scale_size=root.size
	main=load("res://main.tscn").instantiate()
	var orig:=main.get_node("VoiceOverlay");main.remove_child(orig);orig.free()
	overlay=FixtureOverlay.new();overlay.name="VoiceOverlay";main.add_child(overlay);root.add_child(main)
	await frames(12)
	action=main.find_child("ComposerActionButton",true,false);mic=main.find_child("VoiceMicButton",true,false);slot=main.find_child("TrenvoqComposerAction",true,false)
	if action==null or mic==null or slot==null:quit(92);return
	action_id=action.get_instance_id()
	main._new_chat();main.find_child("WelcomeChatButton",true,false).pressed.emit();await frames()
	await state("empty","voice","Начать голосовой чат")
	action.pressed.emit();await state("live start pending backend","stop","Завершить голосовой чат")
	ck("explicit start, no false readiness",overlay.fake.starts==1 and overlay.live_response_token().is_empty())
	overlay.fake.start_ack.emit(true);await state("live ready","stop","Завершить голосовой чат")
	ck("ready token",not overlay.live_response_token().is_empty() and action.tooltip_text=="Завершить голосовой чат")
	await capture("voice-inert-01-active-acknowledged")
	action.pressed.emit();await state("microphone stop pending","stop","Останавливаю микрофон…",true)
	ck("voice termination requested",overlay.fake.stops==1 and not overlay.is_live_voice_active())
	await capture("voice-inert-02-stop-pending")
	overlay.fake.stop_ack.emit(true);await state("confirmed stop","voice","Начать голосовой чат")
	await capture("voice-inert-03-confirmed-idle")
	var f=FileAccess.open(out.path_join("voice-fixture-manifest.json"),FileAccess.WRITE)
	f.store_string(JSON.stringify({"checks":checks,"failed":failures,"source_commit":"1cc1b1748a38ca741334ca0863a7b0b5aec65fb1","native_windows":true,"physical_microphone":false,"method":"actual Main rendered native Windows editor with inert acknowledgement transport; not installed EXE","rows":rows},"  "));f.close()
	print("TQ1610_NATIVE_VOICE_ACK_INERT_RENDER ",checks-failures,"/",checks)
	quit(0 if failures==0 else 1)
