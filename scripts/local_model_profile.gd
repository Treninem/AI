# Local model descriptor contract. Alternate records must be qualified in a
# reviewed application catalogue; a user file or directory listing is not
# proof of compatibility. No model is downloaded or selected automatically.
extends RefCounted
const DEFAULT_ID := "bundled_default"
const QUALIFIED_ALTERNATES: Array[Dictionary] = []
const ENGINE_CONTRACT := "llama_cpp_openai_jinja_v1"
const RUNTIME_CONTEXT := 4096

static func default_profile(path: String) -> Dictionary:
	return {"id":DEFAULT_ID,"path":path,"sha256":AuroraBundledCoreModel.EXPECTED_SHA256,"bytes":AuroraBundledCoreModel.EXPECTED_BYTES,"engine_contract":ENGINE_CONTRACT,"template":"gguf_jinja","context_tokens":RUNTIME_CONTEXT,"reasoning_policy":"direct_none","tokenizer_add_bos":false,"qualified":true,"bundled":true,"capabilities":["chat","structured_json","exact_tokenizer"],"minimum_total_ram_bytes":0}

static func descriptor_valid(profile: Dictionary) -> bool:
	var id := str(profile.get("id",""))
	var pattern := RegEx.new()
	if pattern.compile("^[a-z0-9][a-z0-9_-]{0,63}$")!=OK or pattern.search(id)==null or id==DEFAULT_ID: return false
	if str(profile.get("path",""))!="user://models/verified/"+id+".gguf": return false
	var digest := str(profile.get("sha256",""))
	if pattern.compile("^[0-9a-f]{64}$")!=OK or pattern.search(digest)==null: return false
	if not profile.get("bytes") is int or int(profile.bytes)<1024*1024: return false
	# The current transport is qualified at a 4096-token runtime window.
	# Different limits/templates require a distinct verified adapter.
	return profile.get("capabilities") is Array and "chat" in profile.capabilities and "structured_json" in profile.capabilities and "exact_tokenizer" in profile.capabilities and profile.get("minimum_total_ram_bytes") is int and int(profile.minimum_total_ram_bytes)>0 and profile.get("qualified",false)==true and profile.get("engine_contract","")==ENGINE_CONTRACT and profile.get("template","")=="gguf_jinja" and profile.get("context_tokens",0)==RUNTIME_CONTEXT and profile.get("reasoning_policy","") in ["direct_none","omit"] and profile.get("tokenizer_add_bos") is bool

static func verify_alternate(profile: Dictionary) -> bool:
	if not descriptor_valid(profile): return false
	var path: String=profile.path
	var f:=FileAccess.open(path,FileAccess.READ)
	if f==null:return false
	var good:=f.get_length()==int(profile.bytes) and f.get_buffer(4).get_string_from_ascii()=="GGUF"
	f.close()
	return good and FileAccess.get_sha256(path).to_lower()==str(profile.sha256)
