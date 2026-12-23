extends SceneTree
const Profile=preload("res://scripts/local_model_profile.gd")
class FixtureDesktop extends DesktopLocalRuntime:
	var events:Array=[]
	var fail_path:=""
	var block_retire:=false
	func retire_for_model_switch()->Dictionary:
		events.append(["retire",active_model])
		if block_retire or not model_switch_idle(): return {"ok":false,"error":"blocked"}
		active_model="";return {"ok":true}
	func ensure_server(path:String)->Dictionary:
		events.append(["warm",path,_model_reasoning_policy,_model_tokenizer_add_bos])
		if not active_model.is_empty() and active_model!=path:return {"ok":false,"error":"dual model"}
		active_model=path
		return {"ok":path!=fail_path}
	func selected_worker_live(path:String)->bool:return active_model==path
	func stop(_force:=false)->void:active_model=""
class FixtureCore extends AuroraCoreRuntime:
	var catalogue:Array[Dictionary]=[]
	func _qualified_profiles()->Array[Dictionary]:return catalogue
	func _verify_selected_profile(profile:Dictionary)->bool:
		if profile.id==Profile.DEFAULT_ID:return true # fake default only
		return super._verify_selected_profile(profile)
	func _desktop_profile_switch_supported()->bool:return true
	func _profile_has_resources(_profile:Dictionary)->bool:return true
class GatedCore extends AuroraCoreRuntime:
	var catalogue:Array[Dictionary]=[]
	func _qualified_profiles()->Array[Dictionary]:return catalogue
class OwnedChildFixture extends DesktopLocalRuntime:
	var port_clear:=true
	func is_available()->bool:return true
	func _port_available_for_new_worker()->bool:return port_clear
func _initialize()->void:call_deferred("_run")
var failures:=0
func _check(ok:bool,label:String)->void:
	print("MODEL_REGISTRY_CASE ",label," ","PASS" if ok else "FAIL")
	if not ok:failures+=1
func _write(path:String,marker:int)->void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var f:=FileAccess.open(path,FileAccess.WRITE);f.store_string("GGUF");f.seek(1024*1024+64);f.store_8(marker);f.close()
func _descriptor(id:String,marker:int,policy:String)->Dictionary:
	var path:="user://models/verified/"+id+".gguf";_write(path,marker)
	return {"id":id,"path":path,"sha256":FileAccess.get_sha256(path),"bytes":1024*1024+65,"engine_contract":Profile.ENGINE_CONTRACT,"template":"gguf_jinja","context_tokens":4096,"reasoning_policy":policy,"tokenizer_add_bos":policy=="omit","qualified":true,"capabilities":["chat","structured_json","exact_tokenizer"],"minimum_total_ram_bytes":1}
func _run()->void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST")!="1":quit(2);return
	_write(AuroraCoreRuntime.DEFAULT_MODEL_PATH,1);_write("user://models/arbitrary.gguf",2)
	var a:=_descriptor("alpha",3,"omit");var b:=_descriptor("beta",4,"direct_none");var c:=_descriptor("gamma",5,"direct_none")
	var gated:=GatedCore.new();gated.catalogue=[a];root.add_child(gated)
	var denied_gate:=await gated.select_local_profile("alpha")
	_check(not gated._desktop_profile_switch_supported() and not denied_gate.ok and gated.selected_profile_id==Profile.DEFAULT_ID and gated.desktop_runtime.server_pid==0,"production_gate_off_even_with_reviewed_descriptor")
	gated.queue_free();await process_frame
	var malformed:=c.duplicate(true);malformed.id="../escape"
	var incompatible:=c.duplicate(true);incompatible.context_tokens=8192
	var wrong_hash:=c.duplicate(true);wrong_hash.sha256="0".repeat(64)
	var runtime:=FixtureCore.new();runtime.desktop_runtime.free();var desktop:=FixtureDesktop.new();runtime.desktop_runtime=desktop;runtime.catalogue=[a,b,c,malformed,incompatible];root.add_child(runtime)
	runtime.configure_model(AuroraCoreRuntime.DEFAULT_MODEL_PATH)
	_check(runtime.available_model_profiles().size()==4 and runtime._available_model_paths().is_empty(),"extensible_catalogue_no_directory_fallback")
	_check(not Profile.descriptor_valid(malformed) and not Profile.descriptor_valid(incompatible) and not Profile.verify_alternate(wrong_hash),"descriptor_path_context_hash_guard")
	var refused:=await runtime.select_local_profile("arbitrary");_check(not refused.ok and desktop.events.is_empty(),"unknown_model_never_started")
	var first:=await runtime.warmup_selected();_check(first.ok and desktop.active_model.ends_with("aurorafox-main.gguf"),"default_readiness")
	desktop._active_core_uses=1;var busy:=await runtime.select_local_profile("alpha");desktop._active_core_uses=0
	_check(not busy.ok and runtime.selected_profile_id==Profile.DEFAULT_ID,"busy_switch_refused")
	var selected:=await runtime.select_local_profile("alpha")
	_check(selected.ok and runtime.selected_profile_id=="alpha" and desktop.active_model.ends_with("alpha.gguf") and desktop._model_reasoning_policy=="omit" and desktop._model_tokenizer_add_bos,"verified_selection_and_transport")
	var last_before:=desktop.events.size();var warm:=await runtime.warmup_selected()
	_check(warm.ok and desktop.events.size()==last_before+1 and desktop.events.back()[1].ends_with("alpha.gguf"),"warmup_keeps_selected_model")
	desktop.fail_path=ProjectSettings.globalize_path(b.path);var failed:=await runtime.select_local_profile("beta")
	_check(not failed.ok and failed.previous_restored and runtime.selected_profile_id=="alpha" and desktop.active_model.ends_with("alpha.gguf") and desktop._model_reasoning_policy=="omit","failed_replacement_restores_known_previous")
	desktop.block_retire=true;var blocked:=await runtime.select_local_profile("gamma");desktop.block_retire=false
	_check(not blocked.ok and runtime.selected_profile_id=="alpha" and desktop.active_model.ends_with("alpha.gguf"),"blocked_retirement_cannot_launch_new_model")
	_write(c.path,6);var changed:=await runtime.select_local_profile("gamma")
	_check(not changed.ok and runtime.selected_profile_id=="alpha","same_size_changed_hash_refused")
	var fresh:=await runtime.select_local_profile(Profile.DEFAULT_ID)
	_check(fresh.ok and runtime.selected_profile_id==Profile.DEFAULT_ID and desktop._model_reasoning_policy=="direct_none" and not desktop._model_tokenizer_add_bos,"explicit_return_default")
	# Real short lived benign process, no model or external listener. Only
	# this test's captured child is owned; prove mismatch never kills it.
	if OS.get_name()=="Linux":
		var owned:=OwnedChildFixture.new();root.add_child(owned)
		var pid:=OS.create_process("/bin/sleep",PackedStringArray(["20"]),false)
		owned.server_pid=pid;owned._owned_process_start=owned._linux_process_start(pid);owned.active_model="old"
		var wrong:=await owned._ensure_server("new")
		_check(not wrong.ok and OS.is_process_running(pid) and owned.server_pid==pid,"different_path_never_overwrites_live_pid")
		var retired:=await owned.retire_for_model_switch()
		_check(retired.ok and not OS.is_process_running(pid) and owned.server_pid==0,"owned_child_exit_before_switch")
		var other:=OS.create_process("/bin/sleep",PackedStringArray(["20"]),false)
		owned.server_pid=other;owned._owned_process_start="not-its-start";owned.active_model="unknown"
		var deny:=await owned.retire_for_model_switch()
		_check(not deny.ok and OS.is_process_running(other),"wrong_identity_kept_alive")
		# Cleanup our own test child, not production logic.
		OS.kill(other);owned.server_pid=0;owned._owned_process_start="";owned.active_model=""
		owned.port_clear=false;var occupied:=await owned.retire_for_model_switch();_check(not occupied.ok,"occupied_port_refuses_switch")
		owned.queue_free()
	runtime.queue_free();await process_frame
	print("LOCAL_MODEL_REGISTRY_SWITCH ","PASS" if failures==0 else "FAIL"," failures=",failures);quit(0 if failures==0 else 1)
