extends RefCounted
## Transport/storage prototype; do not wire to Windows until storage_guard
## proves the updater-private, exclusively owned cache (incl. reparse/hardlinks).
const V = preload("res://update/windows_managed_latest_plan.gd")
const Plan = preload("res://update/windows_component_plan.gd")
const CACHE := "user://updates/managed-v2"
const BLOCK := 1024 * 1024
var _busy := false

func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}

func _current(lease: String, current_plan: Callable) -> bool:
	return Plan._hex(lease, 64) and current_plan.is_valid() and current_plan.call(lease) == true

func _safe(path: String, storage_guard: Callable) -> bool:
	if not storage_guard.is_valid() or storage_guard.call(path) != true:
		return false
	var parent := DirAccess.open(path.get_base_dir())
	return parent != null and not parent.is_link(path.get_file())

func _directory(path: String, storage_guard: Callable) -> bool:
	if not _safe(path, storage_guard):
		return false
	if FileAccess.file_exists(path):
		return false
	return DirAccess.dir_exists_absolute(path) or DirAccess.make_dir_absolute(path) == OK

func _plain(path: String, storage_guard: Callable) -> bool:
	return _safe(path, storage_guard) and not DirAccess.dir_exists_absolute(path)

func _remove_owned(path: String, storage_guard: Callable) -> bool:
	return _plain(path, storage_guard) and (not FileAccess.file_exists(path) or DirAccess.remove_absolute(path) == OK)

func _read_check(path: String, bytes: int, sha: String, storage_guard: Callable,
		output: FileAccess = null, whole: HashingContext = null) -> bool:
	if not _plain(path, storage_guard):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var h := HashingContext.new()
	var ok := f.get_length() == bytes and h.start(HashingContext.HASH_SHA256) == OK
	var left := bytes
	while ok and left > 0:
		var take := mini(left, BLOCK)
		var data := f.get_buffer(take)
		if data.size() != take or h.update(data) != OK or (whole != null and whole.update(data) != OK) or (output != null and not output.store_buffer(data)):
			ok = false
		left -= take
	ok = ok and left == 0 and f.get_length() == bytes and h.finish().hex_encode() == sha
	f.close()
	return ok

func _validated_selection(plan: Dictionary) -> Dictionary:
	if plan.get("action") != "managed_direct" or plan.get("model_bytes") != 0:
		return {}
	var latest := Plan._version(plan.get("latest"))
	var picks: Variant = plan.get("downloads")
	var changes: Variant = plan.get("changes")
	if latest.is_empty() or not picks is Dictionary or picks.size() > V.POLICY.size() or not changes is Array or changes.is_empty() or changes.size() > V.POLICY.size():
		return {}
	var wanted := {}
	var unique_paths := {}
	for change in changes:
		if not change is Dictionary or not change.get("target") is Dictionary or not change.get("source") is Dictionary:
			return {}
		var target: Dictionary = change["target"]
		var src: Dictionary = change["source"]
		var path: Variant = target.get("path")
		var hash: Variant = target.get("sha256")
		if not path is String or not V.POLICY.has(path) or unique_paths.has(path) or not Plan._hex(hash, 64) or src.get("sha256") != hash:
			return {}
		unique_paths[path] = true
		var bytes := Plan._size(target.get("size"), V.POLICY[path])
		if bytes <= 0 or src.get("kind") not in ["download", "cache", "managed"]:
			return {}
		if src["kind"] == "download":
			if wanted.has(hash) and wanted[hash] != bytes:
				return {}
			wanted[hash] = bytes
	if wanted.size() != picks.size():
		return {}
	var accepted := {}
	var total := 0
	for sha in wanted:
		var row: Variant = picks.get(sha)
		if not row is Dictionary or row.get("sha256") != sha or row.get("size") != wanted[sha]:
			return {}
		var asset := V._approve_transport(sha, {"release_ref": row.get("release_ref"), "parts": row.get("parts")}, wanted[sha], latest)
		if asset.is_empty():
			return {}
		total += asset["size"]
		if total > V.MAX_TOTAL:
			return {}
		accepted[sha] = asset
	if total != plan.get("download_bytes"):
		return {}
	return {"assets": accepted}

func obtain(plan: Dictionary, lease: String, current_plan: Callable, transfer: Callable, storage_guard: Callable) -> Dictionary:
	if _busy or not _current(lease, current_plan) or not transfer.is_valid():
		return _fail("busy_or_stale_plan")
	var validated := _validated_selection(plan)
	if validated.is_empty():
		return _fail("invalid_selection")
	_busy = true
	var result := await _obtain_locked(validated["assets"], lease, current_plan, transfer, storage_guard)
	_busy = false
	return result

func _obtain_locked(assets: Dictionary, lease: String, current_plan: Callable, transfer: Callable, storage_guard: Callable) -> Dictionary:
	var paths := {}
	if assets.is_empty():
		return {"ok": _current(lease, current_plan), "lease": lease, "paths": paths}
	var base := ProjectSettings.globalize_path(CACHE)
	if not _directory(base.get_base_dir(), storage_guard) or not _directory(base, storage_guard):
		return _fail("unsafe_cache_root")
	var names := assets.keys()
	names.sort()
	for sha in names:
		if not _current(lease, current_plan):
			return _fail("stale_plan")
		var folder := base.path_join(sha)
		if not _directory(folder, storage_guard):
			return _fail("unsafe_content_directory")
		var asset: Dictionary = assets[sha]
		var result := await _one(asset, folder, lease, current_plan, transfer, storage_guard)
		if not result.get("ok", false):
			return result
		paths[sha] = result["path"]
	if not _current(lease, current_plan):
		return _fail("stale_plan")
	return {"ok": true, "lease": lease, "paths": paths}

func _one(asset: Dictionary, folder: String, lease: String, current_plan: Callable,
		transfer: Callable, guard: Callable) -> Dictionary:
	var whole_path := folder.path_join("blob.ok")
	if not _plain(whole_path, guard):
		return _fail("unsafe_cache_file")
	if _read_check(whole_path, asset["size"], asset["sha256"], guard):
		return {"ok": true, "path": whole_path}
	if not _remove_owned(whole_path, guard):
		return _fail("cannot_reset_invalid_blob")
	var parts: Array = asset["parts"]
	for i in range(parts.size()):
		if not _current(lease, current_plan):
			return _fail("stale_plan")
		var part: Dictionary = parts[i]
		var done := folder.path_join("p-%03d.ok" % i)
		var partial := folder.path_join("p-%03d.partial" % i)
		if not _plain(done, guard) or not _plain(partial, guard):
			return _fail("unsafe_part_path")
		if _read_check(done, part["size"], part["sha256"], guard):
			continue
		if not _remove_owned(done, guard):
			return _fail("cannot_reset_invalid_part")
		if not _read_check(partial, part["size"], part["sha256"], guard):
			var length := _length(partial, guard)
			if length < 0 or length >= part["size"]:
				if not _remove_owned(partial, guard):
					return _fail("cannot_reset_partial")
			var transfer_result: Variant = await transfer.call(part.duplicate(), partial)
			if not _current(lease, current_plan):
				return _fail("stale_plan")
			if not _read_check(partial, part["size"], part["sha256"], guard):
				# Keep short prefixes for the next Range request. This never trusts
				# their content; the entire reconstructed part is hashed after resume.
				if _length(partial, guard) >= part["size"]:
					_remove_owned(partial, guard)
				return _fail("part_interrupted" if transfer_result is Dictionary and not transfer_result.get("ok", false) else "part_digest_mismatch")
		if not _plain(done, guard) or not _plain(partial, guard) or FileAccess.file_exists(done) or DirAccess.rename_absolute(partial, done) != OK:
			return _fail("cannot_commit_verified_part")
	return _assemble(asset, folder, whole_path, lease, current_plan, guard)

func _length(path: String, guard: Callable) -> int:
	if not _plain(path, guard):
		return -1
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0 if not FileAccess.file_exists(path) else -1
	var length := f.get_length()
	f.close()
	return length

func _assemble(asset: Dictionary, folder: String, whole_path: String, lease: String, current_plan: Callable, guard: Callable) -> Dictionary:
	var temporary := folder.path_join("blob.assembling")
	if not _current(lease, current_plan) or not _remove_owned(temporary, guard):
		return _fail("unsafe_assembly_path_or_stale")
	var output := FileAccess.open(temporary, FileAccess.WRITE)
	if output == null:
		return _fail("cannot_open_assembly")
	var whole := HashingContext.new()
	var ok := whole.start(HashingContext.HASH_SHA256) == OK
	var parts: Array = asset["parts"]
	for i in range(parts.size()):
		var part: Dictionary = parts[i]
		ok = ok and _current(lease, current_plan) and _read_check(folder.path_join("p-%03d.ok" % i), part["size"], part["sha256"], guard, output, whole)
		if not ok:
			break
	ok = ok and output.get_position() == asset["size"] and whole.finish().hex_encode() == asset["sha256"]
	output.close()
	if not ok or not _current(lease, current_plan):
		_remove_owned(temporary, guard)
		return _fail("whole_digest_mismatch_or_stale")
	if not _plain(whole_path, guard) or FileAccess.file_exists(whole_path) or DirAccess.rename_absolute(temporary, whole_path) != OK:
		return _fail("cannot_commit_verified_blob")
	return {"ok": true, "path": whole_path}

func verified_for_stage(plan: Dictionary, lease: String, current_plan: Callable, storage_guard: Callable) -> Dictionary:
	if _busy or not _current(lease, current_plan):
		return _fail("stale_plan")
	var selected := _validated_selection(plan)
	if selected.is_empty():
		return _fail("invalid_selection")
	var paths := {}
	var base := ProjectSettings.globalize_path(CACHE)
	for sha in selected["assets"]:
		var path := base.path_join(sha).path_join("blob.ok")
		var asset: Dictionary = selected["assets"][sha]
		if not _safe(base, storage_guard) or not _safe(path.get_base_dir(), storage_guard) or not _read_check(path, asset["size"], sha, storage_guard):
			return _fail("cached_blob_no_longer_valid")
		paths[sha] = path
	return {"ok": true, "lease": lease, "paths": paths} if _current(lease, current_plan) else _fail("stale_plan")
