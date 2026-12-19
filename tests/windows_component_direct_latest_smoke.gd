extends SceneTree
const Plan = preload("res://update/windows_component_plan.gd")
const Offer = preload("res://update/windows_component_offer.gd")
const Previous = preload("res://update/windows_component_previous.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")
var M := {"path": "core_runtime/engine/aurorafox-core.gguf", "size": 2097152, "sha256": "1".repeat(64)}
var NONCE := "5".repeat(64)
var crypto := Crypto.new()

func _rows(n: int, b: String) -> Array:
	return [M.duplicate(), {"path": Offer.APP_PATH, "size": n, "sha256": b.repeat(64)}]

func _variant(base: String, ver: String, old: Array) -> Dictionary:
	var next := _rows(12, "3")
	var hash := "4".repeat(64)
	var url := Transport.ROOT_URL + ver + "/" + Transport.FILE
	return {"descriptor": {"schema": Plan.SCHEMA, "base_version": base, "target_version": ver, "target_commit": "6".repeat(40),
		"base_inventory_sha256": Plan.inventory_sha256(old), "target_inventory_sha256": Plan.inventory_sha256(next), "files": next,
		"overlay": {"size": 139, "sha256": hash}}, "base_files": old,
		"asset": {"url": url, "size": 139, "sha256": hash,
		"parts": [{"name": Transport.FILE + ".chunk-000", "url": url + ".chunk-000", "size": 139, "sha256": hash}]}}

func _digest(bytes: PackedByteArray) -> PackedByteArray:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish()

func _initialize() -> void:
	var key := crypto.generate_rsa(2048)
	var verify := func(body: PackedByteArray, sig: PackedByteArray) -> bool:
		return crypto.verify(HashingContext.HASH_SHA256, _digest(body), sig, key)
	var base := "1.5.0.5"
	var rows := _rows(8, "2")
	var proof := {"component_capable": true, "reparse_free": true, "version": base, "files": rows}
	var prior_cache := ""
	for ver in ["1.5.0.9", "1.5.0.99"]:
		var v := _variant(base, ver, rows)
		var legacy := _variant("1.5.0.4", ver, _rows(7, "7"))
		var feed := {"version": ver, "channel": "stable", "windows_components": legacy, "windows_component_variants": [v]}
		var recipe := Offer.prepare(feed, base)
		var selected := Offer.qualify(recipe, proof)
		var ok: bool = selected.get("action") == "component_offer_for_qualified_applier"
		if not ok:
			printerr("missing direct offer ", ver)
			quit(1)
			return
		var asset: Dictionary = selected["asset"]
		ok = ok and selected["cache_key"] != prior_cache and selected["plan"]["changed_gguf_logical_bytes"] == 0
		prior_cache = selected["cache_key"]
		ok = ok and asset["parts"].size() == 1 and asset["parts"][0]["url"].contains("/v" + ver + "/")
		ok = ok and Offer.prepare(feed, "1.5.0.6").get("action") == "manual_package_required"
		ok = ok and Offer.qualify(recipe, proof.merged({"files": _rows(9, "8")}, true)).get("action") == "manual_package_required"
		var duplicate := feed.merged({"windows_component_variants": [v, v]}, true)
		ok = ok and Offer.prepare(duplicate, base).get("action") == "manual_package_required"
		var conflict := v.duplicate(true)
		conflict["descriptor"]["target_commit"] = "8".repeat(40)
		ok = ok and Offer.prepare(feed.merged({"windows_component_variants": [conflict]}, true), base).get("action") == "manual_package_required"
		var raw := JSON.stringify(feed).to_utf8_buffer()
		var signature := crypto.sign(HashingContext.HASH_SHA256, _digest(raw), key)
		var blob := Previous.encode(raw, signature)
		var auth := Previous.reconstruct_authorization(blob, ver, NONCE, verify, base)
		ok = ok and auth.get("spec", {}).get("base_version") == base and auth.get("asset", {}).get("sha256") == asset["sha256"]
		ok = ok and Previous.reconstruct(blob, ver, NONCE, verify).is_empty()
		ok = ok and Previous.reconstruct(blob, "1.5.0.8", NONCE, verify, base).is_empty()
		ok = ok and Previous.reconstruct(blob, ver, NONCE, verify, "1.5.0.6").is_empty()
		var install := ProjectSettings.globalize_path("user://journal-" + ver).path_join("app")
		var live := install.path_join(Offer.APP_PATH)
		var tx := install.get_base_dir().path_join(".tq-upd-" + install.replace("/", "\\").to_lower().sha256_text().substr(0, 32))
		DirAccess.make_dir_recursive_absolute(tx)
		var intent: Dictionary = auth.get("spec", {})
		var journal := {"manifest": intent.get("manifest_sha256"), "base": base, "target": ver, "nonce": NONCE,
			"old": "8:" + "2".repeat(64), "new": "12:" + "3".repeat(64), "live": live, "stage": "test-stage"}
		for name in ["prepared.json", "committed.json"]:
			var fp := FileAccess.open(tx.path_join(name), FileAccess.WRITE)
			fp.store_string(JSON.stringify(journal))
			fp.close()
		var fp := FileAccess.open(tx.path_join("signed-input.bin"), FileAccess.WRITE)
		fp.store_buffer(blob)
		fp.close()
		ok = ok and Previous.find_authentic_predecessor(live, ver, verify) == intent
		journal["base"] = "1.5.0.4"
		for name in ["prepared.json", "committed.json"]:
			fp = FileAccess.open(tx.path_join(name), FileAccess.WRITE)
			fp.store_string(JSON.stringify(journal))
			fp.close()
		ok = ok and Previous.find_authentic_predecessor(live, ver, verify).is_empty()
		blob[10] ^= 1
		ok = ok and Previous.reconstruct(blob, ver, NONCE, verify, base).is_empty()
		if not ok:
			printerr("direct offers or authorization invariant failed ", ver)
			quit(1)
			return
	print("WINDOWS_COMPONENT_DIRECT_LATEST_OK direct=2 model_bytes=0 rsa=true")
	quit()
