extends RefCounted
## Only the genuine native committed-session provider can resolve retained
## Core files. The staged process cannot choose a directory or a fallback.
const NATIVE := "TrenvoqWindowsManagedNative"
const MODEL := 1
const ENGINE := 2

static func needs_managed_resolution() -> bool:
	if not OS.has_feature("windows") or OS.has_feature("editor"):
		return false
	if OS.has_feature("trenvoq_generation_secondary"):
		return true
	return ".tq-generations" in OS.get_executable_path().replace("\\", "/").to_lower().split("/", false)

static func path_for(kind: int) -> String:
	if kind != MODEL and kind != ENGINE or not needs_managed_resolution():
		return ""
	if not Engine.has_singleton(NATIVE) or not ClassDB.class_exists(NATIVE):
		return ""
	var provider := Engine.get_singleton(NATIVE)
	if provider == null or provider.get_script() != null or provider.get_class() != NATIVE or not provider.has_method(&"owned_generation_core_asset_path"):
		return ""
	var path: Variant = provider.call(&"owned_generation_core_asset_path", kind)
	return path if typeof(path) == TYPE_STRING else ""
