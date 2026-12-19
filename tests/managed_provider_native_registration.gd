extends SceneTree

const Provider := &"TrenvoqWindowsManagedNative"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not str(Engine.get_version_info().get("hash", "")).begins_with(args[0]):
		_fail("unexpected official engine commit")
		return
	if Engine.has_singleton(Provider) or ClassDB.class_exists(Provider):
		_fail("bootstrap unexpectedly preloaded a provider")
		return
	var status := GDExtensionManager.load_extension("res://managed_provider.gdextension")
	if status != GDExtensionManager.LOAD_STATUS_OK:
		_fail("approved native extension could not load: %d" % status)
		return
	if not Engine.has_singleton(Provider) or not ClassDB.class_exists(Provider):
		_fail("missing native class or Engine singleton")
		return
	var instance := Engine.get_singleton(Provider)
	if instance.get_class() != Provider or instance.get_script() != null:
		_fail("singleton type is not the expected scriptless native class")
		return
	var methods := {}
	for method in ClassDB.class_get_method_list(Provider,true):
		methods[method.get("name")] = method
	if not _method_has_type(methods, &"managed_update_ready", TYPE_BOOL) \
			or not _method_has_type(methods, &"scan_managed_install", TYPE_DICTIONARY):
		_fail("native ABI does not have the required typed, no-argument methods")
		return
	if instance.call("managed_update_ready") != false or instance.call("scan_managed_install") != {}:
		_fail("non-operational native service exposed readiness or install data")
		return
	var typed := load("res://typed_calls.gd") as GDScript
	if typed == null or not typed.new().run_native_provider(instance):
		_fail("statically typed GDScript call did not exercise the native disabled ABI")
		return
	var additional := ClassDB.instantiate(Provider) as Object
	if additional == null or additional.call("managed_update_ready") != false:
		_fail("native ClassDB constructor did not retain the disabled service policy")
		return
	additional.free()
	print("TRENVOQ_NATIVE_MANAGED_REGISTRATION_OK classdb=true engine_singleton=true scriptless=true typed=true managed_ready=false inventory_empty=true")
	quit(0)

func _method_has_type(methods: Dictionary, key: StringName, expected: int) -> bool:
	var args: Array = methods.get(key, {}).get("args", [])
	return methods.has(key) and args.is_empty() and methods[key].get("return", {}).get("type", -1) == expected

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
