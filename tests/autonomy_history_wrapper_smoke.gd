extends SceneTree
# Test-only subclasses, no health probes, actual mutation, activation or model.
class FakeCoordinator extends AuroraAutonomousCoordinator:
	var calls:=0
	var emit_terminal:=true
	var result:Dictionary={}
	func _ready() -> void: pass
	func run_autonomous_cycle() -> Dictionary:
		calls+=1
		_cycle_running=true
		await get_tree().create_timer(0.12).timeout
		_cycle_running=false
		if emit_terminal:
			if bool(result.get("ok",false)):
				autonomous_cycle_completed.emit(result)
			else:
				autonomous_cycle_failed.emit(result)
		return result.duplicate(true)

class FakeImprover extends SelfImprover:
	var calls:=0
	var result:Dictionary={}
	func run_mutation_tournament(_goal:String,_requested_count:=5)->Dictionary:
		calls+=1
		await get_tree().process_frame
		mutation_tournament_completed.emit(result)
		return result.duplicate(true)
class FixtureHost extends Node:
	var improver:SelfImprover
class FixtureCenter extends SelfImprovementOverlay:
	func _improvement_platform_supported()->bool: return true

var checks:=0
var bad:=0
func ck(label:String,good:bool):
	checks+=1
	if not good:bad+=1;print("FAIL ",label)
func _initialize():run.call_deferred()
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.gui_embed_subwindows=true
	var host:=FixtureHost.new()
	var improver:=FakeImprover.new()
	host.improver=improver
	host.add_child(improver)
	var coordinator:=FakeCoordinator.new()
	coordinator.name="AutonomousCoordinator"
	coordinator.set_master_authorized(true)
	host.add_child(coordinator)
	var center:=FixtureCenter.new()
	host.add_child(center)
	root.add_child(host)
	await process_frame
	await process_frame
	var target:=Label.new()
	var target2:=Label.new()
	host.add_child(target)
	host.add_child(target2)
	var success:={"ok":true,"goal":"Проверка теста","research_attempted":false,"mutation_attempted":false,"mutation_applied":false}
	coordinator.result=success.duplicate(true)
	center.run_automatic_now(target)
	ck("manual auto running",center.busy and coordinator._cycle_running and center.automatic_check_text().contains("выполняется"))
	await center.run_automatic_now(target2)
	ck("duplicate click no extra call",coordinator.calls==1 and target2.text.contains("выполняется"))
	await create_timer(0.22).timeout
	ck("one terminal after signal and return",center.history.size()==1 and center.history[0].kind=="manual_autonomous_cycle")
	ck("terminal truthful",target.text.contains("не запускалась") and not center.busy and not center.automatic_check_busy())
	coordinator.result={"ok":false,"stage":"compatibility"}
	await center.run_automatic_now(target)
	ck("one failure signal and return",center.history.size()==2 and center.history[0].kind=="manual_autonomous_cycle" and not center.history[0].ok)
	ck("failure status",target.text.contains("совместимости"))
	coordinator.emit_terminal=false
	coordinator.result={"ok":false,"stage":"master_stop"}
	await center.run_automatic_now(target)
	ck("no signal fallback once",center.history.size()==3 and not center.history[0].ok and target.text.contains("остановлена"))
	improver.result={"ok":false,"stage":"mutation_stopped"}
	await center._run_improvement(false,"Цель теста")
	ck("manual tournament one terminal",center.history.size()==4 and center.history[0].kind=="manual_tournament" and improver.calls==1)
	ck("manual status independent",center.automatic_check_text().contains("остановлена") and not center.busy)
	# Valid-looking output with missing generation receipt must be rejected
	# before any extension manager/activation (none is installed in this fixture).
	improver.result={"ok":true,"population_size":5,"verified_count":3}
	await center._run_improvement(false,"Второй тест")
	ck("stale tournament not applied",center.history.size()==5 and not center.history[0].ok and center.history[0].kind=="manual_tournament")
	ck("no extension manager present",center._extensions()==null)
	# During an automatic coordinator cycle a tournament result is not final.
	coordinator._cycle_running=true
	improver.mutation_tournament_completed.emit({"ok":true,"population_size":5,"verified_count":3})
	ck("no provisional result logged",center.history.size()==5)
	coordinator._cycle_running=false
	coordinator.autonomous_cycle_completed.emit({"ok":true,"mutation_attempted":true,"mutation_applied":false,"tournament":{"ok":true,"population_size":5,"verified_count":3},"activation":{"ok":false}})
	ck("final auto count once",center.history.size()==6 and center.history[0].kind=="autonomous_cycle")
	ck("activation failure described",center.automatic_check_text().contains("ошибка активации") and center.automatic_check_text().contains("не применено"))
	# Old duplicate display is only same-second exact adjacent manual/signal pair.
	var old_row:={"time":"2026-12-30T14:00:00","kind":"manual_autonomous_cycle","ok":true,"details":success}
	var older:=old_row.duplicate(true)
	older.kind="autonomous_cycle"
	var another:=older.duplicate(true)
	another.time="2026-12-30T13:59:59"
	center.history=[old_row,older,another,{"kind":"remove","ok":false,"details":{}}]
	var raw:=JSON.stringify(center.history)
	center._refresh_history_summary()
	ck("legacy pair hides one of four display rows",center._history_summary.text.split("\n").size()==4 and center._history_summary.text.count("2026-12-30 14:00:00 UTC")==1)
	ck("older distinct entry preserved",center._history_summary.text.contains("2026-12-30 13:59:59 UTC"))
	ck("undated entry truthful",center._history_summary.text.contains("Дата неизвестна"))
	ck("history storage not modified",JSON.stringify(center.history)==raw)
	center._save_history()
	center.history=[]
	center._load_history()
	ck("raw history preserved across reload",center.history.size()==4 and center.history[0].kind=="manual_autonomous_cycle" and center.history[1].kind=="autonomous_cycle")
	ck("user goal visible",center._history_summary.text.contains("Цель: Проверка теста"))
	# Fresh repeated same-kind rows are not hidden.
	center.history=[older,older.duplicate(true)]
	center._refresh_history_summary()
	ck("no fuzzy same-kind dedup",center._history_summary.text.split("\n").size()==3)
	host.queue_free()
	await process_frame
	print("AUTONOMY_WRAPPER_RESULT ",checks-bad,"/",checks," failures=",bad)
	quit(0 if bad==0 else 1)
