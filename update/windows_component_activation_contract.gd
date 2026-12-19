extends RefCounted
## Pure activation and recovery contract; no mutation or process launch. Recheck
## paths/files and absences at execution, under trusted updater ownership and a
## durable transaction journal. "Absent" must be observed, never inferred.
const Planner := preload("res://update/windows_component_plan.gd")

static func _hold(reason: String) -> Dictionary:
	return {"ok": false, "action": "hold_for_recovery", "reason": reason}

static func _protected(path: String) -> bool:
	for part in path.to_lower().split("/"):
		if part.begins_with("unins") or part in ["userdata", "user_data", "profile", "profiles", "updates", "logs", "core_runtime"]:
			return true
	return path.to_lower().ends_with(".gguf")

static func _map(rows: Array) -> Dictionary:
	var out := {}
	for row in rows:
		out[row["path"]] = row
	return out

static func _cross_names_safe(a: Dictionary, b: Dictionary) -> bool:
	# Block directory-ancestor and case-only transitions even if each signed
	# inventory independently validates. In-place activation never renames a
	# directory, because unrelated files may live in it.
	var names := {}
	for table in [a, b]:
		for path: String in table:
			var parts := path.split("/")
			var prefix := ""
			for i in range(parts.size()):
				prefix += ("/" if not prefix.is_empty() else "") + parts[i]
				var key := prefix.to_lower()
				var identity := [prefix, i == parts.size() - 1]
				if names.has(key) and names[key] != identity:
					return false
				names[key] = identity
	return true

static func prepare(signed: Dictionary, installed: Dictionary, verified_stage: Dictionary, allowed_app_paths: Array, target_version: String) -> Dictionary:
	var delta := Planner.plan(signed, installed, target_version)
	if delta.get("mode") != "components":
		return _hold("component_plan_unavailable")
	if verified_stage.get("ok") != true or verified_stage.get("phase") != "VerifyStaging" or Planner.inventory_sha256(verified_stage.get("files")) != delta["target_inventory_sha256"]:
		return _hold("exact_staging_proof_required")
	var old := _map(installed["files"])
	var target := _map(signed["files"])
	if not _cross_names_safe(old, target):
		return _hold("cross_version_path_collision")
	var scope := {}
	for path in allowed_app_paths:
		if not path is String or _protected(path) or scope.has(path) or not (old.has(path) or target.has(path)):
			return _hold("invalid_signed_app_scope")
		scope[path] = true
	var changes: Array = []
	for row: Dictionary in delta["changed"]:
		var path: String = row["path"]
		if not scope.has(path):
			return _hold("unsigned_or_protected_change")
		var before: Dictionary = old.get(path, {})
		changes.append({
			"kind": "add" if before.is_empty() else "replace", "path": path,
			"old_sha256": before.get("sha256", ""), "new_sha256": row["sha256"],
			"old_bytes": before.get("size", -1), "new_bytes": row["size"],
		})
	for path: String in delta["delete"]:
		if not scope.has(path):
			return _hold("unsigned_or_protected_removal")
		changes.append({"kind": "remove", "path": path, "old_sha256": old[path]["sha256"], "new_sha256": "", "old_bytes": old[path]["size"], "new_bytes": -1})
	return {
		"ok": true, "mode": "managed_files_only", "base_version": installed["version"],
		"target_version": target_version, "target_commit": signed["target_commit"],
		"base_inventory_sha256": delta["base_inventory_sha256"], "target_inventory_sha256": delta["target_inventory_sha256"],
		"operations": changes, "untouched_outside_operations": true,
	}

static func _valid_observed_hash(value: Variant) -> bool:
	# "" means verified absent; null/missing means uncertainty, not absence.
	if not value is String:
		return false
	if value.is_empty():
		return true
	if value.length() != 64:
		return false
	for c in value:
		if not "0123456789abcdef".contains(c):
			return false
	return true

static func rollback(plan: Dictionary, observation: Dictionary) -> Dictionary:
	# Read-only classifier. It operates only on a previously verified prepared
	# plan recovered from a protected journal. The executor must verify the
	# observations again before the exact non-clobber moves, never use fallback
	# replace/delete, and retry classification after any interrupted operation.
	if plan.get("ok") != true or plan.get("mode") != "managed_files_only" or not plan.get("operations") is Array:
		return _hold("verified_journal_required")
	var operations: Array = plan["operations"]
	if operations.is_empty() or observation.size() != operations.size():
		return _hold("complete_observation_required")
	var moves: Array = []
	for i in range(operations.size() - 1, -1, -1):
		var op: Dictionary = operations[i]
		var path: String = op["path"]
		var obs: Variant = observation.get(path)
		if _protected(path) or not obs is Dictionary or obs.size() != 2 or not _valid_observed_hash(obs.get("live")) or not _valid_observed_hash(obs.get("backup")):
			return _hold("unexpected_or_missing_observation")
		var live: String = obs["live"]
		var backup: String = obs["backup"]
		var before: String = op["old_sha256"]
		var after: String = op["new_sha256"]
		if live == before and backup.is_empty():
			continue
		if op["kind"] == "add" and before.is_empty() and not after.is_empty() and live == after and backup.is_empty():
			moves.append({"op": "quarantine_new_no_clobber", "path": path, "expected_sha256": after})
			continue
		if not before.is_empty() and backup == before and (live.is_empty() or (op["kind"] == "replace" and live == after)):
			if not live.is_empty():
				moves.append({"op": "quarantine_new_no_clobber", "path": path, "expected_sha256": after})
			moves.append({"op": "restore_old_no_clobber", "path": path, "expected_sha256": before})
			continue
		return _hold("observed_files_do_not_match_transaction")
	return {"ok": true, "mode": "rollback_managed_only", "moves": moves}
