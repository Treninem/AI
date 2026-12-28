class_name KnowledgeSourceRegistry
extends RefCounted

const REGISTRY_PATH := "user://knowledge/sources.json"
const REGISTRY_VERSION := 1
const HASH_CHUNK_BYTES := 1024 * 1024
const REGISTRY_TEMP := REGISTRY_PATH + ".tmp"
const REGISTRY_ORIGINAL := REGISTRY_PATH + ".write.original"
const REGISTRY_CORRUPT := REGISTRY_PATH + ".repair.corrupt"

# Each registry instance keeps a deep-copied read cache. The static generation
# invalidates sibling instances after any successful in-process write while
# size/mtime catches ordinary external/process changes. This avoids reparsing
# the whole registry for inspect -> mark -> stats sequences without changing the
# on-disk schema or allowing callers to mutate cached state before an atomic save.
static var _registry_write_generation := 0
var _cached_rows: Array = []
var _cache_size := -1
var _cache_mtime := -1
var _cache_generation := -1
var _cache_valid := false

static func invalidate_runtime_cache() -> void:
	_registry_write_generation += 1

func inspect_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "Файл не найден", "path": path}
	var fingerprint := _sha256_file(path)
	if fingerprint.is_empty():
		return {"ok": false, "error": "Не удалось вычислить SHA-256 источника", "path": path}
	var rows := _load_rows()
	var by_path := _find_path(rows, path)
	var by_hash := _find_hash(rows, fingerprint)
	var size := _file_size(path)
	var ext := path.get_extension().to_lower()
	var existing_revision := int(by_path.get("revision", 0)) if not by_path.is_empty() else 0
	var same_path_same_hash := not by_path.is_empty() and str(by_path.get("fingerprint_sha256", "")) == fingerprint
	var duplicate_of := str(by_hash.get("source", "")) if not by_hash.is_empty() else ""
	var existing_role := ""
	if not by_path.is_empty():
		existing_role = "canonical" if str(by_path.get("source", "")) == path else "alias"
	return {
		"ok": true,
		"path": path,
		"fingerprint_sha256": fingerprint,
		"size_bytes": size,
		"format": ext,
		"same_path_same_hash": same_path_same_hash,
		"duplicate": not by_hash.is_empty(),
		"duplicate_of": duplicate_of,
		"existing_source": by_path,
		"existing_role": existing_role,
		"matching_source": by_hash,
		"revision": maxi(1, existing_revision + (0 if same_path_same_hash else 1)),
		"source_id": _source_id(fingerprint)
	}

func register_duplicate(path: String, inspection: Dictionary, rebind_alias := false) -> Dictionary:
	var fingerprint := str(inspection.get("fingerprint_sha256", ""))
	if fingerprint.is_empty():
		return {"ok": false, "error": "Нет fingerprint для регистрации дубля"}
	var rows := _load_rows()
	var index := _find_hash_index(rows, fingerprint)
	if index < 0:
		return {"ok": false, "error": "Исходный источник для дубля не найден"}
	var row: Dictionary = rows[index]
	if rebind_alias:
		var previous_index := _find_path_index(rows, path)
		var previous: Dictionary = rows[previous_index] if previous_index >= 0 else {}
		var expected: Dictionary = inspection.get("existing_source", {})
		var previous_aliases: Array = previous.get("aliases", []) if previous.get("aliases", []) is Array else []
		if previous_index < 0 or previous_index == index or str(previous.get("source", "")) == path or path not in previous_aliases:
			return {"ok": false, "error": "Не удалось подтвердить предыдущую привязку копии источника"}
		if str(previous.get("source", "")) != str(expected.get("source", "")) or str(previous.get("fingerprint_sha256", "")) != str(expected.get("fingerprint_sha256", "")):
			return {"ok": false, "error": "Привязка копии источника изменилась во время импорта"}
		previous_aliases.erase(path)
		previous["aliases"] = previous_aliases
		previous["last_seen_at"] = Time.get_datetime_string_from_system(true)
		rows[previous_index] = previous
	var aliases: Array = row.get("aliases", []) if row.get("aliases", []) is Array else []
	if str(row.get("source", "")) != path and path not in aliases:
		aliases.append(path)
	row["aliases"] = aliases
	row["last_seen_at"] = Time.get_datetime_string_from_system(true)
	rows[index] = row
	if not _save_rows(rows):
		return {"ok": false, "error": "Не удалось сохранить alias источника"}
	return {
		"ok": true,
		"duplicate": true,
		"skipped": true,
		"source": row.get("source", path),
		"alias": path,
		"source_id": row.get("source_id", _source_id(fingerprint)),
		"fingerprint_sha256": fingerprint,
		"revision": row.get("revision", 1)
	}

func mark_imported(path: String, inspection: Dictionary, result: Dictionary, metadata: Dictionary = {}) -> Dictionary:
	var fingerprint := str(inspection.get("fingerprint_sha256", ""))
	if fingerprint.is_empty():
		return {"ok": false, "error": "Нет fingerprint импортированного источника"}
	var rows := _load_rows()
	var existing_index := _find_path_index(rows, path)
	var matching_index := _find_hash_index(rows, fingerprint)
	var now := Time.get_datetime_string_from_system(true)
	var row := {
		"source_id": str(inspection.get("source_id", _source_id(fingerprint))),
		"source": path,
		"aliases": [],
		"fingerprint_sha256": fingerprint,
		"format": str(inspection.get("format", path.get_extension().to_lower())),
		"size_bytes": int(inspection.get("size_bytes", _file_size(path))),
		"revision": int(inspection.get("revision", 1)),
		"chunks": int(result.get("chunks", 0)),
		"structured_records": int(result.get("records", result.get("structured_records", 0))),
		"kinds": result.get("routed", {}),
		"parser": str(metadata.get("imported_by", "knowledge_store")),
		"parser_version": str(metadata.get("parser_version", "1")),
		"status": "ready",
		"imported_at": now,
		"updated_at": now,
		"last_seen_at": now
	}
	if existing_index >= 0:
		var old: Dictionary = rows[existing_index]
		var old_hash := str(old.get("fingerprint_sha256", ""))
		var old_canonical := str(old.get("source", ""))
		if old_hash == fingerprint:
			row["source"] = old_canonical
			row["source_id"] = str(old.get("source_id", row["source_id"]))
			row["aliases"] = old.get("aliases", []) if old.get("aliases", []) is Array else []
			row["imported_at"] = str(old.get("imported_at", now))
			rows[existing_index] = row
		elif old_canonical == path:
			# Canonical file changed. Existing aliases were fingerprints of the old
			# bytes and must not silently follow this new revision.
			row["aliases"] = []
			row["imported_at"] = str(old.get("imported_at", now))
			rows[existing_index] = row
		else:
			# An alias/copy changed independently. Detach only that alias from the
			# old canonical source and create a new source for its new bytes.
			var aliases: Array = old.get("aliases", []) if old.get("aliases", []) is Array else []
			aliases.erase(path)
			old["aliases"] = aliases
			old["last_seen_at"] = now
			rows[existing_index] = old
			matching_index = _find_hash_index(rows, fingerprint)
			if matching_index >= 0:
				var canonical: Dictionary = rows[matching_index]
				var canonical_aliases: Array = canonical.get("aliases", []) if canonical.get("aliases", []) is Array else []
				if path != str(canonical.get("source", "")) and path not in canonical_aliases:
					canonical_aliases.append(path)
				canonical["aliases"] = canonical_aliases
				canonical["last_seen_at"] = now
				rows[matching_index] = canonical
				row = canonical
			else:
				rows.append(row)
	elif matching_index >= 0:
		# A byte-identical source should normally have been skipped before import.
		# If it reaches here, preserve one canonical row and register this path as an alias.
		var canonical: Dictionary = rows[matching_index]
		var aliases: Array = canonical.get("aliases", []) if canonical.get("aliases", []) is Array else []
		if path != str(canonical.get("source", "")) and path not in aliases:
			aliases.append(path)
		canonical["aliases"] = aliases
		canonical["last_seen_at"] = now
		rows[matching_index] = canonical
		row = canonical
	else:
		rows.append(row)
	if not _save_rows(rows):
		return {"ok": false, "error": "Не удалось сохранить реестр источников"}
	return {"ok": true, "record": row}

func remove_source(source: String) -> Dictionary:
	var rows := _load_rows()
	var removed := 0
	var aliases_removed := 0
	var out: Array = []
	for value in rows:
		if not value is Dictionary:
			continue
		var row: Dictionary = value
		var canonical := str(row.get("source", ""))
		var aliases: Array = row.get("aliases", []) if row.get("aliases", []) is Array else []
		if canonical == source:
			removed += 1
			continue
		if source in aliases:
			aliases.erase(source)
			row["aliases"] = aliases
			row["last_seen_at"] = Time.get_datetime_string_from_system(true)
			aliases_removed += 1
		out.append(row)
	var ok := _save_rows(out)
	return {
		"ok": ok,
		"source": source,
		"removed": removed,
		"aliases_removed": aliases_removed,
		"canonical_preserved": aliases_removed > 0 and removed == 0
	}

func sources() -> Array:
	return _load_rows().duplicate(true)

func record_for_source(source: String) -> Dictionary:
	var rows := _load_rows()
	return _find_path(rows, source)

func canonical_source(source: String) -> String:
	var row := record_for_source(source)
	return str(row.get("source", source)) if not row.is_empty() else source

func stats() -> Dictionary:
	var rows := _load_rows()
	var aliases := 0
	var revisions := 0
	for value in rows:
		if not value is Dictionary:
			continue
		var row: Dictionary = value
		var row_aliases = row.get("aliases", [])
		if row_aliases is Array:
			aliases += row_aliases.size()
		revisions += maxi(1, int(row.get("revision", 1)))
	return {
		"sources": rows.size(),
		"aliases": aliases,
		"revisions_total": revisions,
		"bytes": _file_size(REGISTRY_PATH),
		"path": REGISTRY_PATH
	}

func _find_path(rows: Array, path: String) -> Dictionary:
	var index := _find_path_index(rows, path)
	return rows[index] if index >= 0 and rows[index] is Dictionary else {}

func _find_path_index(rows: Array, path: String) -> int:
	for i in range(rows.size()):
		if not rows[i] is Dictionary:
			continue
		var row: Dictionary = rows[i]
		if str(row.get("source", "")) == path:
			return i
		var aliases = row.get("aliases", [])
		if aliases is Array and path in aliases:
			return i
	return -1

func _find_hash(rows: Array, fingerprint: String) -> Dictionary:
	var index := _find_hash_index(rows, fingerprint)
	return rows[index] if index >= 0 and rows[index] is Dictionary else {}

func _find_hash_index(rows: Array, fingerprint: String) -> int:
	for i in range(rows.size()):
		if rows[i] is Dictionary and str(rows[i].get("fingerprint_sha256", "")) == fingerprint:
			return i
	return -1

func _source_id(fingerprint: String) -> String:
	return "src_" + fingerprint.substr(0, mini(24, fingerprint.length()))

func _sha256_file(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		file.close()
		return ""
	while file.get_position() < file.get_length():
		var remaining := file.get_length() - file.get_position()
		if ctx.update(file.get_buffer(mini(HASH_CHUNK_BYTES, remaining))) != OK:
			file.close()
			return ""
	file.close()
	return ctx.finish().hex_encode().to_lower()

func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	var size := file.get_length()
	file.close()
	return size

func _load_rows() -> Array:
	var repaired := _repair_interrupted_save()
	var active_path := REGISTRY_PATH
	if not repaired and not _valid_registry_file(active_path) and _valid_registry_file(REGISTRY_ORIGINAL):
		# The committed original is still readable even if recovery is blocked.
		# Writes remain fail-closed; do not cache it as the canonical target.
		active_path = REGISTRY_ORIGINAL
	if not FileAccess.file_exists(active_path):
		_remember_cache([], 0, 0)
		return []
	var size := _file_size(active_path)
	var mtime := int(FileAccess.get_modified_time(active_path))
	if active_path == REGISTRY_PATH and _cache_valid and _cache_generation == _registry_write_generation and size == _cache_size and mtime == _cache_mtime:
		return _cached_rows.duplicate(true)
	var file := FileAccess.open(active_path, FileAccess.READ)
	if file == null:
		_cache_valid = false
		return []
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		_cache_valid = false
		return []
	var rows = parsed.get("sources", [])
	if not rows is Array:
		rows = []
	if active_path == REGISTRY_PATH:
		_remember_cache(rows, size, mtime)
	else:
		_cache_valid = false
		_cached_rows = rows.duplicate(true)
	return rows.duplicate(true)

func _remember_cache(rows: Array, size: int, mtime: int) -> void:
	_cached_rows = rows.duplicate(true)
	_cache_size = size
	_cache_mtime = mtime
	_cache_generation = _registry_write_generation
	_cache_valid = true

func _save_rows(rows: Array) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(REGISTRY_PATH.get_base_dir()))
	if not _repair_interrupted_save():
		_cache_valid = false
		return false
	_remove_if_exists(REGISTRY_TEMP)
	var file := FileAccess.open(REGISTRY_TEMP, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({
		"schema_version": REGISTRY_VERSION,
		"updated_at": Time.get_datetime_string_from_system(true),
		"sources": rows
	}, "  "))
	file.flush()
	var write_error := file.get_error()
	file.close()
	# Never promote a partial/truncated registry. Disk-full and interrupted writes
	# must fail before the last committed target is moved out of the way.
	if write_error != OK or not _valid_registry_file(REGISTRY_TEMP):
		_remove_if_exists(REGISTRY_TEMP)
		_cache_valid = false
		return false
	if not _replace_registry_file():
		_cache_valid = false
		return false
	_registry_write_generation += 1
	_remember_cache(rows, _file_size(REGISTRY_PATH), int(FileAccess.get_modified_time(REGISTRY_PATH)))
	return true

func _replace_registry_file() -> bool:
	var target_abs := ProjectSettings.globalize_path(REGISTRY_PATH)
	var temp_abs := ProjectSettings.globalize_path(REGISTRY_TEMP)
	var original_abs := ProjectSettings.globalize_path(REGISTRY_ORIGINAL)
	if not FileAccess.file_exists(REGISTRY_TEMP):
		return false
	# Defensive second gate for callers/recovery probes that reach replacement
	# directly. A malformed temp can never replace the last committed registry.
	if not _valid_registry_file(REGISTRY_TEMP):
		_remove_if_exists(REGISTRY_TEMP)
		return false
	if FileAccess.file_exists(REGISTRY_PATH):
		if DirAccess.rename_absolute(target_abs, original_abs) != OK:
			_remove_if_exists(REGISTRY_TEMP)
			return false
	if DirAccess.rename_absolute(temp_abs, target_abs) != OK:
		if FileAccess.file_exists(REGISTRY_ORIGINAL) and not FileAccess.file_exists(REGISTRY_PATH):
			DirAccess.rename_absolute(original_abs, target_abs)
		return false
	# The new target is committed. A crash before this cleanup is repaired on the
	# next read/save by keeping target and deleting the stale original.
	_remove_if_exists(REGISTRY_ORIGINAL)
	return true

func _repair_interrupted_save() -> bool:
	var target_exists := FileAccess.file_exists(REGISTRY_PATH)
	var original_exists := FileAccess.file_exists(REGISTRY_ORIGINAL)
	var temp_exists := FileAccess.file_exists(REGISTRY_TEMP)
	var target_abs := ProjectSettings.globalize_path(REGISTRY_PATH)
	var original_abs := ProjectSettings.globalize_path(REGISTRY_ORIGINAL)
	var temp_abs := ProjectSettings.globalize_path(REGISTRY_TEMP)

	if original_exists:
		if target_exists and _valid_registry_file(REGISTRY_PATH):
			# Only a validated target proves replacement committed.
			if DirAccess.remove_absolute(original_abs) != OK:
				return false
		else:
			# Preserve the last committed original and the malformed target.
			# Never overwrite evidence from an earlier repair.
			if not _valid_registry_file(REGISTRY_ORIGINAL):
				return false
			if target_exists:
				var corrupt_abs := ProjectSettings.globalize_path(REGISTRY_CORRUPT)
				if FileAccess.file_exists(REGISTRY_CORRUPT) or DirAccess.dir_exists_absolute(corrupt_abs):
					return false
				if DirAccess.rename_absolute(target_abs, corrupt_abs) != OK:
					return false
			# If restoring fails, the original and archived damaged target stay
			# intact; a missing target is recoverable on the next attempt.
			if DirAccess.rename_absolute(original_abs, target_abs) != OK:
				return false
			target_exists = true
			invalidate_runtime_cache()

	if temp_exists:
		if target_exists:
			if DirAccess.remove_absolute(temp_abs) != OK:
				return false
		elif _valid_registry_file(REGISTRY_TEMP):
			# First-ever registry write may have completed the temp file but crashed
			# just before rename. A fully parseable temp is safe to promote.
			if DirAccess.rename_absolute(temp_abs, target_abs) != OK:
				return false
			target_exists = true
			invalidate_runtime_cache()
		else:
			# Never promote a truncated registry. There was no committed registry yet.
			if DirAccess.remove_absolute(temp_abs) != OK:
				return false

	if target_exists and not _valid_registry_file(REGISTRY_PATH):
		# A malformed canonical registry is not evidence of an empty registry.
		return false
	return true

func _valid_registry_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed is Dictionary and parsed.get("sources", null) is Array

func _remove_if_exists(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return true
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK
