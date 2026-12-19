extends SceneTree
const D = preload("res://update/windows_managed_blob_cache.gd")
const V = preload("res://update/windows_managed_latest_plan.gd")
var lease := "a".repeat(64)
var first := PackedByteArray()
var second := PackedByteArray([10, 11, 12, 13, 14, 15, 16])
var requests: Array = []
var data_by_name := {}
var drop := true
var drift := false

func _sha(data: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	return h.finish().hex_encode()

func _is_current(value: String) -> bool:
	return value == lease

func _guard(path: String) -> bool:
	var root := ProjectSettings.globalize_path("user://updates")
	return (path == root or path.begins_with(root + "/")) and not path.contains("..")

func _plan(parts: Array, whole: String, ref: String) -> Dictionary:
	var rows: Array = []
	var bytes := 0
	for i in range(parts.size()):
		var data: PackedByteArray = parts[i]
		var name := "tq-v2-%s.part-%03d" % [whole, i]
		rows.append({"name": name, "url": V.ROOT_URL + ref + "/" + name, "size": data.size(), "sha256": _sha(data)})
		data_by_name[name] = data
		bytes += data.size()
	return {"action": "managed_direct", "latest": "1.5.0.99", "model_bytes": 0, "download_bytes": bytes,
		"changes": [{"target": {"path": V.APP, "size": bytes, "sha256": whole}, "source": {"kind":"download", "sha256":whole}}],
		"downloads": {whole: {"sha256":whole, "size":bytes, "release_ref":ref, "parts":rows}}}

func _transfer(part: Dictionary, path: String) -> Dictionary:
	var data: PackedByteArray = data_by_name[part["name"]]
	var had := FileAccess.file_exists(path)
	var f := FileAccess.open(path, FileAccess.READ_WRITE if had else FileAccess.WRITE)
	var offset := f.get_length()
	f.seek_end()
	requests.append([part["name"], offset, part["url"]])
	var cut := data.size()
	if drop and data.size() == second.size():
		cut = 3
		drop = false
	f.store_buffer(data.slice(offset, cut))
	f.close()
	await process_frame
	if drift:
		lease = "c".repeat(64)
	return {"ok": cut == data.size()}

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	first.resize(V.CHUNK_BYTES)
	first.fill(17)
	var all := first + second
	var digest := _sha(all)
	var p := _plan([first, second], digest, "v1.5.0.6")
	var handoff_token := lease
	var flags := OS.get_cmdline_user_args()
	if "--resume-only" in flags:
		drop = false
		var resumed := D.new()
		var result := await resumed.obtain(p, lease, _is_current, _transfer, _guard)
		var resumed_ok: bool = result.get("ok", false) and requests.size() == 1 and requests[0][1] == 3 and resumed.verified_for_stage(p, lease, _is_current, _guard).get("ok", false)
		print("WINDOWS_MANAGED_BLOB_RESTART_OK requests=1 range_offset=3" if resumed_ok else "WINDOWS_MANAGED_BLOB_RESTART_FAIL")
		quit(0 if resumed_ok else 1)
		return
	var broken := await D.new().obtain(p, lease, _is_current, _transfer, _guard)
	var ok: bool = not broken.get("ok", true) and broken.get("reason") == "part_interrupted" and requests.size() == 2
	if "--drop-only" in flags:
		print("WINDOWS_MANAGED_BLOB_DROP_OK persisted=true" if ok else "WINDOWS_MANAGED_BLOB_DROP_FAIL")
		quit(0 if ok else 1)
		return
	var fresh := D.new()
	var result := await fresh.obtain(p, lease, _is_current, _transfer, _guard)
	ok = ok and result.get("ok", false) and requests.size() == 3 and requests[-1][1] == 3
	ok = ok and requests[0][2].contains("/v1.5.0.6/") and fresh.verified_for_stage(p, lease, _is_current, _guard).get("ok", false)
	var committed_path: String = result["paths"][digest]
	var folder := committed_path.get_base_dir()
	# The unrelated file is not touched even on rebuild or validation failures.
	var note := folder.path_join("unrelated.txt")
	var f := FileAccess.open(note, FileAccess.WRITE)
	f.store_string("fixture sentinel")
	f.close()
	f = FileAccess.open(committed_path, FileAccess.READ_WRITE)
	f.store_8(99)
	f.close()
	ok = ok and not fresh.verified_for_stage(p, lease, _is_current, _guard).get("ok", true)
	result = await fresh.obtain(p, lease, _is_current, _transfer, _guard)
	ok = ok and result.get("ok", false) and requests.size() == 3
	DirAccess.remove_absolute(committed_path)
	f = FileAccess.open(folder.path_join("p-000.ok"), FileAccess.READ_WRITE)
	f.store_8(99)
	f.close()
	result = await D.new().obtain(p, lease, _is_current, _transfer, _guard)
	ok = ok and result.get("ok", false) and requests.size() == 4 and requests[-1][1] == 0
	ok = ok and FileAccess.get_file_as_string(note) == "fixture sentinel"
	DirAccess.remove_absolute(committed_path)
	var wrong := await D.new().obtain(_plan([first, second], "f".repeat(64), "v1.5.0.99"), lease, _is_current, _transfer, _guard)
	ok = ok and not wrong.get("ok", true) and wrong.get("reason") == "whole_digest_mismatch_or_stale" and not wrong.has("paths")
	var small := PackedByteArray([99, 98])
	var fresh_plan := _plan([small], _sha(small), "v1.5.0.99")
	drift = true
	var stale := await D.new().obtain(fresh_plan, handoff_token, _is_current, _transfer, _guard)
	ok = ok and not stale.get("ok", true) and stale.get("reason") == "stale_plan" and not stale.has("paths")
	ok = ok and not D.new().verified_for_stage(p, handoff_token, _is_current, _guard).get("ok", true)
	var fake := p.duplicate(true)
	fake["downloads"]["b".repeat(64)] = p["downloads"][digest]
	var before := requests.size()
	fake = await D.new().obtain(fake, lease, _is_current, _transfer, _guard)
	ok = ok and fake.get("reason") == "invalid_selection" and requests.size() == before
	print("WINDOWS_MANAGED_BLOB_CACHE_OK restart=true range_offset=3 corrupt_chunk=true wrong_whole=true stale_rejected=true" if ok else "WINDOWS_MANAGED_BLOB_CACHE_FAIL")
	quit(0 if ok else 1)
