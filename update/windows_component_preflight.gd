extends RefCounted
## Native local hash scan for a base recipe already authenticated by the normal
## manifest checker. Still does not decide when to enable update activation.
const Plan = preload("res://update/windows_component_plan.gd")
const BASE := "user://updates/component-scan"
const MAX_PERMIT_BYTES := 4194304
const MAX_PROOF_BYTES := MAX_PERMIT_BYTES + 1024
const DEADLINE_MSEC := 180000
const FILES := ["windows_component_inventory.ps1", "windows_component_scan_job.ps1", "permit.json", "proof.json"]

func scan(tree: SceneTree, recipe: Dictionary) -> Dictionary:
	if tree == null or OS.get_name() != "Windows" or OS.has_feature("editor") or recipe.get("action") != "verify_installed_inventory":
		return {}
	var input := _encode_rows(recipe.get("base_files"))
	if input.is_empty():
		return {}
	var nonce := Crypto.new().generate_random_bytes(32).hex_encode()
	if not Plan._hex(nonce, 64):
		return {}
	var job_root := ProjectSettings.globalize_path(BASE.path_join(nonce))
	if DirAccess.make_dir_recursive_absolute(job_root.get_base_dir()) != OK or DirAccess.make_dir_absolute(job_root) != OK:
		return {}
	var system_root := OS.get_environment("SystemRoot").replace("\\", "/")
	var install := OS.get_executable_path().get_base_dir().replace("/", "\\")
	var shell := system_root.path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	if not system_root.is_absolute_path() or not FileAccess.file_exists(shell):
		_cleanup(job_root)
		return {}
	if not _write_text(job_root.path_join("permit.json"), input):
		_cleanup(job_root)
		return {}
	for name: String in FILES.slice(0, 2):
		var script_path := "res://update/" + name
		if not FileAccess.file_exists(script_path) or not _write_text(job_root.path_join(name), FileAccess.get_file_as_string(script_path)):
			_cleanup(job_root)
			return {}
	var pid := OS.create_process(shell, PackedStringArray(["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
		"-ExecutionPolicy", "Bypass", "-File", job_root.path_join("windows_component_scan_job.ps1"),
		"-InstallRoot", install, "-Nonce", nonce]), false)
	if pid <= 0:
		_cleanup(job_root)
		return {}
	var deadline := Time.get_ticks_msec() + DEADLINE_MSEC
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() >= deadline:
			OS.kill(pid)
			# Avoid touching files a late-ending child could still be writing.
			return {}
		await tree.create_timer(0.10).timeout
	var proof_path := job_root.path_join("proof.json")
	var output := FileAccess.open(proof_path, FileAccess.READ)
	var result := {}
	if output != null:
		if output.get_length() <= MAX_PROOF_BYTES:
			result = _accept_output(output.get_as_text(), nonce, recipe)
		output.close()
	_cleanup(job_root)
	return result

static func _encode_rows(raw: Variant) -> String:
	var p := Plan._parse_inventory(raw)
	if p.is_empty():
		return ""
	var normalized: Array = []
	for key in p["keys"]:
		normalized.append(p["files"][key])
	var value := JSON.stringify(normalized)
	return value if value.to_utf8_buffer().size() <= MAX_PERMIT_BYTES else ""

static func _accept_output(body: String, nonce: String, recipe: Dictionary) -> Dictionary:
	var proof: Variant = JSON.parse_string(body)
	if not proof is Dictionary or proof.get("ok") != true or proof.get("phase") != "Scan" or proof.get("nonce") != nonce or proof.get("component_capable") != true or proof.get("reparse_free") != true:
		return {}
	var actual := Plan.inventory_sha256(proof.get("files"))
	if actual.is_empty() or actual != Plan.inventory_sha256(recipe.get("base_files")):
		return {}
	return {"component_capable": true, "reparse_free": true, "version": recipe["current"], "files": proof["files"]}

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

static func _cleanup(root: String) -> void:
	for name in FILES:
		var file := root.path_join(name)
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)
	DirAccess.remove_absolute(root)
