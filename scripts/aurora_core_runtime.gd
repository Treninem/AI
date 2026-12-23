class_name AuroraCoreRuntime
extends Node

const LocalProfile = preload("res://scripts/local_model_profile.gd")
# Experimental gate stays false until independently reviewed runtime qualification.
const EXPERIMENTAL_PROFILE_SWITCH_ENABLED := false
const PromptBudget = preload("res://scripts/local_prompt_context_budget.gd")
const DEFAULT_MODEL_PATH := "user://models/aurorafox-main.gguf"
const LOCAL_MODEL_DIR := "user://models"
const MODEL_MIN_RETRY_SECONDS := 20.0
const MODEL_MAX_RETRY_SECONDS := 300.0
const OLLAMA_TIMEOUT_SECONDS := 12.0
const OLLAMA_MIN_RETRY_SECONDS := 30.0
const OLLAMA_MAX_RETRY_SECONDS := 300.0

var model_path := DEFAULT_MODEL_PATH
var android_runtime := AndroidLocalRuntime.new()
var desktop_runtime := DesktopLocalRuntime.new()
# Legacy Ollama is an optional compatibility adapter only. AuroraFox-owned
# inference is exposed separately through chat_local_only() and remains the
# normal intelligence path regardless of this switch.
var allow_ollama_fallback := false
var ollama_base_url := "http://127.0.0.1:11434"
var ollama_model := "qwen3:8b"

var _ollama_failures := 0
var _ollama_retry_after_unix := 0.0
var _model_failures: Dictionary = {}
var _last_runtime := ""
var _last_local_error := ""
var _last_ollama_error := ""
var _last_model_path := ""
var selected_profile_id := LocalProfile.DEFAULT_ID
var _default_profile_path := DEFAULT_MODEL_PATH
var _selected_profile: Dictionary = {}
var _model_switch_in_progress := false

func _ready() -> void:
	if android_runtime.get_parent() == null: add_child(android_runtime)
	if desktop_runtime.get_parent() == null: add_child(desktop_runtime)

func configure_model(path: String) -> void:
	# Legacy configuration can still resolve the shipped/default path,
	# but arbitrary files cannot become implicit candidates.
	if _model_switch_in_progress or selected_profile_id != LocalProfile.DEFAULT_ID: return
	if path==DEFAULT_MODEL_PATH or (not path.is_empty() and path==AuroraBundledCoreModel.runtime_candidate()):
		model_path=path
		_default_profile_path=path
		_selected_profile=LocalProfile.default_profile(path)

func _qualified_profiles() -> Array[Dictionary]:
	return LocalProfile.QUALIFIED_ALTERNATES.duplicate(true)

func available_model_profiles() -> Array[Dictionary]:
	var profiles:Array[Dictionary]=[LocalProfile.default_profile(_default_profile_path)]
	for profile in _qualified_profiles():
		if LocalProfile.descriptor_valid(profile): profiles.append(profile.duplicate(true))
	return profiles

func _selection_error(message: String) -> Dictionary:
	return {"ok":false,"error":message,"failure_scope":"model_selection","model_failure":false,"retryable":false,"selected_model_id":selected_profile_id}

func _desktop_profile_switch_supported() -> bool:
	# Windows native handle/listener/registry integration is not yet qualified.
	# Linux real alternate inference/tokenizer qualification is also pending.
	return EXPERIMENTAL_PROFILE_SWITCH_ENABLED and OS.get_name()=="Linux"

func _profile_has_resources(profile: Dictionary) -> bool:
	var physical:=int(OS.get_memory_info().get("physical",0))
	var effective:=DesktopLocalRuntime.effective_memory_bytes(physical,DesktopLocalRuntime._linux_memory_limits()) if OS.get_name()=="Linux" else physical
	return effective>0 and effective>=int(profile.get("minimum_total_ram_bytes",0))

func _profile_path(profile: Dictionary) -> String:
	var path:=str(profile.get("path",""))
	return ProjectSettings.globalize_path(path) if path.begins_with("user://") or path.begins_with("res://") else path

func _verify_selected_profile(profile: Dictionary) -> bool:
	if profile.get("id","")==LocalProfile.DEFAULT_ID:
		var path:=str(profile.get("path",""))
		if not _looks_like_gguf(path): return false
		# Preserve the managed updater's verified package identity. A loose
		# legacy user model is not a trusted package replacement.
		if OS.get_name()=="Windows" and path==AuroraBundledCoreModel.windows_packaged_path() and not path.is_empty():
			return AuroraBundledCoreModel._valid_bundled_file(path)
		var file:=FileAccess.open(path,FileAccess.READ)
		if file==null:return false
		var exact_size:=file.get_length()==AuroraBundledCoreModel.EXPECTED_BYTES;file.close()
		return exact_size and FileAccess.get_sha256(path).to_lower()==AuroraBundledCoreModel.EXPECTED_SHA256
	return LocalProfile.verify_alternate(profile) and _profile_has_resources(profile)

# Explicit operator selection only, not a classifier or silent per-question
# fallback. The selected ID/path commits after readiness, never before.
func select_local_profile(id: String) -> Dictionary:
	if _model_switch_in_progress or not desktop_runtime.model_switch_idle(): return _selection_error("Дождитесь завершения активного запроса")
	if not _desktop_profile_switch_supported(): return _selection_error("Смена модели не подтверждена для этого локального backend")
	var next: Dictionary={}
	for profile in available_model_profiles():
		if str(profile.id)==id: next=profile;break
	if next.is_empty(): return _selection_error("Модель не прошла проверку совместимости")
	if not _verify_selected_profile(next): return _selection_error("Файл модели отсутствует, изменён или не подходит по ресурсам")
	if id==selected_profile_id and next.path==model_path: return {"ok":true,"selected_model_id":id,"unchanged":true}
	var previous:=_selected_profile.duplicate(true) if not _selected_profile.is_empty() else LocalProfile.default_profile(model_path)
	_model_switch_in_progress=true
	var retired:=await desktop_runtime.retire_for_model_switch()
	if not retired.get("ok",false):
		_model_switch_in_progress=false
		return _selection_error(str(retired.get("error","Предыдущий процесс ещё активен")))
	var ready:Dictionary={}
	if desktop_runtime.apply_model_transport(next): ready=await desktop_runtime.ensure_server(_profile_path(next))
	if ready.get("ok",false):
		selected_profile_id=id;model_path=str(next.path);_selected_profile=next.duplicate(true)
		_last_local_error="";_model_switch_in_progress=false
		return {"ok":true,"selected_model_id":id,"model_path":model_path}
	# No request is replayed. Restore only prior descriptor and, if safe,
	# warm the prior known model before returning the failed selection.
	var cleanup:=await desktop_runtime.retire_for_model_switch()
	var restored:=false
	if cleanup.get("ok",false) and _verify_selected_profile(previous) and desktop_runtime.apply_model_transport(previous):
		var back:=await desktop_runtime.ensure_server(_profile_path(previous))
		restored=bool(back.get("ok",false))
	_model_switch_in_progress=false
	_last_local_error="Не удалось запустить выбранную модель; предыдущая модель %s" % ("восстановлена" if restored else "пока недоступна")
	var failed:=_selection_error(_last_local_error);failed["previous_restored"]=restored
	return failed

func _prepare_selected_transport() -> Dictionary:
	if _model_switch_in_progress: return _selection_error("Идёт смена локальной модели")
	if _selected_profile.is_empty(): return {"ok":true} # direct developer/test runtime, no UI selection
	if OS.get_name() not in ["Linux","Windows"]: return {"ok":true} # unchanged native default
	if selected_profile_id!=LocalProfile.DEFAULT_ID and not _desktop_profile_switch_supported():
		return _selection_error("Backend модели недоступен")
	if OS.get_name()=="Windows": return {"ok":true} # preserve pinned native/default path; no alternate switch
	if not desktop_runtime.selected_worker_live(_profile_path(_selected_profile)):
		if not FileAccess.file_exists(str(_selected_profile.path)): return _selection_error("Локальная модель AuroraFox не установлена")
		if not _verify_selected_profile(_selected_profile): return _selection_error("Файл выбранной модели изменён или отсутствует")
		if not desktop_runtime.apply_model_transport(_selected_profile): return _selection_error("Предыдущая модель ещё активна")
	return {"ok":true}

func warmup_selected() -> Dictionary:
	var checked:=_prepare_selected_transport()
	if not checked.get("ok",false): return checked
	return await desktop_runtime.ensure_server(_profile_path({"path":model_path}))

func configure_legacy_ollama(url: String, model_name: String) -> void:
	ollama_base_url = url.trim_suffix("/")
	if not model_name.strip_edges().is_empty(): ollama_model = model_name.strip_edges()

func set_ollama_fallback_enabled(enabled: bool) -> void:
	allow_ollama_fallback = enabled
	if not enabled:
		_reset_ollama_circuit()

# Official AuroraFox-owned inference API. It never calls Ollama or any other
# external AI provider, even when a compatibility adapter is enabled.
func chat_local_only(messages: Array, temperature := 0.2, stop_check: Callable = Callable()) -> Dictionary:
	if _model_switch_in_progress: return _selection_error("Идёт смена локальной модели")
	if stop_check.is_valid() and bool(stop_check.call()):
		return {"ok": false, "error": "Core request cancelled", "failure_scope": "cancelled", "model_failure": false, "retryable": false, "cancelled": true}
	if PromptBudget.enabled() and not PromptBudget.fits(messages):
		var refused := PromptBudget.refusal()
		_last_local_error = str(refused.error)
		return refused
	var checked:=_prepare_selected_transport()
	if not checked.get("ok",false): return checked
	var local := await _chat_local(messages, temperature, stop_check)
	if bool(local.get("ok", false)):
		_last_runtime = str(local.get("runtime", "aurora_core"))
		_last_model_path = str(local.get("model_path", model_path))
		_last_local_error = ""
	else:
		_last_local_error = str(local.get("error", "local runtime unavailable"))
	return local

# Explicit compatibility-capable API. Normal AIClient.chat(), AgentCore and
# self-improvement do not use this method. It exists only for callers that
# deliberately request the legacy compatibility behavior.
func chat(messages: Array, temperature := 0.2) -> Dictionary:
	var local := await chat_local_only(messages, temperature)
	if bool(local.get("ok", false)):
		return local

	if not bool(local.get("model_failure", true)) and not bool(local.get("retryable", true)):
		return local

	if allow_ollama_fallback and OS.get_name() != "Android" and not _ollama_circuit_open():
		var legacy := await _chat_ollama(messages, temperature)
		if bool(legacy.get("ok", false)):
			_reset_ollama_circuit()
			_last_runtime = "ollama_legacy"
			legacy["fallback_from"] = local.get("runtime", "aurora_core")
			legacy["local_error_hidden"] = _last_local_error
			return legacy
		_record_ollama_failure(str(legacy.get("error", "compatibility adapter unavailable")))
		# Do not replace the useful local diagnostic with an Ollama/network error.
		local["compatibility_adapter"] = {
			"enabled": true,
			"available": false,
			"ignored": true,
			"retry_after_unix": _ollama_retry_after_unix
		}
	elif allow_ollama_fallback and _ollama_circuit_open():
		local["compatibility_adapter"] = {
			"enabled": true,
			"available": false,
			"ignored": true,
			"circuit_open": true,
			"retry_after_unix": _ollama_retry_after_unix
		}
	return local

func _chat_local(messages: Array, temperature: float, stop_check: Callable = Callable()) -> Dictionary:
	var candidates := _available_model_paths()
	if candidates.is_empty():
		return {
			"ok": false,
			"runtime": "aurora_core",
			"error": "Локальная модель AuroraFox не установлена",
			"model_path": model_path,
			"attempted_models": []
		}
	var failures: Array = []
	var skipped: Array = []
	var attempted := 0
	var fallback_cap := OwnerResourcePolicy.value("core_fallback_items")
	for candidate_value in candidates:
		var candidate := str(candidate_value)
		if fallback_cap > 0 and attempted >= fallback_cap:
			break
		if _model_circuit_open(candidate):
			skipped.append(_model_failure_summary(candidate))
			continue
		attempted += 1
		var result: Dictionary
		if stop_check.is_valid():
			result = await _chat_local_model_scoped(candidate, messages, temperature, stop_check)
		else:
			result = await _chat_local_model(candidate, messages, temperature)
		if bool(result.get("ok", false)):
			_reset_model_failure(candidate)
			result["preferred_model"] = candidate == model_path
			result["local_failover_count"] = failures.size()
			result["skipped_quarantined_models"] = skipped
			if candidate != model_path:
				result["recovered_with_local_fallback"] = true
			return result
		var error := str(result.get("error", "local model failed"))
		var model_failure := bool(result.get("model_failure", true))
		# Cancellation/deadline/protocol budgets apply to this request, not a model.
		# Preserve the result and do not start a second model after a terminal failure.
		if not model_failure and not bool(result.get("retryable", true)):
			result["attempted_models"] = failures
			result["skipped_quarantined_models"] = skipped
			return result
		if model_failure:
			_record_model_failure(candidate, error)
		failures.append({
			"model_path": candidate,
			"runtime": result.get("runtime", "aurora_core"),
			"error": OwnerResourcePolicy.clip(error, "core_error_chars"),
			"failure_scope": result.get("failure_scope", "model" if model_failure else "request"),
			"model_failure": model_failure,
			"retryable": result.get("retryable", false),
			"http": result.get("http", 0),
			"transport_result": result.get("transport_result", -1),
			"health": _model_failure_summary(candidate)
		})
	var first_error := "local runtime unavailable"
	if not failures.is_empty():
		first_error = str(failures[0].get("error", first_error))
	elif not skipped.is_empty():
		first_error = "Локальные модели временно исключены после ошибок загрузки; AuroraFox повторит их автоматически"
	return {
		"ok": false,
		"runtime": "aurora_core",
		"error": first_error,
		"model_path": model_path,
		"attempted_models": failures,
		"skipped_quarantined_models": skipped
	}

func _chat_local_model(candidate_path: String, messages: Array, temperature: float) -> Dictionary:
	return await _chat_local_model_scoped(candidate_path, messages, temperature, Callable())

func _chat_local_model_scoped(candidate_path: String, messages: Array, temperature: float, stop_check: Callable) -> Dictionary:
	if not FileAccess.file_exists(candidate_path):
		return {"ok": false, "runtime": "aurora_core", "error": "local GGUF missing", "model_path": candidate_path}
	if not _looks_like_gguf(candidate_path):
		return {"ok": false, "runtime": "aurora_core", "error": "local GGUF header/size validation failed", "model_path": candidate_path}
	if OS.get_name() == "Android":
		if not android_runtime.is_available(): return {"ok": false, "runtime": "aurora_core", "error": "Встроенное ядро AuroraFox недоступно в этой Android-сборке", "model_path": candidate_path}
		var caps := android_runtime.capabilities()
		if not bool(caps.get("llama_cpp", false)): return {"ok": false, "runtime": "aurora_core", "error": "Встроенный inference runtime не включен", "capabilities": caps, "model_path": candidate_path}
		var result := android_runtime.chat(ProjectSettings.globalize_path(candidate_path), messages, {"temperature": temperature})
		result["runtime"] = "aurora_core_android"
		result["model_path"] = candidate_path
		return result
	if OS.get_name() == "Windows":
		if Engine.has_singleton("AuroraFoxRuntime"):
			var plugin := Engine.get_singleton("AuroraFoxRuntime")
			if plugin != null and plugin.has_method("chatLocal"):
				var raw = plugin.call("chatLocal", ProjectSettings.globalize_path(candidate_path), JSON.stringify(messages), JSON.stringify({"temperature": temperature}))
				var parsed = JSON.parse_string(str(raw)) if raw is String else raw
				if parsed is Dictionary and bool(parsed.get("ok", false)):
					parsed["runtime"] = "aurora_core_native"
					parsed["model_path"] = candidate_path
					return parsed
		return await desktop_runtime.chat(candidate_path, messages, {"temperature": temperature, "stop_check": stop_check})
	if OS.get_name() == "Linux":
		return await desktop_runtime.chat(candidate_path, messages, {"temperature": temperature, "stop_check": stop_check})
	return {"ok": false, "runtime": "aurora_core", "error": "Локальный Core backend пока не подключён на этой платформе", "platform": OS.get_name(), "model_path": candidate_path}

func _available_model_paths() -> Array[String]:
	# A directory scan is not an approval/compatibility registry. Use only
	# the explicitly chosen model; another model requires safe selection.
	var out:Array[String]=[]
	if FileAccess.file_exists(model_path):
		if _selected_profile.is_empty() or selected_profile_id!=LocalProfile.DEFAULT_ID or OS.get_name()=="Android" or AuroraBundledCoreModel._valid_bundled_file(model_path): out.append(model_path)
	return out

func _looks_like_gguf(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	if file.get_length() < 1024 * 1024:
		file.close()
		return false
	var magic := file.get_buffer(4).get_string_from_ascii()
	file.close()
	return magic == "GGUF"

func _record_model_failure(path: String, message: String) -> void:
	var identity := _model_identity(path)
	var previous: Dictionary = _model_failures.get(path, {}) if _model_failures.get(path, {}) is Dictionary else {}
	var same_identity := not previous.is_empty() and int(previous.get("size", -1)) == int(identity.get("size", -2)) and int(previous.get("modified", -1)) == int(identity.get("modified", -2))
	var failures := int(previous.get("failures", 0)) + 1 if same_identity else 1
	var exponent := float(mini(maxi(failures - 1, 0), 4))
	var delay := minf(MODEL_MAX_RETRY_SECONDS, MODEL_MIN_RETRY_SECONDS * pow(2.0, exponent))
	_model_failures[path] = {
		"failures": failures,
		"retry_after_unix": Time.get_unix_time_from_system() + delay,
		"size": int(identity.get("size", -1)),
		"modified": int(identity.get("modified", -1)),
		"last_error": OwnerResourcePolicy.clip(message, "core_error_chars"),
		"last_failure_at": Time.get_datetime_string_from_system(true)
	}

func _reset_model_failure(path: String) -> void:
	_model_failures.erase(path)

func retry_local_now() -> void:
	# A user retry clears only transient model quarantine. Do not eagerly kill a
	# live or still-loading Windows Core: DesktopLocalRuntime.ensure_server()
	# already joins an active warmup and health-checks a running process before
	# deciding whether a restart is actually necessary. Eager stop here created
	# a restart loop on slower PCs because every retry reset model loading to 0%.
	_model_failures.clear()
	_last_local_error = ""

func _model_circuit_open(path: String) -> bool:
	if not _model_failures.has(path):
		return false
	var entry: Dictionary = _model_failures.get(path, {})
	var identity := _model_identity(path)
	if int(entry.get("size", -1)) != int(identity.get("size", -2)) or int(entry.get("modified", -1)) != int(identity.get("modified", -2)):
		_model_failures.erase(path)
		return false
	return float(entry.get("retry_after_unix", 0.0)) > Time.get_unix_time_from_system()

func _model_identity(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"size": -1, "modified": -1}
	var size := file.get_length()
	file.close()
	return {"size": size, "modified": int(FileAccess.get_modified_time(path))}

func _model_failure_summary(path: String) -> Dictionary:
	if not _model_failures.has(path):
		return {"model_path": path, "quarantined": false}
	var entry: Dictionary = _model_failures.get(path, {})
	return {
		"model_path": path,
		"quarantined": _model_circuit_open(path),
		"failures": int(entry.get("failures", 0)),
		"retry_after_unix": float(entry.get("retry_after_unix", 0.0)),
		"last_error": str(entry.get("last_error", "")),
		"size": int(entry.get("size", -1)),
		"modified": int(entry.get("modified", -1))
	}

func _model_health_snapshot(paths: Array[String]) -> Array:
	var out: Array = []
	for path in paths:
		out.append(_model_failure_summary(path))
	return out

func _chat_ollama(messages: Array, temperature: float) -> Dictionary:
	return await _request_ollama_chat(messages, temperature, false)

func _request_ollama_chat(messages: Array, temperature: float, release_after: bool) -> Dictionary:
	var request_node := HTTPRequest.new()
	request_node.timeout = OLLAMA_TIMEOUT_SECONDS
	request_node.max_redirects = 0
	request_node.body_size_limit = 1024 * 1024
	add_child(request_node)
	var payload := {"model": ollama_model, "messages": messages, "stream": false, "options": {"temperature": temperature}}
	if release_after:
		payload["keep_alive"] = 0
	var err := request_node.request(ollama_base_url + "/api/chat", PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, JSON.stringify(payload))
	if err != OK:
		request_node.queue_free()
		return {"ok": false, "runtime": "ollama_legacy", "error": "compatibility adapter request unavailable"}
	var result: Array = await request_node.request_completed
	request_node.queue_free()
	if int(result[1]) < 200 or int(result[1]) >= 300:
		return {"ok": false, "runtime": "ollama_legacy", "error": "compatibility adapter HTTP %d" % int(result[1])}
	var data = JSON.parse_string((result[3] as PackedByteArray).get_string_from_utf8())
	if not data is Dictionary or not data.get("message") is Dictionary:
		return {"ok": false, "runtime": "ollama_legacy", "error": "invalid compatibility adapter response"}
	var content := str(data.message.get("content", "")).strip_edges()
	if content.is_empty():
		return {"ok": false, "runtime": "ollama_legacy", "error": "empty compatibility adapter response"}
	return {"ok": true, "content": content, "raw": data, "runtime": "ollama_legacy", "model": ollama_model}

func _record_ollama_failure(message: String) -> void:
	_ollama_failures += 1
	_last_ollama_error = message
	var exponent := float(mini(maxi(_ollama_failures - 1, 0), 4))
	var delay := minf(OLLAMA_MAX_RETRY_SECONDS, OLLAMA_MIN_RETRY_SECONDS * pow(2.0, exponent))
	_ollama_retry_after_unix = Time.get_unix_time_from_system() + delay

func _reset_ollama_circuit() -> void:
	_ollama_failures = 0
	_ollama_retry_after_unix = 0.0
	_last_ollama_error = ""

func _ollama_circuit_open() -> bool:
	return _ollama_retry_after_unix > Time.get_unix_time_from_system()

func core_engine_installer() -> String:
	return desktop_runtime.installer_path() if OS.get_name() == "Windows" else ""

func runtime_info() -> Dictionary:
	var local_models := _available_model_paths()
	var health := _model_health_snapshot(local_models)
	var quarantined := 0
	for row in health:
		if row is Dictionary and bool(row.get("quarantined", false)):
			quarantined += 1
	var info := {
		"runtime": "AuroraFox Core",
		"local_first": true,
		"self_primary": true,
		"model_path": model_path,
		"selected_model_id":selected_profile_id,
		"model_switching":_model_switch_in_progress,
		"available_model_profiles":available_model_profiles(),
		"model_installed": not local_models.is_empty(),
		"available_local_models": local_models,
		"available_local_model_count": local_models.size(),
		"model_health": health,
		"quarantined_local_model_count": quarantined,
		"last_model_path": _last_model_path,
		"ollama_required": false,
		"external_ai_required": false,
		"ollama_fallback_enabled": allow_ollama_fallback,
		"ollama_failures": _ollama_failures,
		"ollama_circuit_open": _ollama_circuit_open(),
		"ollama_retry_after_unix": _ollama_retry_after_unix,
		"last_runtime": _last_runtime,
		"last_local_error": _last_local_error,
		"last_ollama_error": _last_ollama_error,
		"android": android_runtime.capabilities(),
		"desktop": desktop_runtime.runtime_info()
	}
	return info
