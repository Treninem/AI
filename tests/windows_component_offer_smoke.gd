extends SceneTree
const Plan = preload("res://update/windows_component_plan.gd")
const Offer = preload("res://update/windows_component_offer.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")

func _initialize() -> void:
	var model := {"path": "core_runtime/engine/aurorafox-core.gguf", "size": 2097152, "sha256": "a".repeat(64)}
	var old := [model, {"path": Offer.APP_PATH, "size": 2, "sha256": "b".repeat(64)}]
	var target := [model, {"path": Offer.APP_PATH, "size": 3, "sha256": "c".repeat(64)}]
	var d := {"schema": Plan.SCHEMA, "base_version": "1.5.0.4", "target_version": "1.5.0.5",
		"target_commit": "d".repeat(40), "base_inventory_sha256": Plan.inventory_sha256(old),
		"target_inventory_sha256": Plan.inventory_sha256(target), "files": target,
		"overlay": {"size": 139, "sha256": "e".repeat(64)}}
	var proof := {"component_capable": true, "reparse_free": true, "version": "1.5.0.4", "files": old}
	var url := Transport.ROOT_URL + "1.5.0.5/" + Transport.FILE
	var asset := {"url": url, "size": 139, "sha256": "e".repeat(64)}
	var multi := asset.duplicate(true)
	multi["parts"] = [{"name": Transport.FILE + ".chunk-000", "url": url + ".chunk-000", "size": 139, "sha256": "e".repeat(64)}]
	var feed := {"version": "1.5.0.5", "windows_components": {"descriptor": d, "base_files": old, "asset": multi}}
	var parsed := Offer.prepare(feed, "1.5.0.4")
	var offer := Offer.qualify(parsed, proof)
	if parsed.get("action") != "verify_installed_inventory" or offer.get("action") != "component_offer_for_qualified_applier" or offer["plan"]["changed_gguf_logical_bytes"] != 0:
		_fail("missing narrow component offer")
		return
	var model_changed := feed.duplicate(true)
	var new_files: Array = model_changed["windows_components"]["descriptor"]["files"]
	new_files[0]["sha256"] = "1".repeat(64)
	model_changed["windows_components"]["descriptor"]["target_inventory_sha256"] = Plan.inventory_sha256(new_files)
	var unsafe := [
		Offer.prepare({"version": "1.5.0.5", "assets": {"windows": asset}}, "1.5.0.4"),
		Offer.prepare(feed, "1.5.0.3"),
		Offer.qualify(parsed, proof.merged({"reparse_free": false}, true)),
		Offer.qualify(parsed, proof.merged({"files": target}, true)),
		Offer.qualify(parsed.merged({"asset": asset}, true), proof),
		Offer.qualify(Offer.prepare(model_changed, "1.5.0.4"), proof),
	]
	for rejected: Dictionary in unsafe:
		if rejected.get("action") != "manual_package_required" or rejected.has("asset") or rejected.has("cache_key"):
			_fail("unsafe offer could select a download")
			return
	print("WINDOWS_COMPONENT_OFFER_OK rejects=%d" % unsafe.size())
	quit(0)

func _fail(label: String) -> void:
	printerr("WINDOWS_COMPONENT_OFFER_FAIL ", label)
	quit(1)
