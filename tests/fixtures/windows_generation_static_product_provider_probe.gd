extends Node
## Disposable observer. It cannot grant provider readiness or write a v1 receipt.
const PROVIDER := &"TrenvoqWindowsManagedNative"

func _ready() -> void:
	if OS.has_feature("trenvoq_managed_native_v2") or OS.has_feature("trenvoq_generation_secondary"):
		_fail()
		return
	if not Engine.has_singleton(PROVIDER) or not ClassDB.class_exists(PROVIDER) or ClassDB.can_instantiate(PROVIDER):
		_fail()
		return
	var provider: Object = Engine.get_singleton(PROVIDER)
	if provider == null or provider.get_class() != PROVIDER or provider.get_script() != null:
		_fail()
		return
	# Official editor does not know this type: compile the typed script only
	# after the same-process exported static registration has been observed.
	var typed := GDScript.new()
	typed.source_code = "extends RefCounted\nfunc closed(p: TrenvoqWindowsManagedNative) -> bool:\n\treturn not p.managed_update_ready() and p.scan_managed_install().is_empty() and not p.verify_release_signature(PackedByteArray(), PackedByteArray())\n"
	if typed.reload() != OK or not typed.new().closed(provider):
		_fail()
		return
	var version := Engine.get_version_info()
	if not version.hash.begins_with("a13da4feb") or ProjectSettings.get_setting("application/config/version") != "1.5.0.5":
		_fail()
		return
	print("TRENVOQ_STATIC_PRODUCT_PROVIDER_OK pid=%s engine=a13da4feb classdb=true scriptless=true typed=true ready=false" % OS.get_process_id())

func _fail() -> void:
	push_error("Static product observer did not observe the closed native provider")
