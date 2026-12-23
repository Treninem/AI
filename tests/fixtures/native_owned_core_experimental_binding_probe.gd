extends Node
const C := &"TrenvoqWindowsManagedNative"
func _ready() -> void:
	if OS.get_name()!="Windows" or OS.get_environment("GITHUB_ACTIONS")!="true":_fail("dedicated Windows runner");return
	if not Engine.has_singleton(C) or not ClassDB.class_exists(C) or ClassDB.can_instantiate(C):_fail("native registration");return
	var native:Object=Engine.get_singleton(C)
	if native==null or native.get_script()!=null or native.get_class()!=C:_fail("native identity");return
	var methods:Dictionary={}
	for entry in ClassDB.class_get_method_list(C,true):
		if str(entry.name).begins_with("experimental_owned_core_"):methods[entry.name]=entry
	var expected:Array=[ [&"experimental_owned_core_mode_locked",TYPE_BOOL,0], [&"experimental_owned_core_supported",TYPE_BOOL,0], [&"experimental_owned_core_start",TYPE_BOOL,1], [&"experimental_owned_core_status",TYPE_DICTIONARY,0], [&"experimental_owned_core_retire",TYPE_BOOL,0] ]
	if methods.size()!=expected.size():_fail("exact API count");return
	for method in expected:
		if not methods.has(method[0]) or methods[method[0]].return.type!=method[1] or methods[method[0]].args.size()!=method[2]:_fail("API type/arity");return
	if methods[&"experimental_owned_core_start"].args[0].type!=TYPE_STRING:_fail("profile id only");return
	var enabled:=OS.get_environment("TRENVOQ_NATIVE_CORE_WORKER_EXPERIMENT")=="1"
	# Unmanaged disposable fixture has no signed committed-root provider grant.
	if bool(native.call("experimental_owned_core_mode_locked"))!=enabled or native.call("experimental_owned_core_supported") or native.call("experimental_owned_core_start","unverified") or native.call("experimental_owned_core_start","bundled_default"):_fail("provider absence guard");return
	var status:Dictionary=native.call("experimental_owned_core_status")
	if status.get("active",true) or status.get("supported",true) or status.get("generation_enabled",true) or status.has("port") or status.has("key") or status.has("pid") or not native.call("experimental_owned_core_retire"):_fail("status leaks or active state");return
	# The boot-state latch is immutable even if a script changes environment.
	OS.set_environment("TRENVOQ_NATIVE_CORE_WORKER_EXPERIMENT","0" if enabled else "1")
	if bool(native.call("experimental_owned_core_mode_locked"))!=enabled or native.call("experimental_owned_core_start","bundled_default"):_fail("boot lock");return
	var typed:=GDScript.new()
	typed.source_code="extends RefCounted\nfunc prove(p: TrenvoqWindowsManagedNative) -> bool:\n\treturn not p.experimental_owned_core_supported() and not p.experimental_owned_core_start(\"bundled_default\") and not p.experimental_owned_core_status().get(\"generation_enabled\",true) and p.experimental_owned_core_retire()\n"
	if typed.reload()!=OK or not typed.new().prove(native):_fail("typed binding");return
	print("TRENVOQ_EXPERIMENTAL_NATIVE_BINDING_OK boot_mode=",int(enabled)," typed=true exact_methods=true no_provider_no_spawn=true no_generation=true no_paths_or_pids=true")
	get_tree().quit(0)
func _fail(reason:String)->void:
	push_error("Experimental native binding failed: "+reason);get_tree().quit(1)
