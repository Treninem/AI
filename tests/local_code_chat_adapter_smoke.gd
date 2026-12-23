extends SceneTree
const Adapter=preload("res://scripts/local_code_chat_adapter.gd")
const Profile=preload("res://scripts/local_model_profile.gd")
const GENERAL:=Profile.DEFAULT_ID
const CODER:="synthetic_coder"
const SHA:="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
class Probe extends RefCounted:
	var tree:SceneTree
	var adapter:RefCounted
	var cfg:Dictionary={}
	var state:Dictionary={}
	var event_log:Array[String]=[]
	var select_calls:Array[String]=[]
	var dispatch_calls:=0
	var snapshot_calls:=0
	var expected_envelope:Dictionary={}
	var last_dispatch_fingerprint:=""
	var cancelled:=false
	var stale:=false
	var cancel_on_select:=false
	var stale_on_select:=false
	var fail_coder:=false
	var restored_general:=false
	var fail_general:=false
	var dispatch_failure:=false
	var cancel_on_dispatch:=false
	var wrong_model_result:=false
	var wrong_post_identity:=false
	var wrong_model_filename:=false
	var reenter_on_select:=false
	var reentrant:Dictionary={}
	func snapshot()->Dictionary:
		snapshot_calls+=1;event_log.append("snapshot:"+str(state.selected_profile_id));return state.duplicate(true)
	func valid(envelope:Dictionary)->bool:return not stale and JSON.stringify(envelope)==JSON.stringify(expected_envelope)
	func cancel()->bool:return cancelled
	func select(id:String)->Dictionary:
		select_calls.append(id);event_log.append("select_start:"+id)
		state.switch_idle=false
		await tree.process_frame
		if reenter_on_select:
			reenter_on_select=false
			reentrant=await adapter.run_once(expected_envelope,cfg,Callable(self,"snapshot"),Callable(self,"select"),Callable(self,"dispatch"),Callable(self,"valid"),Callable(self,"cancel"))
		if cancel_on_select:cancel_on_select=false;cancelled=true
		if stale_on_select:stale_on_select=false;stale=true
		state.switch_idle=true
		if id==CODER and fail_coder:
			state.selected_profile_id=GENERAL;state.selected_worker_ready=restored_general;event_log.append("select_failed:"+id)
			return {"ok":false,"previous_restored":restored_general,"selected_model_id":GENERAL}
		if id==GENERAL and fail_general:
			state.selected_profile_id=CODER;state.selected_worker_ready=true;event_log.append("select_failed:"+id)
			return {"ok":false,"previous_restored":true,"selected_model_id":CODER}
		state.selected_profile_id=id;state.selected_worker_ready=true;event_log.append("select_end:"+id);return {"ok":true,"selected_model_id":id}
	func dispatch(envelope:Dictionary,expected:String)->Dictionary:
		dispatch_calls+=1;event_log.append("dispatch:"+expected);last_dispatch_fingerprint=JSON.stringify(envelope)
		assert(state.switch_idle and state.selected_worker_ready and state.selected_profile_id==expected)
		envelope["task"]="mutated in mock copy"
		await tree.process_frame
		if cancel_on_dispatch:cancelled=true
		if wrong_post_identity:state.selected_profile_id=GENERAL if expected==CODER else CODER
		var metadata:={"response_origin":"inert_mock","custom":"preserve exact"}
		if wrong_model_filename:metadata["active_model"]="unverified.gguf"
		return {"ok":not dispatch_failure,"observed_profile_id":GENERAL if wrong_model_result and expected==CODER else (CODER if wrong_model_result else expected),"answer":"synthetic response","metadata":metadata}
class MockDesktop extends RefCounted:
	var idle:=true
	var live:=true
	func model_switch_idle()->bool:return idle
	func selected_worker_live(_path:String)->bool:return live
class MockRuntime extends RefCounted:
	var desktop_runtime:=MockDesktop.new()
	var selected_profile_id:=GENERAL
	var model_path:="user://models/aurorafox-main.gguf"
	var _model_switch_in_progress:=false
	var profile_rows:Array=[]
	var select_calls:=0
	var warm_calls:=0
	var warm_success:=true
	func _desktop_profile_switch_supported()->bool:return true
	func available_model_profiles()->Array:return profile_rows.duplicate(true)
	func select_local_profile(id:String)->Dictionary:
		select_calls+=1;var old:=selected_profile_id;selected_profile_id=id
		return {"ok":true,"selected_model_id":id,"unchanged":old==id}
	func warmup_selected()->Dictionary:
		warm_calls+=1;desktop_runtime.live=warm_success;return {"ok":warm_success}
var tests:=0
var failures:=0
func _check(ok:bool,label:String)->void:
	tests+=1
	if not ok:failures+=1;printerr("ADAPTER_FAIL ",label)
func _initialize()->void:call_deferred("_run")
func _descriptor()->Dictionary:
	return {"id":CODER,"path":"user://models/verified/"+CODER+".gguf","sha256":SHA,"bytes":1600000000,"qualified":true,"engine_contract":Profile.ENGINE_CONTRACT,"template":"gguf_jinja","context_tokens":4096,"reasoning_policy":"direct_none","tokenizer_add_bos":false,"capabilities":["chat","structured_json","exact_tokenizer"],"minimum_total_ram_bytes":4294967296}
func _cfg()->Dictionary:
	var digest:=str(Profile.default_profile("user://models/aurorafox-main.gguf").sha256)
	return {"router_enabled":true,"mixed_gate_passed":true,"platform_switch_gate_passed":true,"general_sha256":digest,"coder_evidence":{"id":CODER,"sha256":SHA,"measured_code_session":true,"qualified_for_target_platform":true},"measured_costs":{"general_id":GENERAL,"general_sha256":digest,"coder_id":CODER,"coder_sha256":SHA,"general_warm_ms":10000,"coder_warm_ms":7000,"switch_in_ms":4500,"switch_out_ms":4500,"target_gain_percent":10}}
func _probe(adapter:RefCounted)->Probe:
	var p:=Probe.new();p.tree=self;p.adapter=adapter;p.cfg=_cfg();p.state={"profiles":[Profile.default_profile("user://models/aurorafox-main.gguf"),_descriptor()],"verified_available_ids":[GENERAL,CODER],"selected_profile_id":GENERAL,"selected_worker_ready":true,"switch_idle":true,"backend_switch_supported":true};return p
func _env(id:String="u-1",chat:String="chat-A",text:String="Объясни слово переменная.")->Dictionary:
	return {"chat_id":chat,"user_message_id":id,"task":text,"text":text,"ordinary_chat":true,"route":"answer","has_attachment":false,"has_quote":false,"input_origin":"typed","registered_tool_names":["read_file","write_file"],"local_origin":"","conversation_context":[{"role":"user","content":"synthetic previous context"}],"submitted_metadata":{"input_origin":"typed","fixture":"immutable"}}
func _code(id:String="u-code",chat:String="chat-A")->Dictionary:
	var x:=_env(id,chat,"Разбираем выражения на Ruby.");x.trusted_session_mode="code";x.trusted_planned_turns=8;return x
func _call(a:RefCounted,p:Probe,e:Dictionary,c:Variant=null)->Dictionary:
	p.expected_envelope=e.duplicate(true)
	return await a.run_once(e,p.cfg if c==null else c,Callable(p,"snapshot"),Callable(p,"select"),Callable(p,"dispatch"),Callable(p,"valid"),Callable(p,"cancel"))
func _run()->void:
	var a:=Adapter.new();var p:=_probe(a);var e:=_env();var d:=await _call(a,p,e,{})
	_check(d.delegate_existing and p.snapshot_calls==0 and p.dispatch_calls==0 and p.select_calls.is_empty(),"default off no callbacks")
	var local:=_env("u-local");local.local_origin="local_numeric_calculator";d=await _call(a,p,local)
	_check(d.delegate_existing and p.snapshot_calls==0,"local deterministic branch unchanged")
	var act:=_env("u-action","chat-A","Удали локальный файл demo.txt.");act.route="action";d=await _call(a,p,act)
	_check(d.delegate_existing and p.dispatch_calls==0 and p.snapshot_calls==0,"action not managed")
	for patch in [{"ordinary_chat":false},{"has_attachment":true},{"has_quote":true},{"input_origin":"voice_live"},{"route":"action"}]:
		var guarded:=_env("u-guard");guarded.merge(patch,true);d=await _call(a,p,guarded);_check(d.delegate_existing and p.snapshot_calls==0,"work/attachment/quote/voice/route mismatch unchanged")
	var bad:=_env();bad.user_message_id="";d=await _call(a,p,bad);_check(not d.delegate_existing and not d.dispatched,"missing captured ID fail closed")
	var before:=JSON.stringify(e);d=await _call(a,p,e)
	_check(d.dispatched and d.response_origin_claim==GENERAL and p.dispatch_calls==1 and p.select_calls.is_empty(),"ready general one dispatch")
	_check(p.last_dispatch_fingerprint==before and JSON.stringify(e)==before and d.chat_id==e.chat_id and d.user_message_id==e.user_message_id,"chat/task/context/metadata preserved")
	_check(d.dispatch_result.metadata.custom=="preserve exact" and d.dispatch_result.metadata.response_origin=="inert_mock" and d.routing_metadata.confirmed_local_model_profile_id==GENERAL,"existing metadata unchanged separate routing proof")
	d=await _call(a,p,e);_check(not d.dispatched and d.reason=="duplicate_ticket_no_replay" and p.dispatch_calls==1,"same ticket never replayed")
	p.reenter_on_select=true;d=await _call(a,p,_code())
	_check(d.dispatched and d.response_origin_claim==CODER and p.select_calls==[CODER] and p.dispatch_calls==2,"old general -> coder verified -> dispatch")
	_check(p.event_log.find("select_start:"+CODER)<p.event_log.find("select_end:"+CODER) and p.event_log.find("select_end:"+CODER)<p.event_log.find("dispatch:"+CODER),"selection completes before dispatch")
	_check(p.reentrant.reason=="switch_or_request_busy" and not p.reentrant.dispatched and a.affinity_for("chat-A").role=="code","concurrent request blocked while switching and affinity committed")
	d=await _call(a,p,_env("u-follow","chat-A","А что будет дальше?"));_check(d.dispatched and d.response_origin_claim==CODER and p.select_calls==[CODER],"sticky chat, no extra selection")
	var local_coder:=_env("u-local-code");local_coder.local_origin="local_text_copy";d=await _call(a,p,local_coder);_check(d.delegate_existing and p.dispatch_calls==3 and p.select_calls==[CODER] and a.affinity_for("chat-A").role=="code","deterministic local reply preserves coder without model use")
	d=await _call(a,p,act);_check(not d.delegate_existing and d.reason.find("restore")>=0 and d.requires_general_restore and p.dispatch_calls==3,"unmanaged Work/action cannot inherit specialist")
	var leave:=await a.leave_managed_scope(Callable(p,"snapshot"),Callable(p,"select"));_check(leave.ok and p.select_calls==[CODER,GENERAL] and p.dispatch_calls==3,"explicit scope exit restores general without action dispatch")
	d=await _call(a,p,act);_check(d.delegate_existing and not d.dispatched,"action delegated unchanged after restore")
	d=await _call(a,p,_code("u-resume"));_check(d.dispatched and d.response_origin_claim==CODER,"resume same chat specialty")
	d=await _call(a,p,_env("u-other","chat-B","Назови цвет."));_check(d.dispatched and d.response_origin_claim==GENERAL and a.affinity_for("chat-A").role=="code" and a.affinity_for("chat-B").is_empty(),"new chat restores general without cross-affinity")
	# Explicit UI/user clearing resets only active chat state.
	d=await _call(a,p,_code("u-again"));var clear:=_env("u-clear","chat-A","Сменим тему: расскажи о деревьях.");d=await _call(a,p,clear)
	_check(d.dispatched and d.response_origin_claim==GENERAL and a.affinity_for("chat-A").is_empty(),"explicit topic clears affinity and restores general")
	# Cancel during asynchronous selection: restore previous actual route and no dispatch.
	a=Adapter.new();p=_probe(a);p.cancel_on_select=true;d=await _call(a,p,_code())
	_check(not d.dispatched and d.previous_restored and p.select_calls==[CODER,GENERAL] and p.dispatch_calls==0 and a.affinity_for("chat-A").is_empty(),"cancel during warmup restores old verified model")
	p.cancelled=false;d=await _call(a,p,_code());_check(not d.dispatched and d.reason=="duplicate_ticket_no_replay","cancelled reserved ticket never auto replay")
	a=Adapter.new();p=_probe(a);p.stale_on_select=true;d=await _call(a,p,_code())
	_check(not d.dispatched and d.previous_restored and p.select_calls==[CODER,GENERAL],"chat switch during selection restores known route")
	a=Adapter.new();p=_probe(a);p.cancelled=true;d=await _call(a,p,_code());_check(not d.dispatched and p.select_calls.is_empty(),"cancel before selection")
	a=Adapter.new();p=_probe(a);p.fail_coder=true;p.restored_general=true;d=await _call(a,p,_code())
	_check(d.dispatched and d.response_origin_claim==GENERAL and d.routing_metadata.fallback_before_dispatch and p.dispatch_calls==1 and p.select_calls==[CODER] and a.affinity_for("chat-A").is_empty(),"failed warmup verified general fallback before first dispatch")
	a=Adapter.new();p=_probe(a);p.fail_coder=true;p.restored_general=false;d=await _call(a,p,_code())
	_check(not d.dispatched and p.select_calls==[CODER] and p.dispatch_calls==0,"failed warmup no verified restore no dispatch or retry")
	a=Adapter.new();p=_probe(a);p.fail_coder=true;p.restored_general=true;p.cancel_on_select=true;d=await _call(a,p,_code())
	_check(not d.dispatched and d.previous_restored and p.select_calls==[CODER],"cancelled failed switch verifies runtime restore without second switch")
	a=Adapter.new();p=_probe(a);p.cancel_on_select=true;p.fail_general=true;d=await _call(a,p,_code())
	_check(not d.dispatched and not d.previous_restored and p.select_calls==[CODER,GENERAL],"failed cancellation restore no dispatch")
	p.cancelled=false;d=await _call(a,p,act);_check(d.requires_general_restore and not d.delegate_existing,"failed restore blocks unmanaged action")
	leave=await a.leave_managed_scope(Callable(p,"snapshot"),Callable(p,"select"));_check(not leave.ok and p.dispatch_calls==0,"failed scope exit no action dispatch")
	# Actual request outcome failure/cancellation never serial replay.
	a=Adapter.new();p=_probe(a);p.dispatch_failure=true;d=await _call(a,p,_env())
	_check(d.dispatched and d.reason=="dispatch_failed_no_replay" and d.response_origin_claim=="" and p.dispatch_calls==1,"failed inference callback no replay or false generated origin")
	d=await _call(a,p,_env());_check(not d.dispatched and p.dispatch_calls==1,"failed ticket never repeated")
	a=Adapter.new();p=_probe(a);p.cancel_on_dispatch=true;d=await _call(a,p,_env());_check(d.dispatched and d.reason=="cancelled_or_stale_after_dispatch_no_replay" and not d.has("dispatch_result") and p.dispatch_calls==1,"cancel after dispatch no response/replay")
	a=Adapter.new();p=_probe(a);p.wrong_model_result=true;d=await _call(a,p,_env());_check(d.dispatched and d.reason=="response_model_identity_unverified_no_replay" and d.response_origin_claim=="" and p.dispatch_calls==1,"unverified response origin no false label")
	a=Adapter.new();p=_probe(a);p.wrong_post_identity=true;d=await _call(a,p,_env());_check(d.dispatched and d.response_origin_claim=="" and p.dispatch_calls==1,"changed worker identity after dispatch no false label")
	d=await _call(a,p,act);_check(d.requires_general_restore and not d.delegate_existing,"unexpected non-general worker blocks unmanaged scope")
	a=Adapter.new();p=_probe(a);p.wrong_model_filename=true;d=await _call(a,p,_env());_check(d.dispatched and d.reason=="response_model_filename_conflict_no_replay" and d.response_origin_claim=="" and not d.has("dispatch_result"),"existing metadata filename disagreement no false label")
	# Exact runtime contract wrapper, synthetic Object only. No engine process.
	var mr:=MockRuntime.new();mr.profile_rows=[Profile.default_profile(mr.model_path),_descriptor()];mr.desktop_runtime.live=false
	var snap:=Adapter.runtime_snapshot(mr,[GENERAL,CODER]);_check(snap.selected_profile_id==GENERAL and not snap.selected_worker_ready and snap.backend_switch_supported,"snapshot actual live state")
	var warm:=await Adapter.runtime_select_or_warm(mr,GENERAL);_check(warm.ok and mr.select_calls==1 and mr.warm_calls==1 and Adapter.runtime_snapshot(mr,[GENERAL]).selected_worker_ready,"same-ID cold warmup before dispatch")
	mr.warm_success=false;mr.desktop_runtime.live=false;warm=await Adapter.runtime_select_or_warm(mr,GENERAL);_check(not warm.ok and mr.warm_calls==2,"failed warmup no readiness claim")
	warm=await Adapter.runtime_select_or_warm(mr,CODER);_check(warm.ok and mr.warm_calls==2,"different-ID registry selection no redundant warmup")
	print("CODE_CHAT_ADAPTER_SMOKE ","PASS" if failures==0 else "FAIL"," cases=",tests," failures=",failures," actual_model_calls=0 actual_tool_calls=0 actual_chat_history_mutation=0")
	quit(0 if failures==0 else 1)
