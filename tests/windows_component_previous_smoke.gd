extends SceneTree
const Previous = preload("res://update/windows_component_previous.gd")
const Plan = preload("res://update/windows_component_plan.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")

func _digest(raw: PackedByteArray) -> PackedByteArray:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(raw)
	return h.finish()

func _initialize() -> void:
	var model := {"path": "core_runtime/engine/aurorafox-core.gguf", "size": 2097152, "sha256": "1".repeat(64)}
	var old := [model, {"path": "AuroraFox.exe", "size": 8, "sha256": "2".repeat(64)}]
	var target := [model, {"path": "AuroraFox.exe", "size": 12, "sha256": "3".repeat(64)}]
	var hash := "4".repeat(64)
	var nonce := "5".repeat(64)
	var ver := "1.5.0.5"
	var data := {"schema": Plan.SCHEMA, "base_version": "1.5.0.4", "target_version": ver, "target_commit": "6".repeat(40),
		"base_inventory_sha256": Plan.inventory_sha256(old), "target_inventory_sha256": Plan.inventory_sha256(target),
		"files": target, "overlay": {"size": 139, "sha256": hash}}
	var url := Transport.ROOT_URL + ver + "/" + Transport.FILE
	var asset := {"url": url, "size": 139, "sha256": hash,
		"parts": [{"name": Transport.FILE + ".chunk-000", "url": url + ".chunk-000", "size": 139, "sha256": hash}]}
	var feed := {"version": ver, "channel": "stable", "windows_components": {"descriptor": data, "asset": asset, "base_files": old}}
	var c := Crypto.new()
	var key := c.generate_rsa(2048)
	var verify := func(body: PackedByteArray, signature: PackedByteArray) -> bool:
		return c.verify(HashingContext.HASH_SHA256, _digest(body), signature, key)
	var raw := JSON.stringify(feed).to_utf8_buffer()
	var signature := c.sign(HashingContext.HASH_SHA256, _digest(raw), key)
	var blob := Previous.encode(raw, signature)
	var result := Previous.reconstruct(blob, ver, nonce, verify)
	var ok: bool = result.size() == 8 and result["manifest_sha256"] == _digest(raw).hex_encode() and result["old_bytes"] == 8 and result["new_bytes"] == 12 and result["nonce"] == nonce
	ok = ok and Previous.reconstruct(blob, "1.5.0.6", nonce, verify).is_empty()
	ok = ok and Previous.reconstruct(blob, ver, "../invalid", verify).is_empty()
	var tampered := blob.duplicate()
	tampered[9] = tampered[9] ^ 1
	ok = ok and Previous.reconstruct(tampered, ver, nonce, verify).is_empty()
	ok = ok and Previous.reconstruct(blob.slice(0, blob.size() - 1), ver, nonce, verify).is_empty()
	var unsigned := feed.duplicate(true)
	unsigned["windows_components"]["descriptor"]["files"][0]["sha256"] = "7".repeat(64)
	unsigned["windows_components"]["descriptor"]["target_inventory_sha256"] = Plan.inventory_sha256(unsigned["windows_components"]["descriptor"]["files"])
	var invalid := JSON.stringify(unsigned).to_utf8_buffer()
	ok = ok and Previous.reconstruct(Previous.encode(invalid, c.sign(HashingContext.HASH_SHA256, _digest(invalid), key)), ver, nonce, verify).is_empty()
	var sentinel := ProjectSettings.globalize_path("user://fixture")
	var install := sentinel.path_join("app")
	var exe := install.path_join("AuroraFox.exe")
	var tx := sentinel.path_join(".tq-upd-" + install.replace("/", "\\").to_lower().sha256_text().substr(0, 32))
	DirAccess.make_dir_recursive_absolute(tx)
	var claim := {"manifest": result["manifest_sha256"], "base": result["base_version"], "target": ver, "nonce": nonce,
		"old": "8:" + result["old_sha256"], "new": "12:" + result["new_sha256"], "live": exe, "stage": "fixture-only"}
	var record := JSON.stringify(claim)
	var f := FileAccess.open(tx.path_join("prepared.json"), FileAccess.WRITE)
	f.store_string(record)
	f.close()
	f = FileAccess.open(tx.path_join("committed.json"), FileAccess.WRITE)
	f.store_string(record)
	f.close()
	f = FileAccess.open(tx.path_join("signed-input.bin"), FileAccess.WRITE)
	f.store_buffer(blob)
	f.close()
	ok = ok and Previous.find_authentic_predecessor(exe, ver, verify) == result
	f = FileAccess.open(tx.path_join("restored.json"), FileAccess.WRITE)
	f.store_string(record)
	f.close()
	ok = ok and Previous.find_authentic_predecessor(exe, ver, verify).is_empty()
	# The same exact signed receipt now authorizes retry from the restored base,
	# but never from the failed target or when archived signature is corrupt.
	DirAccess.remove_absolute(tx.path_join("committed.json"))
	ok = ok and Previous.find_authentic_predecessor(exe, "1.5.0.4", verify) == result
	ok = ok and Previous.find_authentic_predecessor(exe, ver, verify).is_empty()
	f = FileAccess.open(tx.path_join("signed-input.bin"), FileAccess.WRITE)
	f.store_buffer(tampered)
	f.close()
	ok = ok and Previous.find_authentic_predecessor(exe, "1.5.0.4", verify).is_empty()
	if ok:
		print("WINDOWS_COMPONENT_PREVIOUS_SIGNED_INTENT_OK")
	else:
		printerr("WINDOWS_COMPONENT_PREVIOUS_SIGNED_INTENT_FAIL")
	quit(0 if ok else 1)
