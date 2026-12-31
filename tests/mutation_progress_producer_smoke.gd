extends SceneTree
# Isolated actual tournament loops, synthetic proposal/test/review/store seams.
# No generation, tools, source writes or activation.
class DummyAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return true
class Owner extends Node:
	func get_settings() -> Dictionary: return {"master_enabled":true}
class HotFixture extends SelfImprover:
	var proposals:=0
	var stages:=0
	func _mutation_platform_supported() -> bool: return true
	func propose_improvement(_goal:String, mutation_index:=0, _strategy:="balanced", _previous_signatures:Array=[], _epoch:=-1) -> Dictionary:
		proposals+=1
		if mutation_index==0: return {"ok":false}
		return {"ok":true,"proposal":{"path":"res://generated/fixture_%d.gd"%mutation_index,"content":"fixture %d"%mutation_index,"reason":"fixture"}}
	func evaluate_generated_module(_proposal:Dictionary,_epoch:=-1)->Dictionary:
		_emit_improvement_stage("runtime_contract_test",{})
		if _proposal.path.ends_with("1.gd"):return {"ok":false,"verified":false}
		return {"ok":true,"verified":true}
	func _judge_verified_candidates(_goal:String,_candidates:Array,_epoch:int)->Dictionary:return {"ok":false}
	func apply_generated_module(_proposal:Dictionary,_epoch:=-1)->Dictionary:
		stages+=1
		return {"ok":true,"stage_path":"synthetic-not-a-file","verification":{"ok":true}}
class CoreFixture extends CoreImprovementPipeline:
	var proposals:=0
	var stores:=0
	func _ready()->void:pass
	func _bind_existing()->void:pass
	func _candidate_platform_supported()->bool:return true
	func _signed_update_busy()->bool:return false
	func _select_target(_goal:String,_requested:String)->String:return "scripts/agent_core.gd"
	func _read_res_source(_target:String)->Dictionary:return {"ok":true,"content":"fictional baseline"}
	func _propose(_goal:String,_target:String,_original:String,mutation_index:int,_mutation_count:int)->Dictionary:
		proposals+=1
		if mutation_index==0:return {"ok":false}
		return {"ok":true,"proposal":{"content":"fixture %d"%mutation_index,"reason":"fixture"}}
	func _validate_candidate(_target:String,_original:String,_proposal:Dictionary)->Dictionary:return {"ok":true,"source_contract":{}}
	func _verify_in_workspace(_goal:String,_target:String,content:String)->Dictionary:
		return {"ok":content!="fixture 1"}
	func _comparative_review(_goal:String,_target:String,_original:String,candidate:String,_verification:Dictionary,_proposal:Dictionary)->Dictionary:
		return {"ok":true,"improved":candidate!="fixture 2","baseline_score":50.0,"candidate_score":80.0}
	func _store_candidate(_goal:String,_target:String,_original:String,_proposal:Dictionary,_verification:Dictionary)->Dictionary:
		stores+=1
		return {"ok":true,"candidate_id":"fixture-only"}
	func _save_state()->void:pass
var checks:=0
var bad:=0
func ck(label:String,good:bool):
	checks+=1
	if not good:bad+=1;print("FAIL ",label)
func _initialize():run.call_deferred()
func track(rows:Array, state:Dictionary):
	if state.active: rows.append(state.duplicate(true))
func check_rows(rows:Array, expected:Array, requested:int, label:String):
	var actual:Array=[]
	for row in rows:
		if int(row.requested)!=requested:continue
		var pair:=[int(row.completed),int(row.verified)]
		if actual.is_empty() or actual.back()!=pair:actual.append(pair)
	ck(label+" exact count transitions",actual==expected)
	print(label," ",actual)
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	var owner:=Owner.new()
	var hot:=HotFixture.new()
	var core:=CoreFixture.new()
	var ai:=DummyAI.new()
	var tools:=ToolRegistry.new()
	hot.ai=ai;hot.tools=tools;core.ai=ai;core.tools=tools
	owner.add_child(hot);owner.add_child(core)
	root.add_child(owner)
	var hot_rows:Array=[]
	hot.mutation_control_changed.connect(func(state):track(hot_rows,state))
	var result:=await hot.run_mutation_tournament("test",3)
	ck("hot actual loop",result.ok and result.population_size==4 and result.verified_count==3 and hot.proposals==5 and hot.stages==1)
	check_rows(hot_rows,[[0,0],[1,0],[2,1],[3,2],[4,3]],3,"hot")
	ck("stage emitted from production helper",hot_rows.any(func(row):return row.stage=="runtime_contract_test"))
	ck("target is not a hard cap",hot.mutation_status().completed==4 and hot.mutation_status().requested==3)
	hot_rows.clear()
	var rerun:=await hot.run_mutation_tournament("second",3)
	ck("fresh hot resets counts",rerun.ok and hot_rows[0].completed==0 and hot_rows[0].verified==0)
	core.tournament_candidate_count=5
	var core_rows:Array=[]
	core.mutation_control_changed.connect(func(state):track(core_rows,state))
	var core_result:=await core.run_candidate("test")
	ck("core actual loop",core_result.ok and core.proposals==6 and core.stores==1)
	check_rows(core_rows,[[0,0],[1,0],[2,0],[3,1],[4,2],[5,3]],5,"core")
	ck("core exact counts",core.mutation_status().completed==5 and core.mutation_status().verified==3 and not core._running)
	ck("core source distinct",core.mutation_status().origin=="core")
	ai.core_runtime.android_runtime.free()
	ai.core_runtime.desktop_runtime.free()
	ai.core_runtime.free()
	ai.free()
	tools.free()
	owner.free()
	print("MUTATION_PRODUCER_RESULT ",checks-bad,"/",checks)
	quit(0 if bad==0 else 1)
