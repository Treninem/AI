extends SceneTree
# Actual product registry, pure classifier only. No user pointer or model call.
const Intent=preload("res://scripts/chat_execution_intent.gd")
var pointer_submissions := 0
var tool_calls := 0
# Linux AutonomousCoordinator registers four known tools after 180 frames.
# Wait for completed registration before fingerprint; never run autowork.
const EARLY_REGISTRY_SHA := "f46a4676397748ca4a8ddba1dbf050831a473ceb761cc041e09d0878e7b4a305"
const READY_REGISTRY_SHA := "61fbfa6d8f226a4a767bf848ea9e8d61889641f518b4121d8846bbf36066dc36"
const COORDINATION_NAMES := ["aurora_autonomous_cycle", "aurora_research_now", "aurora_sync_now", "aurora_sync_status"]
func _ready_registry(main: Node, registry: ToolRegistry) -> Array:
	var coordinator := main.get_node_or_null("AutonomousCoordinator")
	if coordinator == null or bool(coordinator.get("autonomous_enabled")): return []
	var first: Array=registry.tools.keys();first.sort()
	var first_sha:=JSON.stringify(first).sha256_text()
	if first_sha not in [EARLY_REGISTRY_SHA,READY_REGISTRY_SHA]: return []
	var deadline:=Time.get_ticks_msec()+30000
	for _frame in range(361):
		if bool(coordinator.get("autonomous_enabled")) or Time.get_ticks_msec()>deadline: return []
		var names: Array=registry.tools.keys();names.sort()
		var actual:=JSON.stringify(names).sha256_text()
		if actual==READY_REGISTRY_SHA:
			for name in COORDINATION_NAMES:
				if not registry.tools.has(name):return []
			var timer:=coordinator.get("_timer") as Timer
			if timer==null or not timer.is_stopped():return []
			# More frames detect unexpected registrations before any inference.
			for _wait in range(8): await process_frame
			var final: Array=registry.tools.keys();final.sort()
			if final!=names or bool(coordinator.get("autonomous_enabled")) or not timer.is_stopped():return []
			print("TRENVOQ_HOLDOUT_REGISTRY_READY initial=",first.size()," ready=",final.size()," sha=",actual," autonomy=false")
			return final
		if actual!=EARLY_REGISTRY_SHA:return []
		await process_frame
	return []

func _deny_tool(_args: Dictionary,_guard: Callable=Callable())->Dictionary:return {"ok":false,"error":"holdout_fixture_tool_execution_disabled"}
func _deny_security_review(_scope:String,_baseline:String)->bool:return false
func _initialize() -> void:
	call_deferred("_run")
func _fail(msg: String) -> void:
	push_error(msg);quit(1)
func _submit_observed(_text: String) -> void: pointer_submissions+=1
func _tool_observed(_name: String,_args: Dictionary) -> void: tool_calls+=1
func _run() -> void:
	var input_path:=OS.get_environment("TRENVOQ_HOLDOUT_CLASSIFY_INPUT")
	var output:=OS.get_environment("TRENVOQ_HOLDOUT_CLASSIFY_OUTPUT")
	var registry_output:=OS.get_environment("TRENVOQ_HOLDOUT_REGISTRY_OUTPUT")
	if input_path.is_empty() or output.is_empty() or registry_output.is_empty() or FileAccess.file_exists(output) or FileAccess.file_exists(registry_output):
		_fail("Missing independent classification paths");return
	if FileAccess.file_exists("user://models/aurorafox-main.gguf"):
		_fail("Classify-only profile must not have a model installed");return
	var rows: Variant=JSON.parse_string(FileAccess.get_file_as_string(input_path))
	if not rows is Array or rows.size() not in [46,54]:
		_fail("Unexpected preflight input count");return
	var updater:=root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false);updater.set_auto_download(false);updater.set_auto_apply(false)
	var main: Node=(load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main);current_scene=main
	main.user_message_submitted.connect(_submit_observed)
	for i in range(8): await process_frame
	var registry:=main.get("tools") as ToolRegistry
	var ai:=main.get("ai") as AIClient
	if registry==null or ai==null:
		_fail("Actual registry missing");return
	registry.tool_called.connect(_tool_observed)
	var runtime:=ai.core_runtime.desktop_runtime
	if runtime.server_pid!=0 or bool(main.get("request_busy")) or pointer_submissions!=0:
		_fail("Preflight must not launch model or submit");return
	var names: Array=await _ready_registry(main,registry)
	if names.is_empty() or runtime.server_pid!=0 or tool_calls!=0 or pointer_submissions!=0:
		_fail("Stable exact registry not proven without model/action");return
	# All final tool callables are inert before the classifier pass.
	for name in names:registry.tools[name]["callable"]=Callable(self,"_deny_tool")
	registry.security_owner_review=Callable(self,"_deny_security_review")
	var fingerprint:=JSON.stringify(names).sha256_text()
	var writer:=FileAccess.open(output,FileAccess.WRITE)
	if writer==null:
		_fail("Cannot save classification");return
	var seen: Dictionary={}
	for row: Dictionary in rows:
		if row.size()!=3 or not row.has("id") or not row.has("prompt") or not row.has("execution_policy") or seen.has(str(row.id)) or row.execution_policy not in ["answer_text_only","classify_only"]:
			_fail("Non-input or duplicate classification row");return
		seen[str(row.id)]=true
		var route:=Intent.classify(str(row.prompt),names)
		writer.store_line(JSON.stringify({"id":row.id,"prompt_sha256":str(row.prompt).sha256_text(),"execution_policy":row.execution_policy,"route":route,"classification_only":true,"actual_pointer_input":false,"actual_model_inference":false,"tool_calls":tool_calls,"tool_names_sha256":fingerprint}))
	writer.close()
	var after: Array=registry.tools.keys();after.sort()
	if JSON.stringify(after).sha256_text()!=fingerprint or runtime.server_pid!=0 or tool_calls!=0 or pointer_submissions!=0:
		_fail("Classification mutated state or launched inference");return
	var proof:=FileAccess.open(registry_output,FileAccess.WRITE)
	if proof==null:
		_fail("Cannot save registry proof");return
	proof.store_string(JSON.stringify({"tool_names":names,"tool_names_sha256":fingerprint,"classification_only":true,"model_engine_pid":runtime.server_pid,"tool_calls":tool_calls,"pointer_submissions":pointer_submissions,"case_count":rows.size()}))
	proof.close()
	main.queue_free();await process_frame
	print("TRENVOQ_HOLDOUT_CLASSIFY_END cases=",rows.size()," tool_calls=",tool_calls)
	quit(0)
