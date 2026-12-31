extends SceneTree

class FixtureAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return false
	func runtime_info() -> Dictionary: return {"platform":"Linux","model_installed":false,"desktop":{"engine_installed":false,"running":false}}
	func warmup() -> Dictionary: return {"ok":false}

var failures:=0
var checks:=0
var buttons:Array[MenuButton]=[]
func _initialize():run.call_deferred()
func check(ok:bool,label:String):
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)
func wait_frames():
	for i in range(3):await process_frame
func click_at(pos:Vector2):
	var motion:=InputEventMouseMotion.new()
	motion.position=pos
	motion.global_position=pos
	Input.parse_input_event(motion)
	await wait_frames()
	for pressed in [true,false]:
		var e:=InputEventMouseButton.new()
		e.button_index=MOUSE_BUTTON_LEFT
		e.button_mask=MOUSE_BUTTON_MASK_LEFT if pressed else 0
		e.position=pos
		e.global_position=pos
		e.pressed=pressed
		Input.parse_input_event(e)
		await wait_frames()
func current()->Array:
	var result:Array=[]
	for b in buttons:
		if b.get_popup().visible:result.append(str(b.name))
	return result
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	var requested:=Vector2i(1050,620) if OS.get_environment("TQ_MENU_NARROW")=="1" else Vector2i(1280,900)
	if OS.get_environment("TQ_MENU_NARROW")=="2":requested=Vector2i(560,460)
	root.size=requested
	root.content_scale_size=requested
	Engine.max_fps=120
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main=(load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	main.ai=FixtureAI.new()
	root.add_child(main)
	await create_timer(0.7).timeout
	if OS.get_environment("TQ_MENU_PREVIEW")=="1":
		var chrome=load("res://scripts/trenvoq_window_chrome_preview.gd")
		check(chrome.install(main),"custom caption preview installed")
		await wait_frames()
		root.content_scale_size=requested
		root.size=requested
		main.call("_on_viewport_resized")
		await wait_frames()
	for name in ["DesktopFileMenu","DesktopEditMenu","DesktopViewMenu","DesktopHelpMenu"]:
		var b:=main.find_child(name,true,false) as MenuButton
		if b==null:quit(91);return
		buttons.append(b)
		print("BUTTON ",b.name," ",b.get_global_rect()," ",b.get_viewport().get_screen_transform()," embed=",b.get_popup().is_embedded())
	var source:=int(OS.get_environment("TQ_MENU_SOURCE"))
	var a:=buttons[source]
	for i in range(buttons.size()):
		if i==source:continue
		for b in buttons:b.get_popup().hide()
		await wait_frames()
		await click_at(center(a))
		check(current()==[str(a.name)],"open "+str(a.name))
		var b:=buttons[i]
		var motion:=InputEventMouseMotion.new()
		motion.position=center(b)
		motion.global_position=motion.position
		Input.parse_input_event(motion)
		await wait_frames()
		check(current()==[str(a.name)],"hover keeps source "+str(a.name)+" -> "+str(b.name))
		await click_at(center(b))
		check(current()==[str(b.name)],"first click "+str(a.name)+" -> "+str(b.name))
		await click_at(center(b))
		check(current().is_empty(),"same button toggles closed "+str(b.name))
	for b in buttons:b.get_popup().hide()
	await wait_frames()
	await click_at(center(a))
	check(current()==[str(a.name)],"reopen source")
	var escape:=InputEventKey.new()
	escape.keycode=KEY_ESCAPE
	escape.pressed=true
	Input.parse_input_event(escape)
	await wait_frames()
	check(current().is_empty(),"Escape dismiss")
	await click_at(center(a))
	check(current()==[str(a.name)],"reopen after Escape")
	var blank:=Vector2(root.get_visible_rect().size.x*0.70,root.get_visible_rect().size.y*0.65)
	await click_at(root.get_screen_transform()*blank)
	check(current().is_empty(),"outside dismiss")
	check(not main.request_busy and not main.file_processing_busy,"no accidental request")
	check(main.get_node("SettingsOverlay").popup.visible==false,"no accidental settings action")
	if OS.get_environment("TQ_MENU_STYLE")=="1":
		var file:=buttons[0]
		var edit:=buttons[1]
		var x:=edit.position.x
		var m:=InputEventMouseMotion.new()
		m.position=center(file)
		m.global_position=m.position
		Input.parse_input_event(m)
		await wait_frames()
		check(file.get_theme_font("font").resource_path.ends_with("Jura-700.ttf"),"hover font remains")
		check(is_equal_approx(edit.position.x,x),"hover preserves neighbour geometry")
		m=InputEventMouseMotion.new()
		m.position=root.get_screen_transform()*blank
		m.global_position=m.position
		Input.parse_input_event(m)
		await wait_frames()
		check(file.get_theme_font("font").resource_path.ends_with("Jura-500.ttf"),"idle font restored")
	if OS.get_environment("TQ_MENU_ACTION")=="1":
		await click_at(center(buttons[0]))
		await click_at(center(buttons[3]))
		check(current()==[str(buttons[3].name)],"switched to Help")
		var popup:=buttons[3].get_popup()
		var item:=popup.item_count-1
		check(popup.get_item_text(item)=="О программе" and not popup.is_item_disabled(item),"About action enabled")
		var panel:=popup.theme.get_stylebox(&"panel",&"PopupMenu")
		var font:=popup.theme.get_font(&"font",&"PopupMenu")
		var fs:=popup.theme.get_font_size(&"font_size",&"PopupMenu")
		var y:=float(popup.size.y)-panel.get_margin(SIDE_BOTTOM)-font.get_height(fs)*0.5
		await click_at(popup.get_screen_transform()*Vector2(popup.size.x*0.5,y))
		var settings=main.get_node("SettingsOverlay")
		check(current().is_empty() and settings.popup.visible and settings.popup.find_child("AboutHelpText",true,false)!=null,"actual About item routed inline")
		var back:=settings.popup.find_child("SettingsDoneButton",true,false) as Button
		if back!=null:back.pressed.emit()
		await wait_frames()
		check(not settings.popup.visible,"return to app")
	print("MENU_TEST ",checks-failures,"/",checks," source=",source," logical=",root.get_visible_rect().size)
	quit(0 if failures==0 else 1)

func center(b:MenuButton)->Vector2:
	return b.get_viewport().get_screen_transform()*b.get_global_rect().get_center()
