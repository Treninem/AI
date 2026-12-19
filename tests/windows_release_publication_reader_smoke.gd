extends SceneTree

const Stock04Offer = preload("res://update/windows_component_offer.gd")
const Managed = preload("res://update/windows_managed_latest_plan.gd")

func _init() -> void:
	var directory := OS.get_environment("TRENVOQ_PREFLIGHT_GODOT_FIXTURE_DIR")
	for leaf in ["bootstrap.json", "dual.json"]:
		var info = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join(leaf)))
		if not info is Dictionary or info.has("assets"):
			push_error("Validated fixture lacks an exact release envelope, or adds a generic package")
			quit(1)
			return
		var stock_recipe := Stock04Offer.prepare(info, "1.5.0.4")
		var stock_proof := {"component_capable": true, "reparse_free": true, "version": "1.5.0.4",
			"files": info["windows_components"]["base_files"]}
		var stock_offer := Stock04Offer.qualify(stock_recipe, stock_proof)
		if stock_offer.get("action") != "component_offer_for_qualified_applier" or stock_offer["plan"]["changed"].size() != 1 or stock_offer["plan"]["changed"][0]["path"] != "AuroraFox.exe" 				or Stock04Offer.prepare(info, "1.5.0.3").get("action") != "manual_package_required":
			push_error("Exact stock 04 reader did not isolate the reviewed bridge")
			quit(1)
			return
		if leaf == "bootstrap.json":
			if Managed.plan_verified_latest(info, {}).get("action") != "manual_required":
				push_error("05 bootstrap unexpectedly appears as a managed target")
				quit(1)
				return
			continue
		var disk: Array = []
		for row in info["windows_managed"]["managed_files"]:
			if row["path"] == "api/install_api.ps1":
				disk.append({"path": row["path"], "state": "missing"})
			elif row["path"] == "AuroraFox.exe":
				disk.append({"path": row["path"], "state": "present", "sha256": "05 dummy EXE".sha256_text(), "size": 12})
			else:
				disk.append(row.merged({"state": "present"}))
		var plan := Managed.plan_verified_latest(info, {"version": "1.5.0.5",
			"layout": Managed.LAYOUT, "component_capable": true, "reparse_free": true, "files": disk})
		var refs: Array = []
		for transfer in plan.get("downloads", {}).values():
			refs.append(transfer["release_ref"])
		refs.sort()
		if plan.get("action") != "managed_direct" or plan.get("model_bytes") != 0 or refs != ["v1.5.0.5", "v1.5.0.6"]:
			push_error("Managed reader did not bind the reviewed historic and target blob references")
			quit(1)
			return
	print("WINDOWS_RELEASE_PUBLICATION_READERS_OK stock04=true stock03_component_refused=true managed05=true historic_ref=true network=false")
	quit()
