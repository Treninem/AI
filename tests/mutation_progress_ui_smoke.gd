extends SceneTree
class FixtureAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return false
	func runtime_info() -> Dictionary: return {"platform":"Linux","model_installed":false,"desktop":{"engine_installed":false,"running":false}}
	func warmup() -> Dictionary: return {"ok":false}

var checks:=0
var bad:=0
func ck(label:String,good:bool):
	checks+=1
	if not good:bad+=1;print("FAIL ",label)
func _initialize():run.call_deferred()
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	var requested:=Vector2i(1280,900)
	match OS.get_environment("TQ_MUTATION_SIZE"):
		"1":requested=Vector2i(1050,620)
		"2":requested=Vector2i(560,460)
	root.size=requested
	root.content_scale_size=requested
	Engine.max_fps=120
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main=(load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	main.ai=FixtureAI.new()
	root.add_child(main)
	current_scene=main
	await create_timer(0.7).timeout
	var imp:=main.get("improver") as SelfImprover
	var core:=main.get_node("CoreImprovementPipeline") as CoreImprovementPipeline
	var center:=main.get_node("SelfImprovementCenter") as SelfImprovementOverlay
	var settings:=main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var indicator:=main.find_child("DesktopSidebarMutationButton",true,false) as Button
	var rail:=main.find_child("DesktopRailMutationButton",true,false) as Button
	ck("idle",not indicator.visible and not rail.visible and main.can_auto_apply_update())
	imp._mutation_active=true
	imp._mutation_requested=5
	imp._mutation_goal="Синтетическая цель"
	imp._mutation_stage="proposal"
	imp.mutation_control_changed.emit(imp.mutation_status())
	indicator.pressed.emit()
	await create_timer(0.4).timeout
	var label:=center._mutation_status_label
	ck("actual page",settings.popup.visible and label.is_visible_in_tree() and center._content.get_parent()==settings._improvement_host)
	ck("actual goal",label.text.contains("Синтетическая цель"))
	ck("actual stage",label.text.contains("Создание варианта"))
	ck("actual target count",label.text.contains("Цель по вариантам: 5"))
	ck("no percentage",not label.text.contains("%"))
	ck("indicator",indicator.visible and rail.visible)
	ck("active blocks restart",not main.can_auto_apply_update())
	# Feed the real progress state if implemented; no actual generation.
	if imp.mutation_status().has("completed"):
		imp.set("_mutation_completed",2)
		imp.set("_mutation_verified",1)
	imp._mutation_stage="candidate_test"
	imp.mutation_control_changed.emit(imp.mutation_status())
	ck("candidate stage",label.text.contains("Проверка варианта"))
	ck("completed count",label.text.contains("Проверено: 2"))
	ck("verified count",label.text.contains("Прошли: 1"))
	center._mutation_pause.pressed.emit()
	ck("pause pending",label.text.contains("Пауза после текущего действия") and not main.can_auto_apply_update())
	# Real cooperative boundary on active synthetic state.
	imp._mutation_boundary(imp._mutation_epoch,"candidate_checked")
	await process_frame
	ck("pause boundary",imp.mutation_status().waiting_at_boundary and label.text.contains("На паузе"))
	ck("paused blocks restart",not main.can_auto_apply_update())
	center._mutation_play.pressed.emit()
	await process_frame
	await process_frame
	ck("resume safe boundary",not imp.mutation_status().waiting_at_boundary and imp.mutation_status().mode=="running")
	ck("counts retained",label.text.contains("Проверено: 2"))
	ck("core second source",core.begin_external_mutation("Эволюционная цель",func(_s,_a):return true))
	if core.mutation_status().has("requested"):
		core.set("_mutation_requested",4)
		core.set("_mutation_completed",3)
		core.set("_mutation_verified",2)
	core._mutation_stage="winner_final_verification"
	core.mutation_control_changed.emit(core.mutation_status())
	ck("both source goals",label.text.contains("Синтетическая цель") and label.text.contains("Эволюционная цель"))
	ck("core stage",label.text.contains("Повторная проверка победителя"))
	ck("core counts distinct",label.text.contains("Цель по вариантам: 4") and label.text.contains("Проверено: 3") and label.text.contains("Прошли: 2"))
	var manager:=main.get_node("AutonomySettings") as AutonomySettingsManager
	var prior_master:bool=manager.settings.master_enabled
	manager.settings.master_enabled=true
	center._mutation_pause.pressed.emit()
	core._mutation_boundary("before_proposal")
	await process_frame
	ck("core pause boundary",core.mutation_status().waiting_at_boundary and label.text.contains("На паузе"))
	center._mutation_stop.pressed.emit()
	await process_frame
	ck("both stopping",imp.mutation_status().mode=="stopped" and core.mutation_status().mode=="stopped" and center._mutation_play.disabled and label.text.contains("Остановка"))
	ck("still blocks restart while unwinding",not main.can_auto_apply_update())
	imp._mutation_active=false
	imp._mutation_waiting=false
	imp.mutation_control_changed.emit(imp.mutation_status())
	ck("core still active",indicator.visible and not main.can_auto_apply_update())
	core.end_external_mutation()
	manager.settings.master_enabled=prior_master
	ck("idle after unwind",not indicator.visible and not rail.visible and not center._mutation_play.disabled and main.can_auto_apply_update())
	ck("stopped status not stale goal",not label.text.contains("Эволюционная цель") and not label.text.contains("Синтетическая цель"))
	# Real Main and actual button: blocked start is explained without
	# silently resuming stopped jobs or erasing an unsent draft.
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater._sidebar_update_busy = true
	var input: TextEdit = main.get("input")
	input.text = "Несохранённый черновик"
	center._mutation_play.pressed.emit()
	ck("pending button explained",center.status_label.text.contains("Сначала завершите обновление"))
	ck("pending doesn't resume stopped",imp.mutation_status().mode=="stopped" and core.mutation_status().mode=="stopped")
	ck("pending doesn't launch work",not imp.mutation_status().active and not core.mutation_status().active)
	ck("draft preserved",input.text=="Несохранённый черновик" and not main.can_auto_apply_update())
	updater._sidebar_update_busy = false
	ck("no stale admission block after failure",not imp._signed_update_busy() and not core._signed_update_busy())
	input.text = ""
	ck("owner idle after draft clears",main.can_auto_apply_update())
	print("MUTATION_PROGRESS_RESULT ",checks-bad,"/",checks," size=",requested)
	quit(0 if bad==0 else 1)
