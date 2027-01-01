extends SceneTree
class FakeComputer extends ComputerClient:
 signal deliver(reply: Dictionary)
 var calls := 0
 func _ready() -> void: pass
 func health() -> Dictionary:
  calls += 1
  var reply: Dictionary = await deliver
  return reply
class Host extends Control:
 var tools: ToolRegistry
var failures := 0
var checks := 0
func _init() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
 checks += 1
 print(("PASS " if ok else "FAIL ") + label)
 if not ok: failures += 1
func run() -> void:
 if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_STATUS_FIXTURE") != "SYNTHETIC_ISOLATED":
  push_error("Synthetic isolated fixture required")
  quit(90)
  return
 root.size = Vector2i(1024,720)
 root.gui_embed_subwindows = true
 ComputerClient.set_computer_control_enabled(false)
 var host := Host.new()
 host.tools = ToolRegistry.new()
 for k in ["computer_action","computer_screenshot","computer_windows"]: host.tools.tools[k]={}
 root.add_child(host)
 var overlay = load("res://scripts/computer_overlay.gd").new()
 overlay.computer.free()
 var fake := FakeComputer.new()
 overlay.computer = fake
 host.add_child(overlay)
 await create_timer(0.8).timeout
 var good := {"ok":true,"service":"aurorafox_computer_primitives","platform":"windows","computer_supported":true}
 var failure := {"ok":false}
 fake.deliver.emit(failure)
 await process_frame
 check(overlay.status_label.text.begins_with("Компьютерный режим выключен."),"OFF failure explicitly identifies permission-off")
 check(not overlay.status_label.text.contains("Компьютерный режим не отвечает"),"OFF no misleading mode failure")
 check(overlay.status_label.get_theme_color("font_color") == Color("b9c7dc"),"OFF neutral status")
 check(not ComputerClient.computer_control_enabled(),"OFF remains denied")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: OFF remains denied")
 overlay.popup.show()
 overlay.enabled_toggle.button_pressed=true
 check(ComputerClient.computer_control_enabled(),"explicit enable still works")
 check(not overlay.status_label.text.begins_with("Компьютерный режим выключен."),"enable refreshes permission caption immediately")
 check(overlay.status_label.text.contains("не отвечает"),"enable exposes service failure")
 check(overlay.status_label.get_theme_color("font_color") == Color("ffbd75"),"enable failure amber")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: enable failure amber")
 overlay._refresh_health()
 check(overlay.status_label.text.contains("Проверяю службу"),"pending health shown")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: pending health shown")
 overlay.enabled_toggle.button_pressed=false
 check(overlay.status_label.text.begins_with("Компьютерный режим выключен."),"disable during pending health is immediate")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: disable during pending health is immediate")
 fake.deliver.emit(good)
 await process_frame
 check(overlay.status_label.text.begins_with("Компьютерный режим выключен.") and overlay.status_label.text.contains("Служба отвечает"),"late healthy receipt retains off state")
 check(not ComputerClient.computer_control_enabled(),"late healthy receipt never grants access")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: late healthy receipt never grants access")
 overlay.enabled_toggle.button_pressed=true
 check(overlay.status_label.text.contains("Служба отвечает") and overlay.status_label.text.contains("не проверено") and not overlay.status_label.text.begins_with("Компьютерный режим выключен."),"enabled healthy receipt truthful")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: enabled healthy receipt truthful")
 overlay._refresh_health()
 fake.deliver.emit({"ok":true,"computer_supported":false,"platform":"linux"})
 await process_frame
 check(overlay.status_label.text.contains("недоступен на этой платформе"),"unsupported platform unchanged")
 check(overlay.status_label.accessibility_name == overlay.status_label.text and not overlay.status_label.accessibility_name.is_empty(),"accessible status: unsupported platform unchanged")
 overlay._refresh_health()
 overlay.setup_busy=true
 overlay.status_label.text="Подготовка выполняется"
 fake.deliver.emit(failure)
 await process_frame
 check(overlay.status_label.text=="Подготовка выполняется","health does not overwrite active setup")
 overlay.enabled_toggle.button_pressed=false
 check(overlay.status_label.text=="Подготовка выполняется" and not ComputerClient.computer_control_enabled(),"revocation retains installer status")
 print("CHECKS=%s FAIL=%s"%[checks,failures])
 host.queue_free()
 await process_frame
 quit(0 if failures==0 else 1)
