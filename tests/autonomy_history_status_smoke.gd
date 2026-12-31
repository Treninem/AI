extends SceneTree
class FixtureAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return false
	func runtime_info() -> Dictionary: return {"platform":"Linux","model_installed":false,"desktop":{"engine_installed":false,"running":false}}
	func warmup() -> Dictionary: return {"ok":false}

var checks:=0
var failures:=0
func ck(label:String,good:bool):
	checks+=1
	if not good:
		failures+=1
		print("FAIL ",label)
func _initialize(): run.call_deferred()
func settle():
	await create_timer(0.3).timeout
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	var requested:=Vector2i(1280,900)
	match OS.get_environment("TQ_AUTONOMY_SIZE"):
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
	var panel=main.get_node("SettingsOverlay")
	var center:=main.get_node("SelfImprovementCenter") as SelfImprovementOverlay
	var coordinator:=main.get_node("AutonomousCoordinator") as AuroraAutonomousCoordinator
	panel.show_settings("autonomy")
	await settle()
	var label:Label=panel._auto_improvement_status
	var button:=panel.popup.find_child("SettingsAutonomyRunNow",true,false) as Button
	ck("actual settings button",button!=null and label.is_visible_in_tree())
	ck("idle initialized",label.text.contains("не выполняется"))
	ck("no installed extensions truthful",panel.improvement_status.text.contains("Нет установленных улучшений") and not panel.improvement_status.text.contains("0 из 0"))
	var ext:=main.get_node("RuntimeExtensions") as RuntimeExtensionManager
	var old_entries:=ext.entries.duplicate(true)
	var old_active:=ext.active_instances.duplicate()
	ext.entries={"a":{"name":"Синтетическое"},"b":{"name":"Синтетическое 2"}}
	ext.active_instances={"a":RefCounted.new()}
	await settle()
	ck("actual installed vs active distinct",panel.improvement_status.text.contains("1 активно из 2"))
	ext.entries=old_entries
	ext.active_instances=old_active
	await settle()
	ck("inventory reverts without health probe",panel.improvement_status.text.contains("Нет установленных улучшений"))
	center.history=[]
	center._set_busy(true)
	await settle()
	ck("manual busy truthful",label.text.contains("ручная проверка") and button.disabled)
	await center.run_automatic_now(label)
	ck("manual busy does not admit automatic",center.history.is_empty())
	center._set_busy(false)
	await settle()
	ck("manual stop clears automatic busy",not button.disabled and label.text.contains("не выполняется"))
	var no_mutation:={"ok":true,"research_attempted":false,"mutation_attempted":false,"mutation_applied":false}
	coordinator._cycle_running=true
	await settle()
	ck("background cycle status",label.text.contains("выполняется"))
	ck("disable duplicate start",button.disabled)
	await center.run_automatic_now(label)
	ck("busy click truthful",label.text.contains("выполняется") and center.history.is_empty())
	coordinator._cycle_running=false
	coordinator.autonomous_cycle_completed.emit(no_mutation)
	await settle()
	ck("background result replaces busy",label.text.contains("не запускалась") and not label.text.contains("выполняется"))
	ck("enable repeat after finish",not button.disabled)
	ck("one completed event",center.history.size()==1)
	ck("date shown",center._history_summary.text.contains(str(center.history[0].time).replace("T"," ")) and center._history_summary.text.contains("UTC"))
	ck("no mutation not false achievement",center._history_summary.text.contains("не запускалась"))
	# Actual stage signal, no runtime called.
	main.improver.mutation_population_started.emit("Цель теста",5)
	ck("start not completed",center._history_summary.text.contains("начата") and center._history_summary.text.contains("5"))
	var t:={"ok":true,"population_size":5,"verified_count":3,"mutation_applied":false,"winner":{"score":0.83}}
	main.improver.mutation_tournament_completed.emit(t)
	ck("pass but not applied",center._history_summary.text.contains("не применён") or center._history_summary.text.contains("не применено"))
	ck("counts shown",center._history_summary.text.contains("5") and center._history_summary.text.contains("3"))
	var rejected:={"ok":false,"stage":"master_stop","error":"synthetic stop"}
	coordinator.autonomous_cycle_failed.emit(rejected)
	await settle()
	ck("stop status honest",label.text.contains("остановлена") and label.text.contains("не примен"))
	ck("failed history accurate",center._history_summary.text.contains("остановлена"))
	var stored_history:=center.history.duplicate(true)
	center._load_history()
	ck("history persistence",center.history==JSON.parse_string(JSON.stringify(stored_history)))
	panel.show_mutations()
	await settle()
	ck("mutations in same settings",center._content.get_parent()==panel._improvement_host and not center.popup.visible)
	ck("auto status after navigation",label.text.contains("остановлена"))
	center._automatic_last_status=""
	await settle()
	ck("last persisted result restored",label.text.contains("Последняя проверка") and label.text.contains("остановлена"))
	ck("history wraps in view",center._history_summary.autowrap_mode!=TextServer.AUTOWRAP_OFF and center._history_summary.size.x<=panel.popup.size.x)
	ck("automatic caption wraps",label.autowrap_mode!=TextServer.AUTOWRAP_OFF and label.size.x<=panel.popup.size.x)
	ck("no raw diagnostics in history",not center._history_summary.text.contains("synthetic stop"))
	ck("logical viewport",root.content_scale_size==requested)
	print("AUTONOMY_STATUS_RESULT ",checks-failures,"/",checks," failures=",failures)
	quit(0 if failures==0 else 1)
