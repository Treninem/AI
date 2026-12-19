extends RefCounted
## Pure only: call after verifying the original latest stable JSON signature.
## The proof comes from pinned NTFS reads, not from release JSON or user input.
const Plan = preload("res://update/windows_component_plan.gd")
const SCHEMA := "trenvoq.windows.managed.v2"
const LAYOUT := "trenvoq.windows.managed-core.v1"
const ROOT_URL := "https://github.com/Treninem/AI/releases/download/"
const MIN_COMPATIBLE := "1.5.0.5"
const CHUNK_BYTES := 16 * 1024 * 1024
const MAX_TOTAL := 272 * 1024 * 1024
const MAX_CACHE_ROWS := 64
const APP := "AuroraFox.exe"
const POLICY := {APP: 256 * 1024 * 1024, "api/install_api.ps1": 8 * 1024 * 1024, "computer/install_computer.ps1": 8 * 1024 * 1024}

static func _refusal(reason: String) -> Dictionary:
	return {"action": "manual_required", "reason": reason}

static func _exact_keys(value: Variant, keys: Array) -> bool:
	if not value is Dictionary or value.size() != keys.size():
		return false
	for key in keys:
		if not value.has(key):
			return false
	return true

static func _positive_size(raw: Variant, bound: int) -> int:
	return Plan._size(raw, bound)

static func _approve_transport(hash: String, raw: Variant, bytes: int, latest: Array) -> Dictionary:
	if not _exact_keys(raw, ["release_ref", "parts"]) or not raw["release_ref"] is String or not raw["parts"] is Array:
		return {}
	var ref: String = raw["release_ref"]
	if not ref.begins_with("v"):
		return {}
	var ref_version := Plan._version(ref.substr(1))
	if ref_version.is_empty() or Plan._forward(latest, ref_version):
		return {}
	var parts: Array = raw["parts"]
	var expected_count := ceili(float(bytes) / float(CHUNK_BYTES))
	if parts.size() != expected_count:
		return {}
	var selected: Array = []
	var remain := bytes
	for i in range(parts.size()):
		var part: Variant = parts[i]
		var name := "tq-v2-%s.part-%03d" % [hash, i]
		if not _exact_keys(part, ["name", "url", "size", "sha256"]) or part["name"] != name or part["url"] != ROOT_URL + ref + "/" + name:
			return {}
		var size := _positive_size(part["size"], CHUNK_BYTES)
		if size != mini(remain, CHUNK_BYTES) or not Plan._hex(part["sha256"], 64):
			return {}
		if parts.size() == 1 and part["sha256"] != hash:
			return {}
		selected.append({"name": name, "url": part["url"], "size": size, "sha256": part["sha256"]})
		remain -= size
	return {"sha256": hash, "size": bytes, "release_ref": ref, "parts": selected} if remain == 0 else {}

static func plan_verified_latest(verified_feed: Dictionary, local_proof: Dictionary) -> Dictionary:
	# No legacy EXE/full-package fallback: an unsupported v2/latest is a refusal.
	var d: Variant = verified_feed.get("windows_managed")
	if not _exact_keys(d, ["schema", "target_version", "target_commit", "min_compatible_version", "layout", "managed_files", "blobs"]) or d["schema"] != SCHEMA or d["layout"] != LAYOUT:
		return _refusal("unsupported_managed_schema_or_layout")
	if verified_feed.get("channel") != "stable" or d["target_version"] != verified_feed.get("version") or not Plan._hex(d["target_commit"], 40):
		return _refusal("not_exact_stable_latest")
	var latest := Plan._version(d["target_version"])
	var installed := Plan._version(local_proof.get("version"))
	var minimum := Plan._version(d["min_compatible_version"])
	if latest.is_empty() or installed.is_empty() or minimum.is_empty() or not Plan._forward(installed, latest) or Plan._forward(installed, minimum) or Plan._forward(minimum, Plan._version(MIN_COMPATIBLE)):
		return _refusal("unsupported_installed_version")
	if local_proof.get("layout") != LAYOUT or local_proof.get("component_capable") != true or local_proof.get("reparse_free") != true:
		return _refusal("unsafe_local_proof")
	var targets: Variant = d["managed_files"]
	var listed_blobs: Variant = d["blobs"]
	var disk: Variant = local_proof.get("files")
	var cache: Variant = local_proof.get("verified_cache", {})
	if not targets is Array or targets.size() != POLICY.size() or not listed_blobs is Dictionary or listed_blobs.size() > POLICY.size() or not disk is Array or disk.size() != targets.size() or not cache is Dictionary or cache.size() > MAX_CACHE_ROWS:
		return _refusal("invalid_inventory_shape")
	var rows := {}
	var transport := {}
	var total := 0
	for row in targets:
		if not _exact_keys(row, ["path", "size", "sha256"]) or not row["path"] is String or not POLICY.has(row["path"]) or rows.has(row["path"]) or not Plan._hex(row["sha256"], 64):
			return _refusal("unknown_duplicate_or_invalid_managed_path")
		var path: String = row["path"]
		var sha: String = row["sha256"]
		var size := _positive_size(row["size"], POLICY[path])
		total += size
		if size <= 0 or total > MAX_TOTAL:
			return _refusal("managed_size_limit")
		if transport.has(sha):
			if transport[sha]["size"] != size:
				return _refusal("inconsistent_content_size")
		else:
			var bound := _approve_transport(sha, listed_blobs.get(sha), size, latest)
			if bound.is_empty():
				return _refusal("invalid_content_reference")
			transport[sha] = bound
		rows[path] = {"path": path, "sha256": sha, "size": size}
	if transport.size() != listed_blobs.size():
		return _refusal("unused_blob")
	var observed := {}
	var reusable_by_sha := {}
	for row in disk:
		if not row is Dictionary or not row.get("path") is String or not rows.has(row["path"]) or observed.has(row["path"]):
			return _refusal("unknown_or_duplicate_local_path")
		var path: String = row["path"]
		var state: Variant = row.get("state")
		if state == "missing" and _exact_keys(row, ["path", "state"]) and path != APP:
			observed[path] = row.duplicate()
		elif state == "present" and _exact_keys(row, ["path", "state", "size", "sha256"]) and Plan._hex(row["sha256"], 64):
			var size := _positive_size(row["size"], POLICY[path])
			if size < 0 or (path == APP and size == 0):
				return _refusal("invalid_local_size")
			observed[path] = {"path": path, "state": state, "size": size, "sha256": row["sha256"]}
			if transport.has(row["sha256"]) and transport[row["sha256"]]["size"] == size:
				if not reusable_by_sha.has(row["sha256"]) or path < str(reusable_by_sha[row["sha256"]]):
					reusable_by_sha[row["sha256"]] = path
		else:
			return _refusal("local_read_error_or_invalid_installed_exe")
	# The executable embeds the active version; a forward version must change it.
	if observed[APP].get("sha256") == rows[APP]["sha256"]:
		return _refusal("forward_executable_must_change")
	var changes: Array = []
	var reuse: Array = []
	var downloads := {}
	var bytes := 0
	var paths := rows.keys()
	paths.sort()
	for path in paths:
		var want: Dictionary = rows[path]
		var have: Dictionary = observed[path]
		var sha: String = want["sha256"]
		if have.get("size") == want["size"] and have.get("sha256") == sha:
			reuse.append(want)
			continue
		var witness := {}
		if reusable_by_sha.has(sha):
			witness = {"kind": "managed", "path": reusable_by_sha[sha], "sha256": sha}
		elif _positive_size(cache.get(sha), POLICY[path]) == want["size"]:
			witness = {"kind": "cache", "sha256": sha}
		else:
			witness = {"kind": "download", "sha256": sha}
			if not downloads.has(sha):
				downloads[sha] = transport[sha]
				bytes += want["size"]
		changes.append({"expected_local": have, "target": want, "source": witness})
	return {"action": "managed_direct" if not changes.is_empty() else "already_matches", "latest": d["target_version"],
		"target_commit": d["target_commit"], "base": local_proof["version"], "layout": LAYOUT, "reuse": reuse,
		"changes": changes, "downloads": downloads, "download_bytes": bytes, "model_bytes": 0}
