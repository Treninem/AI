# DEV orchestration boundary for an ordinary composer; not connected to main.
# Runtime callbacks are trusted application methods, not model/user tools.
# No model or chat history is written by this adapter; caller commits one
# assistant message to the captured chat only after an accepted result.
extends RefCounted
const Router=preload("res://scripts/local_code_session_affinity.gd")
const Intent=preload("res://scripts/chat_execution_intent.gd")
const Profile=preload("res://scripts/local_model_profile.gd")
const GENERAL:=Profile.DEFAULT_ID
const MAX_TICKETS:=512
var _busy:=false
var _seen:Dictionary={}
var _affinities:Dictionary={}
var _managed_specialist_id:=""

func is_busy()->bool:return _busy
func affinity_for(chat_id:String)->Dictionary:return _affinities.get(chat_id,{}).duplicate(true)

static func runtime_snapshot(runtime:Object,trusted_verified_ids:Array)->Dictionary:
	# Catalogue IDs alone never grant specialty permission. The caller must
	# obtain trusted file/hash/resource validation externally, invalidated on
	# registry/file change. Do not repeatedly hash gigabyte files per answer.
	if runtime==null or not runtime.has_method("available_model_profiles") or not runtime.has_method("_desktop_profile_switch_supported"):return {}
	var desktop:Variant=runtime.get("desktop_runtime")
	if not desktop is Object or not desktop.has_method("model_switch_idle") or not desktop.has_method("selected_worker_live"):return {}
	var profiles:Variant=runtime.call("available_model_profiles")
	if not profiles is Array:return {}
	var current:=str(runtime.get("selected_profile_id"));var path:=str(runtime.get("model_path"));var absolute:=ProjectSettings.globalize_path(path) if path.begins_with("user://") or path.begins_with("res://") else path
	var idle: bool=bool(desktop.call("model_switch_idle")) and not bool(runtime.get("_model_switch_in_progress"))
	var ready: bool=idle and not path.is_empty() and bool(desktop.call("selected_worker_live",absolute))
	return {"profiles":profiles.duplicate(true),"verified_available_ids":trusted_verified_ids.duplicate(),"selected_profile_id":current,"selected_worker_ready":ready,"switch_idle":idle,"backend_switch_supported":bool(runtime.call("_desktop_profile_switch_supported"))}

static func runtime_select_or_warm(runtime:Object,id:String)->Dictionary:
	# This wrapper is for the qualified desktop registry only. It never uses
	# native chatLocal or any external provider. Same-ID cold selection must
	# warm readiness without a synthetic prompt, not pretend unchanged=ready.
	if runtime==null or not runtime.has_method("select_local_profile") or not runtime.has_method("warmup_selected"):
		return {"ok":false,"error":"model_registry_adapter_unavailable"}
	var selected:Variant=await runtime.call("select_local_profile",id)
	if not selected is Dictionary:return {"ok":false,"error":"selection_contract_invalid"}
	if selected.get("ok",false)==true and selected.get("unchanged",false)==true:
		var warmed:Variant=await runtime.call("warmup_selected")
		if not warmed is Dictionary or warmed.get("ok",false)!=true:return {"ok":false,"selected_model_id":str(runtime.get("selected_profile_id")),"previous_restored":false,"error":"same_profile_warmup_failed"}
		return {"ok":true,"selected_model_id":str(runtime.get("selected_profile_id")),"unchanged":true}
	return selected

func _result(envelope:Dictionary,reason:String,handled:bool=true)->Dictionary:
	return {"handled":handled,"delegate_existing":not handled,"dispatched":false,"chat_id":str(envelope.get("chat_id","")),"user_message_id":str(envelope.get("user_message_id","")),"reason":reason,"response_origin_claim":"","no_replay":true}

func _unmanaged(envelope:Dictionary,reason:String,model_free:bool=false)->Dictionary:
	if not model_free and not _managed_specialist_id.is_empty():
		var out:=_result(envelope,"managed_specialist_requires_general_restore_before_unmanaged_scope")
		out["requires_general_restore"]=true;return out
	return _result(envelope,reason,false)

func _config_enabled(config:Dictionary)->bool:
	return config.get("router_enabled",false)==true and config.get("mixed_gate_passed",false)==true and config.get("platform_switch_gate_passed",false)==true

func _snapshot(callback:Callable)->Dictionary:
	if not callback.is_valid():return {}
	var value:Variant=callback.call();return value.duplicate(true) if value is Dictionary else {}

func _identity(snapshot:Dictionary,id:String)->bool:
	var ids:Variant=snapshot.get("verified_available_ids",[])
	return not id.is_empty() and ids is Array and id in ids and snapshot.get("selected_profile_id","")==id and snapshot.get("selected_worker_ready",false)==true and snapshot.get("switch_idle",false)==true and snapshot.get("backend_switch_supported",false)==true

func _capture_actual_scope(snapshot:Dictionary)->void:
	var actual:=str(snapshot.get("selected_profile_id",""))
	if not actual.is_empty() and actual!=GENERAL:_managed_specialist_id=actual
	elif actual==GENERAL and _identity(snapshot,GENERAL):_managed_specialist_id=""

func _still_valid(envelope:Dictionary,valid:Callable,cancel:Callable)->bool:
	return valid.is_valid() and cancel.is_valid() and not bool(cancel.call()) and bool(valid.call(envelope.duplicate(true)))

func _clear_busy(result:Dictionary)->Dictionary:
	_busy=false;return result

func _remember(chat_id:String,state:Dictionary)->void:
	if state.get("role","")=="code" and state.get("chat_id","")==chat_id:_affinities[chat_id]=state.duplicate(true)
	else:_affinities.erase(chat_id)

# Cancelled during successful pre-dispatch selection: restore the verified
# route that existed before selection. If runtime already restored it, no
# second switch. One restoration attempt only; never send a prompt here.
func _restore_prior(previous:String,snapshot:Callable,select:Callable)->bool:
	var now:=_snapshot(snapshot)
	if _identity(now,previous):
		_managed_specialist_id="" if previous==GENERAL else previous
		return true
	var ids:Variant=now.get("verified_available_ids",[])
	if previous.is_empty() or not ids is Array or not previous in ids or now.get("switch_idle",false)!=true or now.get("backend_switch_supported",false)!=true or not select.is_valid():return false
	var restored:Variant=await select.call(previous)
	if not restored is Dictionary or restored.get("ok",false)!=true or str(restored.get("selected_model_id",""))!=previous or not _identity(_snapshot(snapshot),previous):return false
	_managed_specialist_id="" if previous==GENERAL else previous
	return true

# Explicit host lifecycle gate before leaving an opted-in Code chat for Work,
# attachments/actions or another unmanaged scope. It never submits that
# request; restore general first, then existing product path may continue.
func leave_managed_scope(snapshot:Callable,select:Callable,clear_chat_id:String="")->Dictionary:
	if _busy:return {"ok":false,"reason":"switch_or_request_busy","dispatched":false}
	if not clear_chat_id.is_empty():_affinities.erase(clear_chat_id)
	if _managed_specialist_id.is_empty():return {"ok":true,"unchanged":true,"dispatched":false}
	_busy=true
	var restored:=await _restore_prior(GENERAL,snapshot,select)
	_busy=false
	return {"ok":restored,"reason":"general_restored" if restored else "general_restore_unverified_block_unmanaged_dispatch","dispatched":false}

# Hook only at ordinary composer's model branch, after local deterministic
# handling and existing Work/action guards. Captured envelope must come from
# actual submitted user message, not generated model text. valid callback
# checks same active chat AND exact existing user message/task/history token.
# dispatch callback takes the original immutable envelope and expected actual
# profile id, invokes existing AgentCore exactly once and returns a dictionary
# with result + runtime-proven observed_profile_id (not requested label).
func run_once(envelope:Dictionary,config:Dictionary,snapshot:Callable,select:Callable,dispatch:Callable,valid:Callable,cancel:Callable)->Dictionary:
	var frozen:=envelope.duplicate(true)
	if _busy:return _result(frozen,"switch_or_request_busy")
	if not str(frozen.get("local_origin","")).is_empty():return _unmanaged(frozen,"deterministic_local_reply_unchanged",true)
	if not _config_enabled(config):return _unmanaged(frozen,"adapter_disabled")
	var chat_id:=str(frozen.get("chat_id",""));var user_id:=str(frozen.get("user_message_id",""));var task:=str(frozen.get("task",""));var text:=str(frozen.get("text",""))
	if chat_id.is_empty() or user_id.is_empty() or task.is_empty() or text.is_empty():return _result(frozen,"missing_captured_chat_message_or_task")
	var names:Variant=frozen.get("registered_tool_names",[])
	if not names is Array:return _result(frozen,"invalid_real_registry_names")
	# Classification is pure and only verifies ordinary routing, never permits
	# an action; attachment/quote/work guard is independently mandatory.
	var actual_route:=Intent.classify(text,names)
	if actual_route!=str(frozen.get("route","")) or actual_route not in [Intent.ANSWER,Intent.CLARIFY] or frozen.get("ordinary_chat",false)!=true or frozen.get("input_origin","")!="typed" or frozen.get("has_attachment",true)!=false or frozen.get("has_quote",true)!=false:
		return _unmanaged(frozen,"existing_work_action_or_nonordinary_path")
	if not snapshot.is_valid() or not select.is_valid() or not dispatch.is_valid() or not _still_valid(frozen,valid,cancel):return _result(frozen,"cancelled_or_stale_before_selection")
	var key:=JSON.stringify([chat_id,user_id])
	if _seen.has(key):return _result(frozen,"duplicate_ticket_no_replay")
	if _seen.size()>=MAX_TICKETS:return _result(frozen,"ticket_guard_capacity_fail_closed")
	_busy=true;_seen[key]="reserved"
	var before:=_snapshot(snapshot);var previous:=str(before.get("selected_profile_id",""))
	var proposal:=Router.decide(frozen,config,before,affinity_for(chat_id))
	if proposal.get("managed",false)!=true:
		_seen.erase(key);return _clear_busy(_unmanaged(frozen,str(proposal.get("reason","unmanaged"))))
	var selected:Dictionary={}
	if proposal.get("needs_switch",false)==true:
		var want:=str(proposal.get("requested_model_id",""))
		if not _still_valid(frozen,valid,cancel):return _clear_busy(_result(frozen,"cancelled_or_stale_before_switch"))
		var actual:Variant=await select.call(want)
		selected=actual if actual is Dictionary else {"ok":false,"error":"selection_contract_invalid"}
		var after:=_snapshot(snapshot)
		if not _still_valid(frozen,valid,cancel):
			var stopped:=_result(frozen,"cancelled_or_stale_during_switch")
			# If selection failed, runtime owns its restoration attempt. Never
			# launch another unknown retry; only verify that known route now.
			if selected.get("ok",false)==true:stopped["previous_restored"]=await _restore_prior(previous,snapshot,select)
			else:stopped["previous_restored"]=_identity(after,previous)
			if not stopped.previous_restored and str(after.get("selected_profile_id",""))!=GENERAL:_managed_specialist_id=str(after.get("selected_profile_id",""))
			return _clear_busy(stopped)
		proposal=Router.settle(proposal,selected,after,false)
	if proposal.get("dispatch_allowed",false)!=true:
		var blocked:=_result(frozen,str(proposal.get("reason","dispatch_not_verified")))
		var current:=str(_snapshot(snapshot).get("selected_profile_id",""))
		if not current.is_empty() and current!=GENERAL:_managed_specialist_id=current
		return _clear_busy(blocked)
	var expected:=str(proposal.get("response_origin_claim",""))
	if not _still_valid(frozen,valid,cancel) or not _identity(_snapshot(snapshot),expected):
		var stale:=_result(frozen,"cancelled_stale_or_identity_changed_before_dispatch")
		if selected.get("ok",false)==true:stale["previous_restored"]=await _restore_prior(previous,snapshot,select)
		return _clear_busy(stale)
	# The selection is now verified. Commit only this chat's affinity and mark
	# ticket dispatched BEFORE await; no error/cancel can cause another call.
	if proposal.get("affinity_commit_ready",false)==true:_remember(chat_id,proposal.get("next_affinity",{}))
	_managed_specialist_id="" if expected==GENERAL else expected
	_seen[key]="dispatched"
	var response:Variant=await dispatch.call(frozen.duplicate(true),expected)
	var finished:=_result(frozen,"dispatched_once")
	finished["dispatched"]=true
	if not _still_valid(frozen,valid,cancel):
		_capture_actual_scope(_snapshot(snapshot))
		finished["reason"]="cancelled_or_stale_after_dispatch_no_replay";return _clear_busy(finished)
	if not response is Dictionary:finished["reason"]="dispatch_contract_invalid_no_replay";return _clear_busy(finished)
	var final_snapshot:=_snapshot(snapshot)
	_capture_actual_scope(final_snapshot)
	if response.get("observed_profile_id","")!=expected or not _identity(final_snapshot,expected):
		finished["reason"]="response_model_identity_unverified_no_replay";return _clear_busy(finished)
	# Do not overwrite any core metadata. Add a separate routing annotation
	# only with confirmed model identity; caller owns final history append.
	finished["dispatch_result"]=response.duplicate(true)
	finished["routing_metadata"]={"attempted_local_model_profile_id":expected,"routing_reason":str(proposal.get("reason","")),"request_dispatched_once":true,"fallback_before_dispatch":str(proposal.get("reason",""))=="selection_failed_verified_general_before_first_dispatch"}
	if response.get("ok",false)!=true:
		finished["reason"]="dispatch_failed_no_replay"
		return _clear_busy(finished)
	# If existing composer metadata contains an actual active-model filename,
	# it cannot contradict the selected profile path. Do not overwrite it.
	var metadata:Variant=response.get("metadata",{})
	if metadata is Dictionary and metadata.has("active_model"):
		var actual_path:=""
		for profile in final_snapshot.get("profiles",[]):
			if profile is Dictionary and profile.get("id","")==expected:actual_path=str(profile.get("path",""));break
		if actual_path.is_empty() or str(metadata.get("active_model",""))!=actual_path.get_file():
			finished.erase("dispatch_result");finished["reason"]="response_model_filename_conflict_no_replay";return _clear_busy(finished)
	finished["response_origin_claim"]=expected
	finished.routing_metadata["confirmed_local_model_profile_id"]=expected
	return _clear_busy(finished)
