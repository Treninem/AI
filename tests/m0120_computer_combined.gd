extends SceneTree
class FakeComputer extends ComputerClient:
 signal deliver(value:Dictionary)
 var calls:=0
 var restarts:=0
 func _ready()->void: pass
 func health()->Dictionary:
  calls+=1
  return await deliver
 func runtime_is_installed()->bool: return true
 func installer_path()->String: return "inert-fixture.ps1"
 func restart_backend()->void: restarts+=1
class Overlay extends "res://scripts/computer_overlay_compat.gd":
 signal next_stage
 var launches:=0
 var alive:=false
 func _setup_supported()->bool: return true
 func _installer_running(_pid:int)->bool: return alive
 func _launch_installer(_args:PackedStringArray)->int:
  launches+=1
  alive=true
  return 12001
 func _setup_wait(_seconds:float)->void: await next_stage
var checks:=0
var failures:=0
func _initialize()->void: call_deferred("_run")
func ck(label:String,good:bool):
 checks+=1
 if not good: failures+=1
 print(label,"=","PASS" if good else "FAIL")
func find_text(n:Node,t:String)->Button:
 if n is Button and n.text==t: return n
 for c:Node in n.get_children():
  var b:=find_text(c,t)
  if b!=null:return b
 return null
func settle():
 for i in 6:await process_frame
func _run():
 root.gui_embed_subwindows=true
 root.content_scale_size=Vector2i.ZERO
 root.size=Vector2i(1280,900) if OS.get_environment("TQ_COMPUTER_WIDE")=="1" else Vector2i(1050,620)
 ProjectSettings.set_setting("aurorafox/testing/desktop_preview",true)
 root.get_node("AuroraUpdate").set_auto_check(false)
 ComputerClient.set_computer_control_enabled(false)
 var main:Control=(load("res://main.tscn") as PackedScene).instantiate()
 var co:Node=main.get_node("ComputerOverlay")
 co.set_script(Overlay)
 co.get("computer").free()
 var fake:=FakeComputer.new()
 co.set("computer",fake)
 root.add_child(main)
 await create_timer(0.9).timeout
 fake.deliver.emit({"ok":false})
 await settle()
 main.find_child("SettingsButton",true,false).pressed.emit()
 await settle()
 var settings=main.get_node("SettingsOverlay")
 settings.popup.find_child("SettingsNav_tools",true,false).pressed.emit()
 await settle()
 var open:=find_text(settings.popup,"Настроить компьютерный режим")
 ck("actual-open-button",open!=null)
 if open==null:
  quit(1)
  return
 var before:=fake.calls
 open.pressed.emit()
 await settle()
 ck("open-actual-panel",not co.popup.visible and settings.popup.visible and co._inline_host.is_visible_in_tree())
 ck("single-surface-buttons",not co._page_close.visible and co.enabled_toggle.is_visible_in_tree() and co.auto_toggle.is_visible_in_tree())
 ck("labels-readable",not co.enabled_toggle.clip_text and not co.auto_toggle.clip_text and not co.setup_button.clip_text)
 ck("same-window-controls",co.enabled_toggle.get_window()==settings.popup and co.auto_toggle.get_window()==settings.popup)
 ck("toggle-widths",co.enabled_toggle.size.x>=co.enabled_toggle.get_combined_minimum_size().x and co.auto_toggle.size.x>=co.auto_toggle.get_combined_minimum_size().x)
 co.show_computer_panel()
 ck("no-duplicate-popup",not co.popup.visible)
 co.auto_toggle.button_pressed=true
 co.auto_toggle.toggled.emit(true)
 ck("disabled-auto-cannot-change",not co.auto_execute and not co.auto_toggle.button_pressed)
 ck("health-single-inflight",fake.calls==before+1 and co.setup_button.disabled)
 co.setup_button.pressed.emit()
 ck("health-blocks-setup",co.launches==0)
 settings.popup.find_child("SettingsDoneButton",true,false).pressed.emit()
 await settle()
 ck("actual-close-restores-settings",settings.popup.visible and not co.popup.visible and co._page_margin.get_parent()==co.popup)
 co.enabled_toggle.button_pressed=true
 co.auto_toggle.button_pressed=true
 co.setup_button.pressed.emit()
 ck("hidden-events-ignored",not co.enabled and not co.auto_execute and not ComputerClient.computer_control_enabled() and co.launches==0)

 open.pressed.emit()
 await settle()
 ck("reopen-coalesces",fake.calls==before+1 and not co.popup.visible and co._inline_host.is_visible_in_tree())
 fake.deliver.emit({"ok":true,"computer_supported":true,"service":"aurorafox_computer_primitives","platform":"linux"})
 await settle()
 ck("wrong-platform-rejected",not co.status_label.text.contains("Служба отвечает") and not co.setup_button.disabled and co.setup_button.visible)
 co.setup_button.pressed.emit()
 ck("actual-setup-pid",co.launches==1 and co._setup_pid==12001 and co.setup_busy and co.setup_button.disabled)
 co.setup_button.pressed.emit()
 ck("duplicate-blocked",co.launches==1)
 settings.popup.find_child("SettingsDoneButton",true,false).pressed.emit()
 await settle()
 open.pressed.emit()
 await settle()
 ck("reopen-keeps-owner",co.launches==1 and co.setup_busy and fake.calls==before+1)
 co.alive=false
 co.next_stage.emit()
 await settle()
 ck("restart-keeps-owner",fake.restarts==1 and co.setup_busy and co.setup_button.disabled)
 co.setup_button.pressed.emit()
 ck("restart-blocks-second",co.launches==1)
 co.next_stage.emit()
 await settle()
 ck("one-owned-check",fake.calls==before+2 and co.setup_busy and co.setup_button.disabled)
 fake.deliver.emit({"ok":true,"computer_supported":true,"service":"aurorafox_computer_primitives","platform":"windows"})
 await settle()
 ck("terminal-not-action-proof",not co.setup_busy and co._setup_pid==0 and not co.setup_button.visible and co.status_label.text.contains("Служба отвечает") and co.status_label.text.contains("не проверено"))
 ck("never-grants-permission",not ComputerClient.computer_control_enabled())
 co.enabled_toggle.button_pressed=true
 ck("existing-explicit-permission",ComputerClient.computer_control_enabled() and not co.auto_toggle.disabled)
 co.auto_toggle.button_pressed=true
 ck("explicit-auto",co.auto_execute)
 settings.popup.find_child("SettingsDoneButton",true,false).pressed.emit()
 await settle()
 ck("back-preserves-explicit-choice",co.enabled and co.auto_execute and ComputerClient.computer_control_enabled())
 open.pressed.emit()
 await settle()
 ck("reopened-controls-retain-state",co.enabled_toggle.button_pressed and co.auto_toggle.button_pressed)

 co.enabled_toggle.button_pressed=false
 ck("existing-explicit-revoke",not ComputerClient.computer_control_enabled() and co.auto_toggle.disabled)
 settings.popup.hide()
 await settle()
 ck("settings-dismiss-restores",not co.popup.visible and co._page_margin.get_parent()==co.popup)
 co.show_computer_panel()
 await settle()
 ck("standalone-compatibility",co.popup.visible and co._page_close.visible and co._page_close.text=="Закрыть")
 co._page_close.pressed.emit()
 ck("standalone-close",not co.popup.visible)

 print("RESULT ",checks-failures,"/",checks)
 quit(0 if failures==0 else 1)
