extends Node

const C := &"TrenvoqWindowsManagedNative"

func _ready() -> void:
	var supported := Engine.has_singleton(C) and ClassDB.class_exists(C)
	if not supported or ClassDB.can_instantiate(C):
		_fail()
		return
	var provider: Object = Engine.get_singleton(C)
	if provider == null or provider.get_class() != C or provider.get_script() != null:
		_fail()
		return
	var methods := {}
	for entry in ClassDB.class_get_method_list(C, true):
		methods[entry.name] = entry
	for m in [[&"managed_update_ready", TYPE_BOOL], [&"scan_managed_install", TYPE_DICTIONARY]]:
		if not methods.has(m[0]) or not methods[m[0]].args.is_empty() or methods[m[0]].return.type != m[1]:
			_fail()
			return
	var typed := GDScript.new()
	typed.source_code = "extends RefCounted\nfunc prove(p: TrenvoqWindowsManagedNative) -> bool:\n\treturn not p.managed_update_ready() and p.scan_managed_install().is_empty()\n"
	if typed.reload() != OK or not typed.new().prove(provider):
		_fail()
		return
	print("TRENVOQ_STATIC_NATIVE_PROVIDER_OK pid=%s engine=%s singleton=true typed=true ready=false" % [OS.get_process_id(), Engine.get_version_info().hash])
	get_tree().quit(0)

func _fail() -> void:
	push_error("Static native provider contract failed")
	get_tree().quit(1)
