extends Node

const C := &"TrenvoqWindowsManagedNative"
const SignatureFixture := preload("res://crypto_control.gd")

func _ready() -> void:
	if not SignatureFixture.control_verified():
		push_error("Detached-signature interoperability control did not verify")
		get_tree().quit(2)
		return
	print("TRENVOQ_RELEASE_CRYPTO_CONTROL_OK signed_exact_bytes=true tampered_denied=true")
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
	var verification: Dictionary = methods.get(&"verify_release_signature", {})
	if verification.is_empty() or verification.return.type != TYPE_BOOL or verification.args.size() != 2:
		_fail()
		return
	for arg in verification.args:
		if arg.type != TYPE_PACKED_BYTE_ARRAY:
			_fail()
			return
	var typed := GDScript.new()
	typed.source_code = "extends RefCounted\nfunc prove(p: TrenvoqWindowsManagedNative) -> bool:\n\treturn not p.managed_update_ready() and p.scan_managed_install().is_empty() and not p.verify_release_signature(PackedByteArray(), PackedByteArray())\n"
	if typed.reload() != OK or not typed.new().prove(provider):
		_fail()
		return
	var raw := SignatureFixture.raw()
	var signature := SignatureFixture.signature()
	if provider.verify_release_signature(raw, signature) or provider.verify_release_signature(raw, signature.slice(0, 511)):
		_fail()
		return
	raw.resize(8 * 1024 * 1024 + 1)
	if provider.verify_release_signature(raw, signature):
		_fail()
		return
	print("TRENVOQ_STATIC_RELEASE_TRUST_OK foreign_denied=true malformed_denied=true ready=false")
	print("TRENVOQ_STATIC_NATIVE_PROVIDER_OK pid=%s engine=%s singleton=true typed=true ready=false" % [OS.get_process_id(), Engine.get_version_info().hash])
	get_tree().quit(0)

func _fail() -> void:
	push_error("Static native provider contract failed")
	get_tree().quit(1)
