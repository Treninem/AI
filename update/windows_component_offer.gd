extends RefCounted
## Pure intake for the FIRST supported Windows component format: replacement
## of the existing embedded-PCK AuroraFox.exe only. The caller must pass a
## release manifest only AFTER normal signature, channel, and version checks.
## A prepared recipe is not a trusted observation of the installation.
const Plan = preload("res://update/windows_component_plan.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")
const APP_PATH := "AuroraFox.exe"

static func _manual(reason: String) -> Dictionary:
	return {"action": "manual_package_required", "reason": reason}

static func prepare(verified_info: Dictionary, installed_version: String) -> Dictionary:
	var wrapper: Variant = verified_info.get("windows_components")
	if not wrapper is Dictionary or wrapper.size() != 3:
		return _manual("missing_component_recipe")
	var descriptor: Variant = wrapper.get("descriptor")
	var base_files: Variant = wrapper.get("base_files")
	var version: Variant = verified_info.get("version")
	if not descriptor is Dictionary or not version is String or descriptor.get("base_version") != installed_version or descriptor.get("target_version") != version:
		return _manual("different_component_base")
	var fingerprint := Plan.inventory_sha256(base_files)
	if fingerprint.is_empty() or descriptor.get("base_inventory_sha256") != fingerprint:
		return _manual("invalid_base_recipe")
	# Relay only the recipe and signed bytes; do not activate or download here.
	return {"action": "verify_installed_inventory", "base_files": base_files.duplicate(true),
		"descriptor": descriptor.duplicate(true), "asset": wrapper.get("asset"),
		"current": installed_version, "target": version}

static func qualify(recipe: Dictionary, verified_proof: Dictionary) -> Dictionary:
	if recipe.get("action") != "verify_installed_inventory" or verified_proof.get("version") != recipe.get("current"):
		return _manual("no_verified_installation")
	var p := Plan.plan(recipe["descriptor"], verified_proof, recipe["target"])
	var changed: Array = p.get("changed", [])
	var base_rows: Array = recipe.get("base_files", [])
	var has_old_executable := false
	for row in base_rows:
		if row.get("path") == APP_PATH:
			has_old_executable = true
			break
	if not has_old_executable or p.get("mode") != "components" or changed.size() != 1 or changed[0].get("path") != APP_PATH or not p.get("delete", []).is_empty():
		return _manual("unsupported_component_scope")
	var transfer := Transport.bind(recipe["descriptor"], p, recipe.get("asset"), recipe["target"])
	if transfer.get("action") != "download_components" or transfer.get("asset", {}).get("parts", []).is_empty():
		return _manual("no_resumable_component_asset")
	return {"action": "component_offer_for_qualified_applier", "plan": p, "asset": transfer["asset"],
		"cache_key": transfer["cache_key"]}
