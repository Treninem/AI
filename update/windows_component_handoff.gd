extends RefCounted
## Frozen request for the trusted, packaged Windows component helper.
## This does not bypass the updater's published-signature and inventory gates.
const Plan = preload("res://update/windows_component_plan.gd")
const SCRIPTS := ["windows_component_apply_job.ps1", "windows_component_replace.ps1",
	"windows_component_stage.ps1", "windows_component_inventory.ps1"]
const APP := "AuroraFox.exe"

static func make_request(selection: Dictionary, manifest_digest: String, nonce: String) -> Dictionary:
	if not Plan._hex(manifest_digest, 64) or not Plan._hex(nonce, 64):
		return {}
	var plan: Variant = selection.get("windows_component_plan")
	var descriptor: Variant = selection.get("windows_component_recipe")
	var base: Variant = selection.get("windows_component_base_files")
	var asset: Variant = selection.get("selected_asset")
	if not plan is Dictionary or plan.get("mode") != "components" or not descriptor is Dictionary or not base is Array or not asset is Dictionary:
		return {}
	var changed: Variant = plan.get("changed")
	if not changed is Array or changed.size() != 1 or not changed[0] is Dictionary or changed[0].get("path") != APP or not plan.get("delete", []).is_empty():
		return {}
	var old := {}
	for p in base:
		if p is Dictionary and p.get("path") == APP and old.is_empty():
			old = p
	var from: Variant = descriptor.get("base_version")
	var to: Variant = descriptor.get("target_version")
	var older := Plan._version(from)
	var newer := Plan._version(to)
	var package_size := Plan._size(asset.get("size"), Plan.MAX_TOTAL_BYTES)
	var old_size := Plan._size(old.get("size"), Plan.MAX_FILE_BYTES)
	var new_size := Plan._size(changed[0].get("size"), Plan.MAX_FILE_BYTES)
	if older.is_empty() or newer.is_empty() or not Plan._forward(older, newer) or selection.get("version") != to or package_size <= 0 or old_size <= 0 or new_size <= 0:
		return {}
	if not Plan._hex(asset.get("sha256"), 64) or asset.get("sha256") != plan.get("expected_overlay_sha256") or package_size != plan.get("expected_overlay_bytes") or not Plan._hex(old.get("sha256"), 64) or not Plan._hex(changed[0].get("sha256"), 64) or old.get("sha256") == changed[0].get("sha256"):
		return {}
	return {"job_nonce": nonce, "package_sha256": asset["sha256"], "package_bytes": package_size,
		"spec": {"manifest_sha256": manifest_digest, "base_version": from, "target_version": to, "nonce": nonce,
			"old_sha256": old["sha256"], "old_bytes": old_size, "new_sha256": changed[0]["sha256"], "new_bytes": new_size}}

static func start(job: Dictionary, archive: String, signed_input: PackedByteArray) -> Dictionary:
	if OS.get_name() != "Windows" or OS.has_feature("editor") or job.is_empty():
		return {}
	var install := OS.get_executable_path().get_base_dir().replace("/", "\\")
	var sys := OS.get_environment("SystemRoot").replace("\\", "/")
	var shell := sys.path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	if not sys.is_absolute_path() or not FileAccess.file_exists(shell):
		return {}
	var nonce := str(job.get("job_nonce", ""))
	if not Plan._hex(nonce, 64):
		return {}
	var parent := activation_parent_for_local_appdata(OS.get_environment("LOCALAPPDATA"))
	if parent.is_empty() or not _ensure_unlinked_directory_path(parent):
		return {}
	var root := parent.path_join(nonce)
	if DirAccess.make_dir_absolute(root) != OK or not _ensure_unlinked_directory_path(root):
		return {}
	for name: String in SCRIPTS:
		var contents := FileAccess.get_file_as_string("res://update/" + name)
		if not _write_text(root.path_join(name), contents):
			return {}
	if not _write_text(root.path_join("activate.json"), JSON.stringify(job)) or DirAccess.copy_absolute(archive, root.path_join("overlay.zip")) != OK:
		return {}
	if signed_input.is_empty() or signed_input.size() > 8400000:
		return {}
	var input := FileAccess.open(root.path_join("signed-input.bin"), FileAccess.WRITE)
	if input == null:
		return {}
	input.store_buffer(signed_input)
	input.flush()
	var written := input.get_error() == OK
	input.close()
	if not written:
		return {}
	var pid := OS.create_process(shell, PackedStringArray(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
		"-ExecutionPolicy", "Bypass", "-File", root.path_join("windows_component_apply_job.ps1"),
		"-InstallRoot", install, "-ParentPid", str(OS.get_process_id()), "-JobNonce", nonce]), false)
	if pid <= 0:
		return {}
	return {"pid": pid, "nonce": nonce, "job_root": root}

# User preferences and caches can be redirected. Keep executable activation
# inputs outside user://; the native helper still pins every component and
# still rejects all reparse points, aliases, and links.
static func activation_parent_for_local_appdata(raw: String) -> String:
	var clean := raw.replace("\\", "/").trim_suffix("/")
	if clean.length() < 4 or clean.substr(1, 2) != ":/":
		return ""
	var drive := clean.to_upper().unicode_at(0)
	if drive < 65 or drive > 90:
		return ""
	for part in clean.substr(3).split("/", true):
		if part.is_empty() or part == "." or part == ".." or part.contains(":") or part.ends_with(".") or part.ends_with(" "):
			return ""
	return clean.path_join("TRENVOQ_AI/updates/component-activation")

static func _ensure_unlinked_directory_path(path: String) -> bool:
	var cursor := path.substr(0, 3)
	for piece in path.substr(3).split("/", false):
		var parent := DirAccess.open(cursor)
		if parent == null or parent.is_link(piece):
			return false
		if not parent.dir_exists(piece) and parent.make_dir(piece) != OK:
			return false
		if parent.is_link(piece) or not parent.dir_exists(piece):
			return false
		cursor = cursor.path_join(piece)
	return true

static func _write_text(path: String, value: String) -> bool:
	if value.is_empty():
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(value)
	f.flush()
	var ok := f.get_error() == OK
	f.close()
	return ok

static func _signal(job: Dictionary, name: String) -> bool:
	if name not in ["owner-quit.json", "cancel-request.json"]:
		return false
	var nonce := str(job.get("nonce", ""))
	var pid := int(job.get("pid", -1))
	var parent := activation_parent_for_local_appdata(OS.get_environment("LOCALAPPDATA"))
	var root := str(job.get("job_root", ""))
	if parent.is_empty() or not Plan._hex(nonce, 64) or pid <= 0 or root != parent.path_join(nonce) or not DirAccess.dir_exists_absolute(root) or not _ensure_unlinked_directory_path(root):
		return false
	if FileAccess.file_exists(root.path_join(name)) or (name == "owner-quit.json" and FileAccess.file_exists(root.path_join("cancel-request.json"))):
		return false
	var path := root.path_join(name)
	var scratch := path + ".tmp"
	if FileAccess.file_exists(scratch) or not _write_text(scratch, JSON.stringify({"nonce": nonce, "pid": pid})):
		return false
	return DirAccess.rename_absolute(scratch, path) == OK

static func authorize_quit(job: Dictionary) -> bool:
	return ready(job) and _signal(job, "owner-quit.json")

static func cancel(job: Dictionary) -> bool:
	return _signal(job, "cancel-request.json")

static func ready(job: Dictionary) -> bool:
	return _read_signal(job, "ready-to-quit.json")

static func acknowledged(job: Dictionary) -> bool:
	return _read_signal(job, "owner-ack.json")

static func _read_signal(job: Dictionary, name: String) -> bool:
	var path := str(job.get("job_root", "")).path_join(name)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var text := f.get_as_text() if f.get_length() <= 8192 else ""
	f.close()
	var response: Variant = JSON.parse_string(text)
	return response is Dictionary and response.size() == 2 and response.get("nonce") == job.get("nonce") and response.get("pid") == job.get("pid")