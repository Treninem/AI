extends SceneTree
var checks:=0
var bad:=0
func _initialize(): run.call_deferred()
func settle(n:=12):
 for i in range(n): await process_frame
func check(ok:bool,msg:String):
 checks+=1
 if not ok: bad+=1; print("FAIL ",msg)
func title_nodes(p:Node,t:String)->Array:
 var a=[]
 for n in p.find_children("*","Label",true,false):
  if n.text==t and n.is_visible_in_tree(): a.append(n)
 return a
func run():
 if OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
 var dims:=OS.get_environment("SIZE").split("x")
 root.gui_embed_subwindows=true
 root.size=Vector2i(int(dims[0]),int(dims[1]))
 root.content_scale_size=root.size
 ProjectSettings.set_setting("aurorafox/testing/desktop_preview",true)
 root.get_node("AuroraUpdate").set_auto_check(false)
 ComputerClient.set_computer_control_enabled(false)
 var main=(load("res://main.tscn") as PackedScene).instantiate()
 root.add_child(main)
 await create_timer(1.0).timeout
 var settings=main.get_node("SettingsOverlay")
 settings.show_settings("tools")
 await settle()
 var p=settings.popup
 var before_windows=DisplayServer.get_window_list()
 before_windows.sort()
 for row in [["SettingsOpenKnowledge","Открыть базу знаний","KnowledgeHeading","База знаний TRENVOQ AI","KnowledgeBase"],["SettingsOpenComputer","Настроить компьютерный режим","ComputerAgentHeading","Компьютерный режим","ComputerOverlay"],["SettingsOpenApi","Открыть API и интеграции","ApiSettingsHeading","API и интеграции","ApiSettings"]]:
  var open:Button=p.find_child(row[0],true,false)
  if open==null:
   for n in p.find_children("*","Button",true,false):
    if n.accessibility_name==row[1] and n.is_visible_in_tree():open=n;break
  check(open!=null and not open.disabled and open.is_visible_in_tree(),"visible enabled actual action "+row[0])
  if open==null:break
  check(str(open.name)==row[0] and open.accessibility_name==row[1] and open.icon!=null and open.text.is_empty(),"stable accessible icon action "+row[0])
  open.pressed.emit()
  await settle()
  var node=main.get_node(row[4])
  var matches:=title_nodes(p,row[3])
  check(p.visible and not node.popup.visible and settings._inline_surface_node==node and matches.size()==1,"single visible correct inline page "+row[4])
  var title:Label=matches[0] if matches.size()==1 else null
  if title!=null:
   check(str(title.name)==row[2] and title.accessibility_name==row[3],"exact stable heading "+row[2])
   check(title.get_global_rect().size.x>0 and title.get_global_rect().size.y>0,"heading nonempty "+row[2])
  var windows=DisplayServer.get_window_list()
  windows.sort()
  check(windows==before_windows,"no separate native window "+row[4])
  if row[4]=="ComputerOverlay" and title!=null:
   var sc:ScrollContainer=p.find_child("ComputerAgentScroll",true,false)
   var toggle:CheckButton=p.find_child("ComputerAgentToggle",true,false)
   var auto_toggle:CheckButton=p.find_child("ComputerAgentAuto",true,false)
   check(sc!=null and not sc.is_ancestor_of(title),"heading outside scrolling content")
   check(sc!=null and toggle!=null and sc.is_ancestor_of(toggle) and not toggle.button_pressed and not node.enabled and not node.auto_execute and auto_toggle.disabled,"permission remains off")
   var old_rect=title.get_global_rect()
   sc.scroll_vertical=int(sc.get_v_scroll_bar().max_value)
   await settle()
   check(title.get_global_rect()==old_rect,"heading fixed when body scrolls")
   check(title.get_global_rect().end.y<=sc.get_global_rect().position.y,"heading above scrolling content")
   check(not toggle.button_pressed and not node.enabled and not node.auto_execute,"scroll never changes permission")
  var back:Button=p.find_child("SettingsDoneButton",true,false)
  check(back!=null and back.is_visible_in_tree() and back.accessibility_name=="Назад к настройкам" and back.icon!=null,"real Back accessible label "+row[4])
  if back==null:break
  back.pressed.emit()
  await settle()
  check(settings._inline_surface_node==null and p.visible and title_nodes(p,"Инструменты и подключения").size()==1,"returns to same tools page "+row[4])
 print("RESULT ",checks-bad,"/",checks)
 quit(1 if bad else 0)
