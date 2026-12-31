extends SceneTree

class FixtureAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return false
	func runtime_info() -> Dictionary: return {"platform":"Linux","model_installed":false,"desktop":{"engine_installed":false,"running":false}}
	func warmup() -> Dictionary: return {"ok":false}

var failures:=0
var checks:=0
func _initialize(): run.call_deferred()
func check(ok:bool,label:String):
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)
func settle():
	for i in range(5): await process_frame
func icon_data(button:Button)->PackedByteArray:
	return button.icon.get_image().get_data() if button.icon!=null and button.icon.get_image()!=null else PackedByteArray()
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	var requested:=Vector2i(1280,900)
	match OS.get_environment("TQ_RESOURCE_SIZE"):
		"1": requested=Vector2i(1050,620)
		"2": requested=Vector2i(560,460)
	root.size=requested
	root.content_scale_size=requested
	Engine.max_fps=120
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main=(load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	main.ai=FixtureAI.new()
	root.add_child(main)
	await create_timer(0.7).timeout
	var settings:=main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("developer")
	await settle()
	var popup:=settings.popup
	var fold:=popup.find_child("SettingsOwnerResourceToggle",true,false) as Button
	var details:=popup.find_child("SettingsOwnerResourceDetails",true,false) as VBoxContainer
	var apply:=popup.find_child("SettingsOwnerResourceApply",true,false) as Button
	var old:=OwnerResourcePolicy.limits()
	check(not details.visible and not fold.button_pressed,"initial closed")
	var closed:=icon_data(fold)
	fold.button_pressed=true
	await settle()
	check(details.visible and fold.button_pressed,"root open")
	check(not closed.is_empty() and icon_data(fold)!=closed,"root chevron changes")
	check(apply.get_global_rect().position.y < (details.find_child("SettingsOwnerGroup_chat",true,false) as Button).get_global_rect().position.y,"save before long sections")
	var seen:={}
	var byte_count:=0
	for group in settings.OWNER_RESOURCE_GROUPS:
		var b:=popup.find_child("SettingsOwnerGroup_"+str(group),true,false) as Button
		var d:=popup.find_child("SettingsOwnerGroupDetails_"+str(group),true,false) as VBoxContainer
		if b==null:continue
		check(not d.visible and not b.button_pressed,"group starts closed "+str(group))
		var group_closed:=icon_data(b)
		b.button_pressed=true
		await settle()
		check(d.visible and icon_data(b)!=group_closed,"group arrow reflects open "+str(group))
		check((b.get_theme_stylebox("pressed") as StyleBoxFlat).bg_color != (b.get_theme_stylebox("normal") as StyleBoxFlat).bg_color and (b.get_theme_stylebox("focus") as StyleBoxFlat).border_width_left==1,"selected and focus distinct "+str(group))
		check(b.get_global_rect().end.x<=details.get_global_rect().end.x+1,"group within content "+str(group))
		for item in d.find_children("SettingsOwnerResource_*","SpinBox",true,false):
			var field:=item as SpinBox
			var key:=str(field.get_meta("owner_resource_key"))
			var label:=field.get_parent().get_child(0) as Label
			seen[key]=true
			check(field.value==float(old[key]) and field.min_value==OwnerResourcePolicy.minimum(key),"exact value/min "+key)
			check(field.get_global_rect().position.x >= label.get_global_rect().end.x-1 and field.size.x>=112 and label.size.x>0 and field.get_global_rect().end.x<=d.get_global_rect().end.x+1,"row layout "+key)
			if str(field.get_meta("settings_search_caption")).contains("байт"):
				byte_count+=1
				check(label.text.contains("≈") if int(old[key])>=1024 else true,"human unit "+key)
		b.button_pressed=false
		await settle()
		check(not d.visible and icon_data(b)==group_closed,"group restored "+str(group))
	check(seen.size()==210,"all 210")
	check(byte_count>=18,"byte labels covered")
	var bytes:=popup.find_child("SettingsOwnerResource_voice_cache_bytes",true,false) as SpinBox
	var label:=bytes.get_parent().get_child(0) as Label
	bytes.value=1048576
	check(label.text.contains("1 МиБ"),"human units update without save")
	bytes.value=float(old["voice_cache_bytes"])
	check(OwnerResourcePolicy.limits()==old,"no storage change")
	fold.button_pressed=false
	await settle()
	check(not details.visible and icon_data(fold)==closed,"root closed icon restored")
	var search:=popup.find_child("SettingsSearch",true,false) as LineEdit
	var results:=popup.find_child("SettingsSearchResults",true,false) as VBoxContainer
	search.text_changed.emit("voice_cache_bytes")
	check(results.get_child_count()==1 and results.get_child(0) is Button,"exact key search")
	if results.get_child_count()==1 and results.get_child(0) is Button:
		(results.get_child(0) as Button).pressed.emit()
		await settle()
		var voice:=popup.find_child("SettingsOwnerGroup_voice",true,false) as Button
		check(fold.button_pressed and details.visible and voice.button_pressed and bytes.is_visible_in_tree(),"search opens both folds")
		check(icon_data(fold)!=closed and voice.tooltip_text.contains("раскрыто"),"search updates arrow and tooltip")
		check(bytes.find_child("SettingsSearchHighlight",true,false)!=null,"search highlights original field")
		check(OwnerResourcePolicy.limits()==old,"search preserves policy")
	print("RESOURCE_RESULT ",requested," ",checks-failures,"/",checks," bytes=",byte_count," popup=",popup.size)
	quit(0 if failures==0 else 1)
