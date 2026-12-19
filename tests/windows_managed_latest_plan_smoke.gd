extends SceneTree
const V = preload("res://update/windows_managed_latest_plan.gd")

func _digest(c: String) -> String:
	return c.repeat(64)

func _f(path: String, size: int, c: String) -> Dictionary:
	return {"path": path, "size": size, "sha256": _digest(c)}

func _blob(c: String, size: int, ref: String) -> Dictionary:
	var name := "tq-v2-%s.part-000" % _digest(c)
	return {"release_ref": ref, "parts": [{"name": name, "url": V.ROOT_URL + ref + "/" + name, "size": size, "sha256": _digest(c)}]}

func _present(path: String, size: int, c: String) -> Dictionary:
	return _f(path, size, c).merged({"state": "present"})

func _proof(ver: String, files: Array) -> Dictionary:
	return {"version": ver, "layout": V.LAYOUT, "component_capable": true, "reparse_free": true, "files": files}

func _initialize() -> void:
	var exe := V.APP
	var a := "api/install_api.ps1"
	var b := "computer/install_computer.ps1"
	var feed := {"version": "1.5.0.99", "channel": "stable", "windows_managed": {"schema": V.SCHEMA, "target_version": "1.5.0.99",
		"target_commit": "a".repeat(40), "min_compatible_version": "1.5.0.5", "layout": V.LAYOUT,
		"managed_files": [_f(exe, 10, "a"), _f(a, 2, "b"), _f(b, 3, "c")],
		"blobs": {_digest("a"): _blob("a", 10, "v1.5.0.99"), _digest("b"): _blob("b", 2, "v1.5.0.6"), _digest("c"): _blob("c", 3, "v1.5.0.7")}}}
	# 05 lacks B (no file), A is stale with same size. 11 already has A; both
	# running EXEs differ, so both picks always include the new target EXE.
	var old := _proof("1.5.0.5", [_present(exe, 10, "d"), _present(a, 2, "e"), {"path": b, "state": "missing"}])
	var near := _proof("1.5.0.11", [_present(exe, 10, "f"), _present(a, 2, "b"), _present(b, 3, "e")])
	var p := V.plan_verified_latest(feed, old)
	var q := V.plan_verified_latest(feed, near)
	var ok: bool = p.get("action") == "managed_direct" and p.get("download_bytes") == 15 and q.get("download_bytes") == 13
	ok = ok and p["model_bytes"] == 0 and q["model_bytes"] == 0 and p["latest"] == "1.5.0.99" and q["latest"] == "1.5.0.99"
	ok = ok and p["downloads"][_digest("b")]["release_ref"] == "v1.5.0.6" and not q["downloads"].has(_digest("b"))
	ok = ok and p["downloads"][_digest("c")]["release_ref"] == "v1.5.0.7" and q["downloads"][_digest("a")]["release_ref"] == "v1.5.0.99"
	q = V.plan_verified_latest(feed, near.merged({"verified_cache": {_digest("c"): 3}}))
	ok = ok and q["download_bytes"] == 10 and q["changes"][-1]["source"]["kind"] == "cache"
	var empty_aux := _proof("1.5.0.5", [_present(exe, 10, "d"), _present(a, 2, "e"),
		{"path": b, "state": "present", "size": 0, "sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"}])
	var damaged := V.plan_verified_latest(feed, empty_aux)
	ok = ok and damaged.get("action") == "managed_direct" and damaged.get("download_bytes") == 15
	ok = ok and damaged.get("changes", [])[2]["expected_local"]["state"] == "present"
	var rejects: Array = []
	rejects.append(V.plan_verified_latest(feed, old.merged({"version": "1.5.0.4"}, true)))
	rejects.append(V.plan_verified_latest(feed, old.merged({"layout": "foreign"}, true)))
	rejects.append(V.plan_verified_latest(feed, old.merged({"files": [_present(exe, 10, "d"), _present(a, 2, "e"), {"path": b, "state": "read_error"}]}, true)))
	rejects.append(V.plan_verified_latest(feed, old.merged({"files": [_present(exe, 10, "d"), _present(a, 2, "e"), _present(a, 2, "b")]}, true)))
	var wrong := feed.duplicate(true)
	wrong["windows_managed"]["managed_files"][1]["path"] = "api/Install_api.ps1"
	rejects.append(V.plan_verified_latest(wrong, old))
	wrong["windows_managed"]["managed_files"][1]["path"] = "../settings.json"
	rejects.append(V.plan_verified_latest(wrong, old))
	wrong["windows_managed"]["managed_files"][1]["path"] = exe
	rejects.append(V.plan_verified_latest(wrong, old))
	wrong = feed.duplicate(true)
	wrong["windows_managed"]["blobs"][_digest("b")]["parts"][0]["url"] = "https://github.com/Someone/Else/releases/download/v1.5.0.6/file"
	rejects.append(V.plan_verified_latest(wrong, old))
	wrong = feed.duplicate(true)
	wrong["windows_managed"]["blobs"][_digest("b")] = _blob("b", 2, "v1.5.0.100")
	rejects.append(V.plan_verified_latest(wrong, old))
	wrong = feed.duplicate(true)
	wrong["windows_managed"]["target_version"] = "1.5.0.98"
	rejects.append(V.plan_verified_latest(wrong, old))
	wrong = feed.duplicate(true)
	wrong["windows_managed"]["min_compatible_version"] = "1.5.0.4"
	rejects.append(V.plan_verified_latest(wrong, old))
	rejects.append(V.plan_verified_latest({"windows_components": feed["windows_managed"]}, old))
	for r in rejects:
		ok = ok and r.get("action") == "manual_required" and not r.has("downloads")
	print("WINDOWS_MANAGED_LATEST_PLAN_OK old_bytes=15 near_bytes=13 cache_bytes=10 rejects=%d" % rejects.size() if ok else "WINDOWS_MANAGED_LATEST_PLAN_FAIL")
	quit(0 if ok else 1)
