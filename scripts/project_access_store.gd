class_name ProjectAccessStore
extends Node

const PATH := "user://trusted_projects.json"

var roots: Array[String] = []

func _ready() -> void:
	_load()

# Only the explicitly selected root changes persisted permissions. Preserve all
# existing records including currently unavailable directories.
func add_root(path: String) -> bool:
	var normalized := normalize(path)
	if normalized.is_empty() or not DirAccess.dir_exists_absolute(normalized): return false
	var snapshot := _read_roots()
	if not bool(snapshot.get("ok", false)): return false
	var records: Array = snapshot["records"]
	var exists := false
	for record in records:
		if _key(str(record)) == _key(normalized): exists = true
	if not exists:
		records.append(normalized)
		if _persist_roots(records) != OK: return false
	if not is_trusted_root(normalized): roots.append(normalized)
	return true

func remove_root(path: String) -> bool:
	var key := _key(path)
	if key.is_empty(): return false
	var snapshot := _read_roots()
	if not bool(snapshot.get("ok", false)): return false
	var records: Array = snapshot["records"]
	for i in range(records.size() - 1, -1, -1):
		if _key(str(records[i])) == key: records.remove_at(i)
	if _persist_roots(records) != OK: return false
	for i in range(roots.size() - 1, -1, -1):
		if _key(roots[i]) == key: roots.remove_at(i)
	return true

func is_trusted_root(path: String) -> bool:
	var key := _key(normalize(path))
	if key.is_empty(): return false
	for root in roots:
		if _key(root) == key: return true
	return false

func all_roots() -> Array[String]:
	return roots.duplicate()

func normalize(path: String) -> String:
	var p := path.strip_edges().replace("\\", "/")
	if p.begins_with("res://") or p.begins_with("user://"):
		p = ProjectSettings.globalize_path(p).replace("\\", "/")
	while p.ends_with("/") and p.length() > 3: p = p.trim_suffix("/")
	return p

func _key(path: String) -> String:
	var value := normalize(path)
	return value.to_lower() if OS.get_name() == "Windows" else value

func _store_path() -> String:
	return PATH

func _read_roots() -> Dictionary:
	var path := _store_path()
	if not FileAccess.file_exists(path):
		return {"ok": true, "records": []}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null: return {"ok": false}
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if not parsed is Array: return {"ok": false}
	for record in parsed:
		if not record is String: return {"ok": false}
	return {"ok": true, "records": parsed}

func _load() -> void:
	var snapshot := _read_roots()
	if not bool(snapshot.get("ok", false)): return
	var loaded: Array[String] = []
	for item in snapshot["records"]:
		var normalized := normalize(str(item))
		if not normalized.is_empty() and DirAccess.dir_exists_absolute(normalized): loaded.append(normalized)
	roots = loaded

func _persist_roots(records: Array) -> Error:
	var path := _store_path()
	var temporary := path + ".%d.tmp" % Time.get_ticks_usec()
	var f := FileAccess.open(temporary, FileAccess.WRITE)
	if f == null: return FileAccess.get_open_error()
	f.store_string(JSON.stringify(records, "  "))
	f.flush()
	var error := f.get_error()
	f.close()
	if error == OK:
		var check = JSON.parse_string(FileAccess.get_file_as_string(temporary))
		if check != records: error = ERR_FILE_CORRUPT
	if error == OK:
		error = DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path))
	if error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary))
	return error
