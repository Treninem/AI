# Pure, opt-in routing proposal. No model selection, inference, tool call, file
# read, permission grant or stored chat write. Caller supplies trusted facts.
# Registry catalogue compatibility alone is NOT verified specialty evidence.
extends RefCounted
const Profile=preload("res://scripts/local_model_profile.gd")
const GENERAL:=Profile.DEFAULT_ID
const MIN_SESSION_TURNS:=2
const MAX_DECLARED_TURNS:=120

static func _base_state(chat_id: String)->Dictionary:
	return {"chat_id":chat_id,"role":"general"}

static func _disabled(chat_id:String,reason:String)->Dictionary:
	return {"managed":false,"dispatch_allowed":false,"needs_switch":false,"requested_model_id":"","response_origin_claim":"","reason":reason,"next_affinity":_base_state(chat_id),"affinity_commit_ready":false,"no_request_replay":true}

static func _trusted_positive(config:Dictionary,key:String)->bool:
	return config.get(key,false)==true

static func _match(q:String,pattern:String)->RegExMatch:
	var rx:=RegEx.new()
	if rx.compile(pattern)!=OK:return null
	return rx.search(q)

# Narrow explicit current user declaration. A topic mention, one-off code
# request, quoted instruction, action, or model suggestion never authorizes
# role activation. Number of future turns stated by user is not a prediction.
static func declared_turns(text:String)->int:
	if text.length()>240 or text.contains("\n") or text.contains("\r") or text.contains("«") or text.contains("»") or text.contains("\"") or text.contains("`") or text.contains("[") or text.contains("]"):return 0
	var q:=text.strip_edges().to_lower()
	var m:=_match(q,"^(?:в этой беседе|в этом чате|сейчас)\\s+(?:будет|будут|разберём|разберем|планирую разобрать)\\s+([0-9]{1,3})\\s+(?:вопрос(?:а|ов)?|задач(?:и)?|шаг(?:а|ов)?)\\s+(?:по|про)\\s+(?:python|javascript|sql|gdscript|программированию|коду|алгоритмам)(?:\\s*,\\s*только текст(?:ом)?)?[.!]?$" )
	if m==null:return 0
	var n:=int(m.get_string(1))
	return n if n>=MIN_SESSION_TURNS and n<=MAX_DECLARED_TURNS else 0

static func _explicit_general(text:String)->bool:
	var q:=text.strip_edges().to_lower()
	return _match(q,"^(?:/general$|(?:сменим|меняем) тему(?:[.!:]|$)|(?:перейдём|перейдем) к обычному чату(?:[.!]|$)|(?:закончим|закончили) с программированием(?:[.!]|$)|теперь другой вопрос(?:[.!:]|$))")!=null

# Break-even must include switch IN and back OUT and target net session gain.
# Integer milliseconds from separately measured, pinned role profiles only.
# An unknown/cold-only or nonpositive saving never triggers automatic routing.
static func minimum_turns(costs:Dictionary)->int:
	for k in ["general_warm_ms","coder_warm_ms","switch_in_ms","switch_out_ms","target_gain_percent"]:
		if not costs.get(k) is int or int(costs.get(k))>1000000000:return -1
	var base:=int(costs.general_warm_ms);var specialist:=int(costs.coder_warm_ms)
	var overhead:=int(costs.switch_in_ms)+int(costs.switch_out_ms);var target:=int(costs.target_gain_percent)
	if base<=0 or specialist<=0 or int(costs.switch_in_ms)<0 or int(costs.switch_out_ms)<0 or target<10 or target>90:return -1
	var gain_per_turn_100:=100*(base-specialist)-target*base
	if gain_per_turn_100<=0:return -1
	var n:=int(ceil(float(overhead)*100.0/float(gain_per_turn_100)))
	return maxi(MIN_SESSION_TURNS,n) if n<=MAX_DECLARED_TURNS else -1

# Qualification is a reviewed independent role record (id+SHA and platform
# trial gates). The verified_available_ids list must come from the runtime
# adapter after actual file/identity/resource/backend checks, NOT a directory
# listing or the catalogue's available_model_profiles() name alone.
static func _qualified_coder(config:Dictionary,registry:Dictionary)->Dictionary:
	var evidence:Variant=config.get("coder_evidence",{})
	if not evidence is Dictionary or evidence.get("measured_code_session",false)!=true or evidence.get("qualified_for_target_platform",false)!=true:return {}
	var id:=str(evidence.get("id",""));var sha:=str(evidence.get("sha256",""))
	if id.is_empty() or id==GENERAL:return {}
	var profiles:Variant=registry.get("profiles",[]);var verified:Variant=registry.get("verified_available_ids",[])
	if not profiles is Array or not verified is Array or not id in verified:return {}
	var found:Dictionary={}
	for row in profiles:
		if not row is Dictionary or str(row.get("id",""))!=id:continue
		if not found.is_empty() or not Profile.descriptor_valid(row) or str(row.get("sha256",""))!=sha:return {}
		found=row.duplicate(true)
	return found

static func _general_digest(registry:Dictionary)->String:
	var profiles:Variant=registry.get("profiles",[]);var verified:Variant=registry.get("verified_available_ids",[])
	if not profiles is Array or not verified is Array or not GENERAL in verified:return ""
	var found:=0;var digest:=""
	for row in profiles:
		if row is Dictionary and row.get("id","")==GENERAL:
			found+=1
			if row.get("qualified",false)!=true or row.get("bundled",false)!=true:return ""
			digest=str(row.get("sha256",""))
	if found!=1 or _match(digest,"^[0-9a-f]{64}$")==null:return ""
	return digest

static func _general_ready(registry:Dictionary)->bool:return not _general_digest(registry).is_empty()

static func _proposal(chat_id:String,desired:String,reason:String,state:Dictionary,registry:Dictionary,min_turns:int=-1)->Dictionary:
	var current:=str(registry.get("selected_profile_id",""))
	var ready: bool =registry.get("selected_worker_ready",false)==true
	var idle: bool =registry.get("switch_idle",false)==true
	var eligible: bool =registry.get("backend_switch_supported",false)==true
	var switch_needed: bool =current!=desired or not ready
	var can_dispatch: bool =not switch_needed and idle
	return {"managed":true,"dispatch_allowed":can_dispatch,"needs_switch":switch_needed and idle and eligible,"requested_model_id":desired,"response_origin_claim":current if can_dispatch else "","reason":reason,"next_affinity":state.duplicate(true),"affinity_commit_ready":can_dispatch,"minimum_planned_turns":min_turns,"no_request_replay":true,"blocked_busy_or_backend":switch_needed and (not idle or not eligible)}

static func decide(request:Dictionary, config:Dictionary, registry:Dictionary, prior:Dictionary={}) -> Dictionary:
	var chat_id:=str(request.get("chat_id",""));var clean:=_base_state(chat_id)
	if chat_id.is_empty():return _disabled(chat_id,"missing_chat_identity")
	# No default activation, even when a model file is installed or user typed
	# code. These are trusted reviewed configuration gates, not prompt fields.
	if not _trusted_positive(config,"router_enabled") or not _trusted_positive(config,"mixed_gate_passed") or not _trusted_positive(config,"platform_switch_gate_passed"):
		return _disabled(chat_id,"router_disabled_or_unqualified")
	var user_typed: bool =request.get("input_origin","")=="typed"
	var no_payload: bool =request.get("has_attachment",true)==false and request.get("has_quote",true)==false
	var text:=str(request.get("text",""));var override:=str(request.get("trusted_user_override",""))
	var clear: bool =override=="general" or request.get("trusted_topic_changed",false)==true or (user_typed and no_payload and _explicit_general(text))
	# Work, action, attachment, quoted, voice and untrusted origin paths never
	# invoke or authorize this ordinary-chat role selector. Preserve existing
	# sticky state only for exact same chat and no explicit cancellation.
	if request.get("ordinary_chat",false)!=true or request.get("route","") not in ["answer","clarify"] or not no_payload or not user_typed:
		var guarded:=_disabled(chat_id,"outside_trusted_ordinary_chat")
		if not clear and prior.get("chat_id","")==chat_id:guarded.next_affinity=prior.duplicate(true)
		if clear:guarded.affinity_commit_ready=true
		return guarded
	if not _general_ready(registry):return _disabled(chat_id,"general_profile_unavailable")
	if registry.get("backend_switch_supported",false)!=true:return _disabled(chat_id,"backend_switch_unavailable")
	if clear:return _proposal(chat_id,GENERAL,"explicit_general_or_topic_change",clean,registry)
	var declared:=declared_turns(text)
	var ui_code: bool =request.get("trusted_session_mode","")=="code" or override=="code"
	var coder:=_qualified_coder(config,registry)
	var prior_code: bool=prior.get("chat_id","")==chat_id and prior.get("role","")=="code"
	var sticky: bool =prior_code and prior.get("coder_id","")==str(coder.get("id","")) and prior.get("coder_sha256","")==str(coder.get("sha256","")) and not coder.is_empty()
	if coder.is_empty():
		var unavailable_reason:="coder_unavailable_general_fallback" if ui_code or declared>0 or prior_code else "ordinary_one_off_general"
		return _proposal(chat_id,GENERAL,unavailable_reason,clean,registry)
	# Clarification questions stay general unless already inside an explicitly
	# opted-in code session; they cannot create a new specialty affinity.
	if sticky:return _proposal(chat_id,str(coder.id),"existing_same_chat_code_affinity",prior,registry)
	if request.get("route","")!="answer":return _proposal(chat_id,GENERAL,"clarification_not_new_code_session",clean,registry)
	var ui_turns:=int(request.get("trusted_planned_turns",0)) if request.get("trusted_planned_turns",0) is int else 0
	var turns:=ui_turns if ui_code else declared
	if not ui_code and declared==0:return _proposal(chat_id,GENERAL,"ordinary_one_off_general",clean,registry)
	# Cost evidence binds measured pair to exact SHA, not a generic timing hint.
	var costs:Variant=config.get("measured_costs",{})
	var threshold:=-1
	if costs is Dictionary and costs.get("coder_id","")==coder.id and costs.get("coder_sha256","")==coder.sha256 and costs.get("general_id","")==GENERAL and costs.get("general_sha256","")==config.get("general_sha256","") and str(config.get("general_sha256",""))==_general_digest(registry):
		threshold=minimum_turns(costs)
	# Explicit UI/user choice may acknowledge a slower session by trusted
	# override; a declaration inside text never bypasses measured cost.
	var manual_cost_override: bool =ui_code and override=="code" and request.get("trusted_accept_switch_cost",false)==true
	if not manual_cost_override and (threshold<0 or turns<threshold or turns>MAX_DECLARED_TURNS):return _proposal(chat_id,GENERAL,"switch_cost_not_justified",clean,registry,threshold)
	var next:={"chat_id":chat_id,"role":"code","coder_id":str(coder.id),"coder_sha256":str(coder.sha256),"planned_turns":turns,"explicit_ui":ui_code}
	return _proposal(chat_id,str(coder.id),"explicit_code_session" if ui_code else "user_declared_multi_turn_code",next,registry,threshold)

# Called only before any composer dispatch. An actual runtime selection
# result and observed ready identity must agree. On failure, a verified
# restored GENERAL worker can serve the not-yet-started request exactly once;
# if any request started, no fallback/inference replay is ever permitted.
# The proposed affinity is not proof of actual model use.
static func settle(proposal:Dictionary,selection:Dictionary,observed:Dictionary,request_already_dispatched:bool=false)->Dictionary:
	var result:=proposal.duplicate(true)
	result["dispatch_allowed"]=false;result["response_origin_claim"]="";result["needs_switch"]=false;result["affinity_commit_ready"]=false
	if request_already_dispatched or proposal.get("managed",false)!=true or proposal.get("needs_switch",false)!=true:
		result["reason"]="no_replay_or_unmanaged_selection";return result
	var current:=str(observed.get("selected_profile_id",""));var ready: bool =observed.get("selected_worker_ready",false)==true
	if selection.get("ok",false)==true and str(selection.get("selected_model_id",""))==proposal.get("requested_model_id","") and current==proposal.get("requested_model_id","") and ready:
		var actual_verified:Variant=observed.get("verified_available_ids",[])
		if actual_verified is Array and current in actual_verified:
			var identity_ok:=_general_ready(observed) if current==GENERAL else false
			if current!=GENERAL:
				var affinity:Dictionary=proposal.get("next_affinity",{})
				var profiles:Variant=observed.get("profiles",[])
				var matching:=0
				if profiles is Array:
					for row in profiles:
						if row is Dictionary and row.get("id","")==current:
							if not Profile.descriptor_valid(row) or row.get("sha256","")!=affinity.get("coder_sha256",""):matching=-100;break
							matching+=1
				identity_ok=matching==1
			if identity_ok:
				result["dispatch_allowed"]=true;result["response_origin_claim"]=current;result["affinity_commit_ready"]=true;return result
	var chat_id:=str(result.get("next_affinity",{}).get("chat_id",""))
	result["next_affinity"]=_base_state(chat_id)
	if proposal.get("requested_model_id","")!=GENERAL and selection.get("ok",false)==false and selection.get("previous_restored",false)==true and current==GENERAL and ready and _general_ready(observed):
		result["requested_model_id"]=GENERAL;result["dispatch_allowed"]=true;result["response_origin_claim"]=GENERAL;result["affinity_commit_ready"]=true;result["reason"]="selection_failed_verified_general_before_first_dispatch"
	else:result["reason"]="selection_failed_no_verified_general_no_dispatch"
	return result
