extends RefCounted
## Transport for a verified manifest and an installed-inventory-bound plan.
## A rejected delta never selects or downloads the full package.
const Plan = preload("res://update/windows_component_plan.gd")
const FILE := "TRENVOQ-AI-Windows-components.zip"
const ROOT_URL := "https://github.com/Treninem/AI/releases/download/v"
const MAX_PART_BYTES := 512 * 1024 * 1024

static func _bad(reason: String) -> Dictionary:
	return {"action": "explicit_full_selection_required", "reason": reason}

static func bind(descriptor: Dictionary, planned: Dictionary, signed_asset: Variant, expected_target: String) -> Dictionary:
	if descriptor.get("schema") != Plan.SCHEMA or planned.get("mode") != "components":
		return _bad("no_verified_component_plan")
	var base_version: Variant = descriptor.get("base_version")
	var base := Plan._version(base_version)
	var target := Plan._version(expected_target)
	var commit: Variant = descriptor.get("target_commit")
	var base_hash: Variant = descriptor.get("base_inventory_sha256")
	var target_hash: Variant = descriptor.get("target_inventory_sha256")
	if base.is_empty() or target.is_empty() or not Plan._forward(base, target) or descriptor.get("target_version") != expected_target or not Plan._hex(commit, 40):
		return _bad("target_identity_mismatch")
	if not Plan._hex(base_hash, 64) or not Plan._hex(target_hash, 64) or base_hash != planned.get("base_inventory_sha256") or target_hash != planned.get("target_inventory_sha256"):
		return _bad("plan_inventory_mismatch")
	var overlay: Variant = descriptor.get("overlay")
	if not overlay is Dictionary or overlay.size() != 2:
		return _bad("invalid_overlay")
	var expected_hash: Variant = overlay.get("sha256")
	var expected_bytes := Plan._size(overlay.get("size"), Plan.MAX_TOTAL_BYTES)
	if not Plan._hex(expected_hash, 64) or expected_bytes <= 0 or planned.get("expected_overlay_sha256") != expected_hash or planned.get("expected_overlay_bytes") != expected_bytes:
		return _bad("plan_overlay_mismatch")
	if not signed_asset is Dictionary:
		return _bad("missing_signed_transport")
	var base_url := ROOT_URL + expected_target + "/"
	var safe_url := base_url + FILE
	var multipart: bool = signed_asset.has("parts")
	if signed_asset.size() != (4 if multipart else 3) or signed_asset.get("url") != safe_url or signed_asset.get("sha256") != expected_hash or Plan._size(signed_asset.get("size"), Plan.MAX_TOTAL_BYTES) != expected_bytes:
		return _bad("transport_identity_mismatch")
	var transport := {"url": safe_url, "size": expected_bytes, "sha256": expected_hash}
	if multipart:
		var supplied: Variant = signed_asset.get("parts")
		if not supplied is Array or supplied.is_empty() or supplied.size() > 1000:
			return _bad("invalid_parts")
		var safe_parts: Array = []
		var total := 0
		for i in range(supplied.size()):
			var item: Variant = supplied[i]
			if not item is Dictionary or item.size() != 4:
				return _bad("invalid_part_entry")
			var part_name := FILE + ".chunk-%03d" % i
			var size := Plan._size(item.get("size"), MAX_PART_BYTES)
			if item.get("name") != part_name or item.get("url") != base_url + part_name or not Plan._hex(item.get("sha256"), 64) or size <= 0 or size > expected_bytes - total:
				return _bad("invalid_part_identity")
			total += size
			safe_parts.append({"name": part_name, "url": base_url + part_name, "size": size, "sha256": item["sha256"]})
		if total != expected_bytes:
			return _bad("wrong_part_total")
		transport["parts"] = safe_parts
	var identity := "%s\n%s\n%s\n%s\n%s" % [base_version, expected_target, commit, base_hash, expected_hash]
	return {"action": "download_components", "asset": transport, "cache_key": "win-component-v1-" + identity.sha256_text()}
