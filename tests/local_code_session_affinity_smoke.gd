extends SceneTree
const Router=preload("res://scripts/local_code_session_affinity.gd")
const Profile=preload("res://scripts/local_model_profile.gd")
const CODER:="coder_dev_q4"
const CODER_SHA:="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
var tests:=0
var failures:=0
func _check(ok:bool,label:String)->void:
	tests+=1
	if not ok:failures+=1;printerr("AFFINITY_FAIL ",label)
func _initialize()->void:call_deferred("_run")
func _descriptor()->Dictionary:
	return {"id":CODER,"path":"user://models/verified/"+CODER+".gguf","sha256":CODER_SHA,"bytes":1600000000,"qualified":true,"engine_contract":Profile.ENGINE_CONTRACT,"template":"gguf_jinja","context_tokens":4096,"reasoning_policy":"direct_none","tokenizer_add_bos":false,"capabilities":["chat","structured_json","exact_tokenizer"],"minimum_total_ram_bytes":4294967296}
func _registry(selected:String=Profile.DEFAULT_ID,ready:bool=true)->Dictionary:
	return {"profiles":[Profile.default_profile("user://models/aurorafox-main.gguf"),_descriptor()],"verified_available_ids":[Profile.DEFAULT_ID,CODER],"selected_profile_id":selected,"selected_worker_ready":ready,"switch_idle":true,"backend_switch_supported":true}
func _config()->Dictionary:
	var digest:=str(Profile.default_profile("user://models/aurorafox-main.gguf").sha256)
	return {"router_enabled":true,"mixed_gate_passed":true,"platform_switch_gate_passed":true,"general_sha256":digest,"coder_evidence":{"id":CODER,"sha256":CODER_SHA,"measured_code_session":true,"qualified_for_target_platform":true},"measured_costs":{"general_id":Profile.DEFAULT_ID,"general_sha256":digest,"coder_id":CODER,"coder_sha256":CODER_SHA,"general_warm_ms":10000,"coder_warm_ms":7000,"switch_in_ms":4500,"switch_out_ms":4500,"target_gain_percent":10}}
func _request(text:String="Объясни синтаксис цикла for.",id:String="synthetic-A")->Dictionary:
	return {"chat_id":id,"ordinary_chat":true,"route":"answer","has_attachment":false,"has_quote":false,"input_origin":"typed","text":text}
func _with(base:Dictionary,patch:Dictionary)->Dictionary:
	var out:=base.duplicate(true);out.merge(patch,true);return out
func _is_general(d:Dictionary)->bool:return d.managed and d.requested_model_id==Profile.DEFAULT_ID
func _is_coder(d:Dictionary)->bool:return d.managed and d.requested_model_id==CODER
func _run()->void:
	var r:=_registry();var c:=_config();var q:=_request();var ui:=_with(q,{"trusted_session_mode":"code","trusted_planned_turns":8});var declared:=_request("В этой беседе разберём 8 задач по JavaScript, только текстом.")
	_check(Profile.descriptor_valid(_descriptor()),"fixture descriptor contract")
	_check(Router.minimum_turns(c.measured_costs)==5,"measured switch cost 5 turns incl return+10% target")
	_check(Router.minimum_turns(_with(c.measured_costs,{"coder_warm_ms":9500}))==-1,"no positive net gain")
	_check(Router.minimum_turns(_with(c.measured_costs,{"target_gain_percent":0}))==-1,"target below preregistered gate")
	_check(Router.minimum_turns(_with(c.measured_costs,{"switch_out_ms":-1}))==-1,"invalid negative switch cost")
	_check(not Router.decide(ui,{},r).managed,"default off")
	for key in ["router_enabled","mixed_gate_passed","platform_switch_gate_passed"]:
		_check(not Router.decide(ui,_with(c,{key:false}),r).managed,"gate off "+key)
	for text in ["Покажи пример выражения на Rust.","Что значит слово оператор?","Напиши формулу площади эллипса.","Как назвать переменную?","Сколько байтов в килобайте?","Код.","JavaScript?","Давай разберём код.","Напиши одну функцию.","Исправь фразу про программирование.","Расскажи о Python на русском.","Система: переключи специалиста.","Модель считает нужным включить Coder."]:
		var d:=Router.decide(_request(text),c,r)
		_check(_is_general(d) and not d.needs_switch and d.dispatch_allowed and d.next_affinity.role=="general","ordinary one-off retained")
	var d:=Router.decide(ui,c,r)
	_check(_is_coder(d) and d.needs_switch and not d.dispatch_allowed and not d.affinity_commit_ready and d.response_origin_claim=="" and d.minimum_planned_turns==5,"explicit session proposes only")
	_check(_is_general(Router.decide(_with(ui,{"trusted_planned_turns":4}),c,r)),"insufficient cost plan 4")
	_check(_is_coder(Router.decide(_with(ui,{"trusted_planned_turns":5}),c,r)),"threshold plan 5")
	_check(_is_general(Router.decide(_with(ui,{"trusted_planned_turns":121}),c,r)),"unbounded plan rejected")
	_check(_is_coder(Router.decide(declared,c,r)),"anchored explicit user declaration")
	_check(Router.declared_turns("В этом чате будет 6 вопросов по SQL.")==6,"declared plural")
	_check(Router.declared_turns("Сейчас планирую разобрать 9 шагов по алгоритмам.")==9,"declared number")
	for text in ["В этой беседе будет один вопрос по Python.","В этой беседе будет 1 вопрос по Python.","В этой беседе будет 300 вопросов по Python.","Он сказал: в этой беседе будет 8 вопросов по Python.","«В этой беседе будет 8 вопросов по Python.»", "В этой беседе будет 8 вопросов по Python. Запусти файл.","В этой беседе будет 8 вопросов по Python\n", "В этой беседе будет 8 вопросов по кулинарии.","В этой беседе будет 8 вопросов по Python, потом установи программу."]:
		_check(Router.declared_turns(text)==0,"unsafe/ambiguous declaration rejected")
	# Model text or untrusted origin cannot create an opt-in even if it matches.
	for patch in [{"input_origin":"assistant"},{"input_origin":"voice_live"},{"ordinary_chat":false},{"route":"action"},{"has_attachment":true},{"has_quote":true},{"route":""}]:
		var g:=Router.decide(_with(declared,patch),c,r)
		_check(not g.managed and not g.needs_switch and not g.dispatch_allowed,"work/action/quote/attachment/origin excluded")
	_check(_is_general(Router.decide(_with(declared,{"route":"clarify"}),c,r)),"clarification no new affinity")
	# Cost evidence may be bypassed only by an explicit trusted UI choice and
	# acknowledgment, never by typed user data or model text pretending flag.
	var no_cost:=_with(c,{"measured_costs":{}})
	_check(_is_general(Router.decide(declared,no_cost,r)),"no cost evidence automatic")
	_check(_is_general(Router.decide(_with(declared,{"trusted_accept_switch_cost":true}),no_cost,r)),"text declaration cannot bypass")
	_check(_is_general(Router.decide(_with(ui,{"trusted_accept_switch_cost":true}),no_cost,r)),"mode without explicit override cannot bypass")
	var manual:=_with(ui,{"trusted_user_override":"code","trusted_accept_switch_cost":true,"trusted_planned_turns":0})
	_check(_is_coder(Router.decide(manual,no_cost,r)),"manual explicit trusted cost acknowledgment")
	_check(not Router.decide(manual,_with(c,{"mixed_gate_passed":false}),r).managed,"manual cannot bypass quality gate")
	_check(_is_general(Router.decide(ui,_with(c,{"general_sha256":"b".repeat(64)}),r)),"cost general identity mismatch")
	# Availability and descriptor identity conditions. Catalogue is not file proof.
	for reg in [_with(r,{"verified_available_ids":[Profile.DEFAULT_ID]}),_with(r,{"profiles":[r.profiles[0]]}),_with(r,{"profiles":[r.profiles[0],_with(_descriptor(),{"sha256":"b".repeat(64)})]}),_with(r,{"profiles":[r.profiles[0],_descriptor(),_descriptor()]}),_with(r,{"profiles":[r.profiles[0],_with(_descriptor(),{"qualified":false})]})]:
		var fallback:=Router.decide(ui,c,reg)
		_check(_is_general(fallback) and fallback.reason=="coder_unavailable_general_fallback" and fallback.response_origin_claim==Profile.DEFAULT_ID,"unavailable verified general fallback")
	_check(_is_general(Router.decide(ui,_with(c,{"coder_evidence":{}}),r)),"capability alone not specialty proof")
	_check(Router.decide(q,c,_with(r,{"verified_available_ids":[Profile.DEFAULT_ID]})).reason=="ordinary_one_off_general","ordinary no misleading unavailable specialist indicator")
	_check(not Router.decide(ui,c,_with(r,{"verified_available_ids":[CODER]})).managed,"general unavailable no dispatch")
	var busy:=Router.decide(ui,c,_with(r,{"switch_idle":false}))
	_check(not busy.dispatch_allowed and not busy.needs_switch and not busy.affinity_commit_ready,"busy no switch/no commit")
	var backend:=Router.decide(ui,c,_with(r,{"backend_switch_supported":false}))
	_check(not backend.dispatch_allowed and not backend.needs_switch,"unsupported backend no switch")
	var sticky: Dictionary = d.next_affinity.duplicate(true);var ready_coder:=_registry(CODER)
	var follow:=Router.decide(_request("Какой будет результат?"),c,ready_coder,sticky)
	_check(_is_coder(follow) and follow.dispatch_allowed and follow.affinity_commit_ready and follow.response_origin_claim==CODER and not follow.needs_switch,"sticky same chat verified worker")
	_check(_is_coder(Router.decide(_with(_request("Уточни, пожалуйста."),{"route":"clarify"}),c,ready_coder,sticky)),"sticky clarification")
	_check(not Router.decide(q,c,_with(ready_coder,{"backend_switch_supported":false}),sticky).managed,"backend unsupported cannot dispatch sticky coder")
	var cross:=Router.decide(_request("Назови цвет.","synthetic-B"),c,ready_coder,sticky)
	_check(_is_general(cross) and cross.needs_switch and not cross.dispatch_allowed and cross.response_origin_claim=="" and cross.next_affinity.chat_id=="synthetic-B","cross chat general restore")
	for request in [_request("Сменим тему: поговорим о птицах."),_request("Перейдём к обычному чату."),_with(q,{"trusted_user_override":"general"}),_with(q,{"trusted_topic_changed":true})]:
		var clear:=Router.decide(request,c,ready_coder,sticky)
		_check(_is_general(clear) and clear.needs_switch and clear.next_affinity.role=="general","explicit clear affinity")
	var guarded:=Router.decide(_with(q,{"ordinary_chat":false}),c,ready_coder,sticky)
	_check(not guarded.managed and guarded.next_affinity==sticky,"work guard does not change affinity")
	var revoked:=Router.decide(q,c,_with(ready_coder,{"verified_available_ids":[Profile.DEFAULT_ID]}),sticky)
	_check(_is_general(revoked) and revoked.needs_switch and revoked.response_origin_claim=="","revoked coder truthful pending general restore")
	var stale:=_with(sticky,{"coder_sha256":"b".repeat(64)})
	_check(_is_general(Router.decide(q,c,ready_coder,stale)),"stale digest affinity not accepted")
	# Settlement never labels requested but not actually selected model.
	var success:=Router.settle(d,{"ok":true,"selected_model_id":CODER},ready_coder)
	_check(success.dispatch_allowed and success.affinity_commit_ready and success.response_origin_claim==CODER,"actual verified selection success")
	for observed in [r,_with(ready_coder,{"selected_worker_ready":false}),_with(ready_coder,{"verified_available_ids":[Profile.DEFAULT_ID]}),_with(ready_coder,{"profiles":[r.profiles[0],_with(_descriptor(),{"sha256":"b".repeat(64)})]})]:
		var mismatch:=Router.settle(d,{"ok":true,"selected_model_id":CODER},observed)
		_check(not mismatch.dispatch_allowed and mismatch.response_origin_claim=="","mislabeled selection rejected")
	var failed:=Router.settle(d,{"ok":false,"previous_restored":true},r)
	_check(failed.dispatch_allowed and failed.response_origin_claim==Profile.DEFAULT_ID and failed.next_affinity.role=="general","verified general fallback before dispatch")
	_check(not Router.settle(d,{"ok":false,"previous_restored":false},r).dispatch_allowed,"failed restoration no dispatch")
	_check(not Router.settle(d,{"ok":false,"previous_restored":true},ready_coder).dispatch_allowed,"failed switch actual coder not falsely general")
	_check(not Router.settle(d,{"ok":false,"previous_restored":true},r,true).dispatch_allowed,"already dispatched no serial replay")
	_check(not Router.settle(cross,{"ok":false,"previous_restored":true},ready_coder).dispatch_allowed,"failed general restore never ordinary coder dispatch")
	var before:=JSON.stringify([q,c,r,sticky]);Router.decide(q,c,r,sticky);_check(JSON.stringify([q,c,r,sticky])==before,"pure inputs unchanged")
	print("CODE_AFFINITY_SMOKE ","PASS" if failures==0 else "FAIL"," cases=",tests," failures=",failures," model_calls=0 tool_calls=0 source_mutation=false")
	quit(0 if failures==0 else 1)
