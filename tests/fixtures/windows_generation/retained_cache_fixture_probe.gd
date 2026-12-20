extends Node

const MAX_CATALOG := 8 * 1024 * 1024

func _read_wire(root: String, leaf: String, minimum: int, maximum: int) -> PackedByteArray:
	var file := FileAccess.open(root.path_join(leaf), FileAccess.READ)
	if file == null or file.get_length() < minimum or file.get_length() > maximum:
		return PackedByteArray()
	return file.get_buffer(file.get_length())

func _ready() -> void:
	var root := OS.get_environment("TRENVOQ_NATIVE_PROOF_WIRE")
	var ordinary: Object = Engine.get_singleton("TrenvoqWindowsManagedNative")
	var fixture: Object = Engine.get_singleton("TrenvoqFixtureRetainedCacheNative")
	if not OS.has_feature("trenvoq_owned_retained_cache_proof") or root.is_empty() or ordinary == null or fixture == null or bool(ordinary.call("managed_update_ready")):
		get_tree().quit(2)
		return
	var bridge := _read_wire(root, "bridge.json", 2, MAX_CATALOG)
	var bridge_sig := _read_wire(root, "bridge.sig", 512, 512)
	var target := _read_wire(root, "target.json", 2, MAX_CATALOG)
	var target_sig := _read_wire(root, "target.sig", 512, 512)
	var bundle := _read_wire(root, "bundle-v3.json", 2, 16384)
	var bundle_sig := _read_wire(root, "bundle-v3.sig", 512, 512)
	if bridge.is_empty() or bridge_sig.is_empty() or target.is_empty() or target_sig.is_empty() or bundle.is_empty() or bundle_sig.is_empty():
		get_tree().quit(3)
		return
	var wrong_sig := bundle_sig.duplicate()
	wrong_sig[0] ^= 1
	if fixture.call("prove_original_lease", bridge, bridge_sig, bundle, wrong_sig, target, target_sig):
		get_tree().quit(4)
		return
	var result: bool = fixture.call("prove_original_lease", bridge, bridge_sig, bundle, bundle_sig, target, target_sig)
	var expected := OS.get_environment("TRENVOQ_RETAINED_PROOF_EXPECT") == "success"
	if result != expected or bool(ordinary.call("managed_update_ready")):
		get_tree().quit(5)
		return
	print("TRENVOQ_ORDINARY_RETAINED_PROOF accepted=%s activated=false ready=false" % result)
	get_tree().quit()
