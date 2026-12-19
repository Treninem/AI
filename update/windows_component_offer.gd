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

# All entries are alternate exact bases for one latest EXE/overlay.
const MAX_BASES := 16

static func _prepared(variant: Variant, target: String) -> Dictionary:
	if not variant is Dictionary or variant.size() != 3:
		return {}
	var d: Variant = variant.get("descriptor")
	var rows: Variant = variant.get("base_files")
	var asset: Variant = variant.get("asset")
	if not d is Dictionary or d.size() != 8 or d.get("schema") != Plan.SCHEMA or not asset is Dictionary:
		return {}
	var base: Variant = d.get("base_version")
	var older := Plan._version(base)
	var newer := Plan._version(target)
	if older.is_empty() or newer.is_empty() or not Plan._forward(older, newer) or d.get("target_version") != target:
		return {}
	var before := Plan._parse_inventory(rows)
	var after := Plan._parse_inventory(d.get("files"))
	if before.is_empty() or after.is_empty() or before["sha256"] != d.get("base_inventory_sha256") or after["sha256"] != d.get("target_inventory_sha256"):
		return {}
	# Pure validation of the signed declaration. qualify() still requires the live scan.
	var p := Plan.plan(d, {"version": base, "files": rows, "component_capable": true, "reparse_free": true}, target)
	var changed: Array = p.get("changed", [])
	if p.get("mode") != "components" or changed.size() != 1 or changed[0].get("path") != APP_PATH or not p.get("delete", []).is_empty() or not before["files"].has(APP_PATH.to_lower()):
		return {}
	var checked := Transport.bind(d, p, asset, target)
	if checked.get("action") != "download_components" or checked.get("asset", {}).get("parts", []).is_empty():
		return {}
	return {"action": "verify_installed_inventory", "base_files": rows.duplicate(true),
		"descriptor": d.duplicate(true), "asset": asset.duplicate(true), "current": base, "target": target}

static func prepare(verified_info: Dictionary, installed_version: String) -> Dictionary:
	var version: Variant = verified_info.get("version")
	if not version is String or Plan._version(version).is_empty() or Plan._version(installed_version).is_empty():
		return _manual("different_component_base")
	var variants: Array = []
	if verified_info.has("windows_components"):
		variants.append(verified_info["windows_components"])
	if verified_info.has("windows_component_variants"):
		var extra: Variant = verified_info["windows_component_variants"]
		if not extra is Array or extra.is_empty() or extra.size() > MAX_BASES - variants.size():
			return _manual("invalid_component_variants")
		variants.append_array(extra)
	if variants.is_empty():
		return _manual("missing_component_recipe")
	var known := {}
	var first := {}
	for variant in variants:
		var recipe := _prepared(variant, version)
		if recipe.is_empty() or known.has(recipe["current"]):
			return _manual("invalid_component_variants")
		if first.is_empty():
			first = recipe
		else:
			var a: Dictionary = first["descriptor"]
			var b: Dictionary = recipe["descriptor"]
			if a["target_commit"] != b["target_commit"] or a["target_inventory_sha256"] != b["target_inventory_sha256"] or first["asset"] != recipe["asset"]:
				return _manual("inconsistent_component_target")
		known[recipe["current"]] = recipe
	return known.get(installed_version, _manual("different_component_base"))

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
