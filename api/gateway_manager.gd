class_name AuroraApiGatewayManager
extends Node

signal status_changed(online: bool, details: Dictionary)
signal key_created(api_key: String, key_info: Dictionary)
signal gateway_error(message: String)

const SETTINGS_PATH := "user://api_gateway.json"

@export var enabled := false
@export_range(1024, 65535, 1) var port := 8768
@export var host := "127.0.0.1"
@export_range(2.0, 60.0, 1.0) var poll_seconds := 5.0

var online := false
var last_status: Dictionary = {}
var _timer: Timer
var _start_cooldown_until := 0.0
var _health_revision := 0
var _health_inflight := false
var _health_pending := false
var _health_pending_allow_start := false

func _ready() -> void:
	if OS.get_name() == "Android":
		return
	_load_settings()
	_timer = Timer.new()
	_timer.wait_time = poll_seconds
	_timer.one_shot = false
	_timer.timeout.connect(_poll)
	add_child(_timer)
	if enabled:
		_timer.start()
		call_deferred("_bootstrap")

func _bootstrap() -> void:
	await _poll()

func set_enabled(value: bool) -> void:
	if enabled == value:
		return
	enabled = value
	_save_settings()
	_invalidate_health()
	if _timer != null:
		if enabled:
			_timer.start()
		else:
			_timer.stop()
	if enabled:
		_poll.call_deferred()

func refresh_status() -> void:
	# A user-facing status check never starts or installs a service.
	await _poll(false)

func set_port(value: int) -> void:
	var next_port := clampi(value, 1024, 65535)
	if port == next_port:
		return
	port = next_port
	_save_settings()
	_invalidate_health()
	if enabled:
		_poll.call_deferred()

func _invalidate_health() -> void:
	_health_revision += 1
	_health_pending = false
	_health_pending_allow_start = false
	_set_online(false, {"ok": false, "state": "unchecked"})

func start_gateway() -> Dictionary:
	if OS.get_name() != "Windows":
		return {"ok": false, "error": "Automatic API startup is currently packaged for Windows"}
	if Time.get_unix_time_from_system() < _start_cooldown_until:
		return {"ok": false, "error": "API startup cooldown"}
	if _api_user_root().is_empty():
		var error := "Не удалось определить папку профиля Windows."
		gateway_error.emit(error)
		return {"ok": false, "error": error}
	var api := _api_root()
	if api.is_empty():
		var error := "Не найдены компоненты API. Восстановите установку."
		gateway_error.emit(error)
		return {"ok": false, "error": error}
	var script := api.path_join("start_api.ps1")
	if not FileAccess.file_exists(script):
		var error := "AuroraFox API start script not found: " + script
		gateway_error.emit(error)
		return {"ok": false, "error": error}
	_start_cooldown_until = Time.get_unix_time_from_system() + 20.0
	var args := PackedStringArray([
		"-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
		"-File", script,
		"-HostAddress", host,
		"-Port", str(port)
	])
	var pid := OS.create_process("powershell.exe", args, false)
	if pid <= 0:
		var error := "Failed to start AuroraFox API PowerShell bootstrap"
		gateway_error.emit(error)
		return {"ok": false, "error": error}
	return {"ok": true, "pid": pid, "url": base_url()}

func base_url() -> String:
	return "http://%s:%d" % [host, port]

func _poll(allow_start: bool = true) -> void:
	if OS.get_name() == "Android":
		return
	if _health_inflight:
		_health_pending = true
		_health_pending_allow_start = _health_pending_allow_start or (allow_start and enabled)
		return
	_health_inflight = true
	var revision := _health_revision
	var url := base_url()
	if not online:
		_set_online(false, {"ok": false, "state": "checking"})
	if revision == _health_revision and url == base_url():
		var response: Array = await _request_health(url)
		if revision == _health_revision and url == base_url():
			var connection_refused := false
			var details := {"ok": false, "state": "unavailable"}
			var healthy := false
			if response.size() == 2 and response[0] is int:
				var err: int = response[0]
				connection_refused = err == ERR_CANT_CONNECT
				if err == OK and response[1] is Array and response[1].size() == 4:
					var result: Array = response[1]
					connection_refused = result[0] == HTTPRequest.RESULT_CANT_CONNECT
					if result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200 and result[3] is PackedByteArray:
						var parsed: Variant = JSON.parse_string(result[3].get_string_from_utf8().strip_edges())
						if _valid_health(parsed):
							healthy = true
							details = parsed
			_set_online(healthy, details)
			if allow_start and connection_refused and revision == _health_revision and url == base_url() and enabled and Time.get_unix_time_from_system() >= _start_cooldown_until:
				start_gateway()
	_health_inflight = false
	if _health_pending:
		var pending_auto := _health_pending_allow_start
		_health_pending = false
		_health_pending_allow_start = false
		_poll.call_deferred(pending_auto)

func _valid_health(value: Variant) -> bool:
	if not value is Dictionary:
		return false
	var health: Dictionary = value
	var core: Variant = health.get("local_core")
	return health.get("ok") is bool and health.ok == true and health.get("service") is String and health.service == "AuroraFox API" and health.get("agent_online") is bool and core is Dictionary and core.get("ok") is bool

func _request_health(url: String) -> Array:
	var request := HTTPRequest.new()
	request.timeout = 2.5
	request.body_size_limit = 65536
	request.max_redirects = 0
	add_child(request)
	var err := request.request(url + "/health")
	if err != OK:
		request.queue_free()
		return [err, []]
	var result: Array = await request.request_completed
	request.queue_free()
	return [OK, result]

func _set_online(value: bool, details: Dictionary) -> void:
	var changed := value != online or JSON.stringify(details) != JSON.stringify(last_status)
	online = value
	last_status = details.duplicate(true)
	if changed:
		status_changed.emit(online, last_status)

func create_key(name: String, scopes: Array[String] = []) -> Dictionary:
	var chosen: Array[String] = scopes
	if chosen.is_empty():
		chosen = ["chat", "models.read", "conversations.read", "files", "tools.read", "feedback", "memory.read", "memory.write"]
	var result := _run_keyctl(["create", name, "--scopes", ",".join(chosen)])
	if result.get("ok", false):
		var data: Dictionary = result.get("data", {})
		var token := str(data.get("api_key", ""))
		var info: Dictionary = data.get("key", {})
		if not token.is_empty():
			key_created.emit(token, info)
	return result

func list_keys() -> Dictionary:
	return _run_keyctl(["list"])

func revoke_key(key_id: String) -> Dictionary:
	return _run_keyctl(["revoke", key_id])

func _api_user_root() -> String:
	# The packaged Windows launcher uses USERPROFILE/.aurorafox, not
	# a possibly inherited AURORAFOX_USER_DIR. Never fall back to another store.
	var profile := OS.get_environment("USERPROFILE")
	if profile.is_empty() or not profile.is_absolute_path() or profile.contains("://") or not DirAccess.dir_exists_absolute(profile):
		return ""
	return profile.path_join(".aurorafox")

func bootstrap_key_path() -> String:
	var user_root := _api_user_root()
	if user_root.is_empty():
		return ""
	return user_root.path_join("api").path_join("bootstrap_key.txt")

func _run_keyctl(args: Array[String]) -> Dictionary:
	var api := _api_root()
	if api.is_empty():
		return {"ok": false, "error": "Не найдены компоненты API. Восстановите установку."}
	var python := api.path_join(".venv").path_join("Scripts").path_join("python.exe")
	if not FileAccess.file_exists(python):
		return {"ok": false, "error": "Компоненты API ещё не установлены."}
	var user_root := _api_user_root()
	if user_root.is_empty():
		return {"ok": false, "error": "Не удалось определить папку профиля Windows."}
	var argv := _keyctl_argv(api, args, user_root)
	var output: Array = []
	var code := _execute_keyctl(python, argv, output)
	var text := "\n".join(output).strip_edges()
	# CLI output can contain the one-time token, even on failure. Never return raw stdout/stderr.
	if code != 0:
		return _keyctl_failure(code)
	if text.is_empty():
		return _keyctl_failure(code)
	var parser := JSON.new()
	if parser.parse(text) != OK or not parser.data is Dictionary:
		return _keyctl_failure(code)
	var parsed: Dictionary = parser.data
	if not _valid_keyctl_receipt(args, parsed):
		return _keyctl_failure(code)
	return {"ok": true, "code": code, "data": parsed}

func _keyctl_failure(code: int) -> Dictionary:
	return {"ok": false, "code": code, "error": "Результат операции с ключами не подтверждён. Проверьте список ключей."}

func _valid_key_record(row: Variant) -> bool:
	if not row is Dictionary or row.size() != 6 or not row.has_all(["id", "name", "scopes", "created_at", "revoked", "auth_kind"]):
		return false
	if not row.id is String or row.id.strip_edges().is_empty() or row.id != row.id.strip_edges():
		return false
	if not row.name is String or row.name.strip_edges().is_empty() or row.name != row.name.strip_edges():
		return false
	if not row.revoked is bool or not row.auth_kind is String or row.auth_kind != "api_key":
		return false
	var created = row.created_at
	if not (created is int or created is float) or not is_finite(float(created)) or created < 0 or floor(float(created)) != float(created):
		return false
	if not row.scopes is Array or row.scopes.is_empty():
		return false
	var seen := {}
	for scope in row.scopes:
		if not scope is String or scope.strip_edges().is_empty() or scope != scope.strip_edges() or seen.has(scope):
			return false
		seen[scope] = true
	return true

func _valid_created_token(token: Variant) -> bool:
	if not token is String or not token.begins_with("af_live_") or token.length() != 51:
		return false
	const ALPHABET := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"
	for ch in token.substr(8):
		if not ALPHABET.contains(ch):
			return false
	return true

func _valid_keyctl_receipt(args: Array[String], data: Dictionary) -> bool:
	if args.is_empty():
		return false
	match args[0]:
		"list":
			if data.size() != 1 or not data.get("keys") is Array:
				return false
			var seen := {}
			for row in data["keys"]:
				if not _valid_key_record(row) or seen.has(row.id):
					return false
				seen[row.id] = true
			return true
		"create":
			if args.size() != 4 or data.size() != 2 or not _valid_created_token(data.get("api_key")) or not _valid_key_record(data.get("key")):
				return false
			var row: Dictionary = data.key
			var expected_name := args[1].strip_edges()
			if expected_name.is_empty():
				expected_name = "AuroraFox integration"
			if row.revoked or row.name != expected_name:
				return false
			var expected: Array[String] = []
			for scope in args[3].split(","):
				var clean := scope.strip_edges()
				if not clean.is_empty() and not expected.has(clean):
					expected.append(clean)
			if expected.is_empty():
				expected = ["chat", "feedback", "memory.read", "memory.write", "models.read", "conversations.read", "files", "tools.read"]
			expected.sort()
			var actual: Array = row.scopes.duplicate()
			actual.sort()
			return actual == expected
		"revoke":
			return args.size() == 2 and data.size() == 2 and data.get("revoked") is bool and data.revoked and data.get("key_id") is String and data.key_id == args[1]
	return false

func _keyctl_argv(api: String, args: Array[String], user_root: String) -> PackedStringArray:
	# Explicit arguments are not shell text. Set only the child environment before import.
	var entry := "import os,runpy,sys; sys.path.insert(0,sys.argv.pop(1)); os.environ['AURORAFOX_USER_DIR']=sys.argv.pop(1); runpy.run_module('api.keyctl',run_name='__main__')"
	var argv := PackedStringArray(["-I", "-X", "utf8", "-c", entry, api.get_base_dir(), user_root])
	argv.append_array(PackedStringArray(args))
	return argv

func _execute_keyctl(python: String, argv: PackedStringArray, output: Array) -> int:
	return OS.execute(python, argv, output, true, false)

func _api_root() -> String:
	return _resolve_api_root(OS.get_executable_path().get_base_dir().path_join("api"), ProjectSettings.globalize_path("res://api"), OS.has_feature("editor"))

func _resolve_api_root(packaged: String, dev: String, allow_dev: bool) -> String:
	# The Windows build copies api/server.py, not api/app.py.
	if _api_layout_present(packaged):
		return packaged
	# Exported builds must use real sidecar files; res:// may point into PCK.
	if allow_dev and not DirAccess.dir_exists_absolute(packaged) and _api_layout_present(dev):
		return dev
	return ""

func _api_layout_present(api: String) -> bool:
	if api.is_empty() or not api.is_absolute_path():
		return false
	for file in ["__init__.py", "server.py", "keyctl.py", "start_api.ps1", "install_api.ps1", "requirements.txt"]:
		if not FileAccess.file_exists(api.path_join(file)):
			return false
	return true

func _load_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return
	var data = JSON.parse_string(file.get_as_text())
	file.close()
	if not data is Dictionary:
		return
	var saved_enabled = data.get("enabled", false)
	enabled = saved_enabled is bool and saved_enabled
	port = clampi(int(data.get("port", port)), 1024, 65535)
	host = "127.0.0.1"

func _save_settings() -> void:
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({"enabled": enabled, "host": "127.0.0.1", "port": port}, "\t"))
	file.close()

