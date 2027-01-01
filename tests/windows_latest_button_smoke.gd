extends SceneTree
const Plan = preload("res://update/windows_component_plan.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")

class Fixture extends "res://update/update_manager.gd":
	var scans := 0
	var manifest_reads := 0
	var signature_reads := 0
	var targets: Array[String] = []
	var chosen := ""
	var rows: Array
	var offered: Dictionary
	var broken := false
	var crypto := Crypto.new()
	var key: CryptoKey
	func _ready() -> void:
		current_version = "1.5.0.5"
		settings["auto_download"] = true
		key = crypto.generate_rsa(2048)
	func _component_profile() -> bool:
		return true
	func _uses_windows_update_button() -> bool:
		return true
	func _save_settings() -> bool:
		return true
	func _fetch_release_asset(name: String, _url: String) -> Dictionary:
		await get_tree().process_frame
		var bytes := JSON.stringify(offered).to_utf8_buffer()
		if name == "update.json":
			manifest_reads += 1
			if broken:
				return {"ok": false, "error": "fixture latest unavailable"}
			return {"ok": true, "body": bytes}
		signature_reads += 1
		return {"ok": true, "body": crypto.sign(HashingContext.HASH_SHA256, digest(bytes), key)}
	func digest(bytes: PackedByteArray) -> PackedByteArray:
		var h := HashingContext.new()
		h.start(HashingContext.HASH_SHA256)
		h.update(bytes)
		return h.finish()
	func _verify_manifest_signature(bytes: PackedByteArray, sig: PackedByteArray) -> bool:
		return crypto.verify(HashingContext.HASH_SHA256, digest(bytes), sig, key)
	func _scan_windows_component_inventory(_recipe: Dictionary) -> Dictionary:
		scans += 1
		return {"component_capable": true, "reparse_free": true, "version": current_version, "files": rows}
	func download_update(_manual := true, _allow_auto_apply := true) -> Dictionary:
		targets.append(str(latest_info["version"]))
		return {"ok": true}
	# This transfer/selection fixture has no Main scene; actual gate is covered by qa_1603.
	func _wait_manual_restart_boundary() -> bool:
		return true
	func apply_downloaded_update(_manual := true) -> Dictionary:
		chosen = str(latest_info["version"])
		return {"ok": true, "applying": false}

func feed(source: String, target: String, rows: Array) -> Dictionary:
	var next := rows.duplicate(true)
	next[0]["size"] = 20
	next[0]["sha256"] = "b".repeat(64)
	var url := Transport.ROOT_URL + target + "/" + Transport.FILE
	var hash := "c".repeat(64)
	return {"version": target, "channel": "stable", "windows_component_variants": [{"descriptor":
		{"schema": Plan.SCHEMA, "base_version": source, "target_version": target, "target_commit": "d".repeat(40),
		"base_inventory_sha256": Plan.inventory_sha256(rows), "target_inventory_sha256": Plan.inventory_sha256(next), "files": next,
		"overlay": {"size": 139, "sha256": hash}}, "base_files": rows,
		"asset": {"url": url, "size": 139, "sha256": hash,
		"parts": [{"name": Transport.FILE + ".chunk-000", "url": url + ".chunk-000", "size": 139, "sha256": hash}]}}]}

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var mgr := Fixture.new()
	root.add_child(mgr)
	mgr.rows = [{"path": "AuroraFox.exe", "size": 10, "sha256": "a".repeat(64)}]
	mgr.offered = feed("1.5.0.5", "1.5.0.6", mgr.rows)
	var discovered := await mgr.check_for_updates(false)
	var ok: bool = discovered.get("available") and mgr.targets.is_empty()
	mgr.offered = feed("1.5.0.5", "1.5.0.99", mgr.rows)
	var pressed := await mgr.install_sidebar_update()
	ok = ok and pressed.get("ok") and mgr.targets == ["1.5.0.99"] and mgr.chosen == "1.5.0.99" and mgr.manifest_reads == 2 and mgr.signature_reads == 2
	mgr.offered = feed("1.5.0.6", "1.5.0.100", mgr.rows)
	pressed = await mgr.install_sidebar_update()
	ok = ok and not pressed.get("ok") and not mgr.has_sidebar_update_offer() and mgr.targets == ["1.5.0.99"]
	mgr.offered = feed("1.5.0.5", "1.5.0.99", mgr.rows)
	await mgr.check_for_updates(false)
	mgr.broken = true
	pressed = await mgr.install_sidebar_update()
	ok = ok and not pressed.get("ok") and not mgr.has_sidebar_update_offer() and mgr.targets == ["1.5.0.99"] and not mgr.is_sidebar_update_busy()
	print("WINDOWS_LATEST_BUTTON_OK" if ok else "WINDOWS_LATEST_BUTTON_FAIL")
	quit(0 if ok else 1)
