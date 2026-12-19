extends SceneTree
const Plan = preload("res://update/windows_component_plan.gd")
const Candidate = preload("res://update/windows_component_download_candidate.gd")

func _initialize() -> void:
	var model := {"path": "core_runtime/engine/aurorafox-core.gguf", "size": 2097152, "sha256": "a".repeat(64)}
	var old := [model, {"path": "AuroraFox.exe", "size": 2, "sha256": "b".repeat(64)}]
	var target := [model, {"path": "AuroraFox.exe", "size": 3, "sha256": "c".repeat(64)}]
	var d := {"schema": Plan.SCHEMA, "base_version": "1.5.0.4", "target_version": "1.5.0.5",
		"target_commit": "d".repeat(40), "base_inventory_sha256": Plan.inventory_sha256(old),
		"target_inventory_sha256": Plan.inventory_sha256(target), "files": target,
		"overlay": {"size": 139, "sha256": "e".repeat(64)}}
	var proof := {"component_capable": true, "reparse_free": true, "version": "1.5.0.4", "files": old}
	var p := Plan.plan(d, proof, "1.5.0.5")
	var url := Candidate.ROOT_URL + "1.5.0.5/" + Candidate.FILE
	var asset := {"url": url, "size": 139, "sha256": "e".repeat(64)}
	var whole := Candidate.bind(d, p, asset, "1.5.0.5")
	if whole.get("action") != "download_components" or whole.get("asset") != asset or not Plan._hex(str(whole.get("cache_key", "")).trim_prefix("win-component-v1-"), 64):
		_fail("whole overlay did not bind")
		return
	var multipart := asset.duplicate(true)
	var part_name := Candidate.FILE + ".chunk-000"
	multipart["parts"] = [{"name": part_name, "url": url + ".chunk-000", "size": 139, "sha256": "f".repeat(64)}]
	var multi := Candidate.bind(d, p, multipart, "1.5.0.5")
	if multi.get("cache_key") != whole["cache_key"] or multi.get("asset") != multipart:
		_fail("multipart overlay did not bind to same identity")
		return
	var bad_part := multipart.duplicate(true)
	bad_part["parts"][0]["size"] = 138
	var bad_order := multipart.duplicate(true)
	bad_order["parts"][0]["name"] = Candidate.FILE + ".chunk-001"
	for bad in [{}, bad_part, bad_order, asset.merged({"url": url + "?redirect=yes"}, true),
			asset.merged({"sha256": "0".repeat(64)}, true), asset.merged({"size": 140}, true),
			asset.merged({"parts": []}, true), asset.merged({"url": url.replace("github.com", "example.org")}, true)]:
		var refused := Candidate.bind(d, p, bad, "1.5.0.5")
		if refused.get("action") != "explicit_full_selection_required" or refused.has("asset") or refused.has("cache_key"):
			_fail("unexpected transport on rejection")
			return
	var wrong_inventory := p.merged({"base_inventory_sha256": "0".repeat(64)}, true)
	if Candidate.bind(d, wrong_inventory, asset, "1.5.0.5").has("asset"):
		_fail("transport for unbound base inventory")
		return
	var more := d.merged({"target_commit": "0".repeat(40)}, true)
	if Candidate.bind(more, p, asset, "1.5.0.5").get("cache_key") == whole["cache_key"]:
		_fail("different commit shared its cache")
		return
	print("WINDOWS_COMPONENT_DOWNLOAD_CANDIDATE_OK")
	quit(0)

func _fail(label: String) -> void:
	printerr("WINDOWS_COMPONENT_DOWNLOAD_CANDIDATE_FAIL ", label)
	quit(1)
