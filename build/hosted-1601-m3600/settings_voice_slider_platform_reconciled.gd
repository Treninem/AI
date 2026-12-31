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
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	var requested:=Vector2i(1280,900)
	match OS.get_environment("TQ_VOICE_SIZE"):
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
	settings.show_settings("voice")
	await settle()
	var popup:=settings.popup
	var rows:=popup.find_children("*","HSlider",true,false)
	check(rows.size()==3,"three visible voice sliders")
	var before:=settings._voice_settings()
	var platform:=OS.get_name()
	check(platform in ["Windows","Linux"],"supported isolated desktop platform")
	check(root.get_node_or_null("AuroraVoice")!=null,"real voice manager exists")
	var expected_editable:=platform=="Windows"
	var labels:=["Громкость","Скорость речи","Механический оттенок"]
	var keys:=["volume","speed","mechanical_amount"]
	var defaults:=[0.86,1.0,0.035]
	var minima:=[0.0,0.82,0.0]
	var maxima:=[1.0,1.20,0.10]
	var steps:=[0.01,0.01,0.005]
	var values:=[0.47,1.02,0.035]
	var expected:=["47 %","×1,02","3,5 %"]
	var last:=[0.99,0.82,0.10]
	var last_labels:=["99 %","×0,82","10 %"]
	for i in range(mini(rows.size(),3)):
		var slider:=rows[i] as HSlider
		var row:=slider.get_parent()
		var top:=row.get_child(0) as HBoxContainer
		var label:=top.get_child(0) as Label
		var value:=top.get_child(1) as Label
		check(label.text==labels[i] and label.get_meta("settings_search_caption")==labels[i],"label "+str(i))
		check(is_equal_approx(slider.value,float(before.get(keys[i],defaults[i]))) and is_equal_approx(slider.min_value,minima[i]) and is_equal_approx(slider.max_value,maxima[i]) and is_equal_approx(slider.step,steps[i]),"exact bounds "+str(i))
		check(slider.editable==expected_editable,"actual platform "+platform+" editable="+str(slider.editable)+" "+str(i))
		check(slider.has_theme_stylebox_override("slider") and slider.has_theme_stylebox_override("grabber_area") and slider.has_theme_stylebox_override("grabber_area_highlight"),"themed track "+str(i))
		check(slider.has_theme_icon_override("grabber") and slider.has_theme_icon_override("grabber_highlight") and slider.has_theme_icon_override("grabber_disabled"),"themed handles "+str(i))
		check(not slider.tooltip_text.is_empty() and not value.tooltip_text.is_empty(),"unit help "+str(i))
		check(slider.get_global_rect().end.x<=row.get_global_rect().end.x+1 and label.get_global_rect().end.x<=value.get_global_rect().position.x+1 and slider.size.x>=100,"row fits "+str(i))
		# Emit only on the synthetic isolated voice manager, not physical audio.
		slider.set_value_no_signal(values[i])
		slider.value_changed.emit(values[i])
		check(value.text==expected[i],"readable unit "+str(i)+" actual="+value.text)
		slider.set_value_no_signal(last[i])
		slider.value_changed.emit(last[i])
		check(value.text==last_labels[i],"live unit "+str(i)+" actual="+value.text)
		check(is_equal_approx(float(settings._voice_settings().get(keys[i],-1)),last[i]),"unchanged numeric callback "+str(i))
		slider.set_value_no_signal(float(before.get(keys[i],defaults[i])))
		slider.value_changed.emit(float(before.get(keys[i],defaults[i])))
	# Both enabled and disabled theme resources are checked without
	# overriding platform detection or starting the voice service.
	var callback: Array[float]=[]
	var enabled:=settings._slider_row("Механический оттенок",0.035,0.0,0.10,0.005,func(v):callback.append(v),false)
	(rows[0] as HSlider).get_parent().get_parent().add_child(enabled)
	await settle()
	var slider:=enabled.get_child(1) as HSlider
	var value:=enabled.get_child(0).get_child(1) as Label
	check(slider.editable and value.text=="3,5 %","enabled initial exact half-percent")
	var normal:=slider.get_theme_icon("grabber").get_image()
	var active:=slider.get_theme_icon("grabber_highlight").get_image()
	var inactive:=slider.get_theme_icon("grabber_disabled").get_image()
	check(normal.get_size()==Vector2i(18,18) and normal.get_data()!=active.get_data() and normal.get_data()!=inactive.get_data() and active.get_data()!=inactive.get_data(),"distinct handle states")
	var track:=slider.get_theme_stylebox("slider") as StyleBoxFlat
	var filled:=slider.get_theme_stylebox("grabber_area") as StyleBoxFlat
	var hover:=slider.get_theme_stylebox("grabber_area_highlight") as StyleBoxFlat
	check(track.bg_color!=filled.bg_color and filled.bg_color!=hover.bg_color and track.get_minimum_size().y==6,"distinct violet track states")
	slider.grab_focus()
	await settle()
	check(slider.has_focus(),"keyboard focus")
	slider.value=0.04
	check(callback.size()==1 and is_equal_approx(callback[0],0.04) and value.text=="4 %","enabled exact numeric signal")
	enabled.queue_free()
	var denied_callback: Array[float]=[]
	var disabled:=settings._slider_row("Механический оттенок",0.035,0.0,0.10,0.005,func(v):denied_callback.append(v),true)
	(rows[0] as HSlider).get_parent().get_parent().add_child(disabled)
	await settle()
	var disabled_slider:=disabled.get_child(1) as HSlider
	var disabled_value:=disabled.get_child(0).get_child(1) as Label
	check(not disabled_slider.editable and disabled_value.text=="3,5 %" and denied_callback.is_empty(),"disabled state and no callback")
	check(disabled_slider.get_theme_icon("grabber_disabled").get_image().get_data()==inactive.get_data(),"disabled handle retained")
	disabled.queue_free()
	await settle()
	check(settings._voice_settings()==before,"restored settings exactly")
	print("VOICE_SLIDER_RESULT ",requested," ",checks-failures,"/",checks," popup=",popup.size)
	quit(0 if failures==0 else 1)
