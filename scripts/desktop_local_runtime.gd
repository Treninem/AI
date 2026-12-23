class_name DesktopLocalRuntime
extends Node

const OwnedCore = preload("res://scripts/windows_owned_core_assets.gd")
const PromptBudget = preload("res://scripts/local_prompt_context_budget.gd")
const AdaptiveChatContext = preload("res://scripts/adaptive_chat_context.gd")

const HOST := "127.0.0.1"
const PORT := 8766
const BASE_URL := "http://127.0.0.1:8766"
const MODEL_ALIAS := "AuroraFox-Core"
const STARTUP_TIMEOUT_MS := 120000
const STARTUP_PROBE_MAX_SECONDS := 1.0
const STARTUP_BACKOFF_MAX_SECONDS := 0.25
const JOINED_WARMUP_ATTEMPTS := 120
const DEFAULT_CHAT_MAX_TOKENS := 768
const TERSE_CHAT_MAX_TOKENS := 128
const DEFAULT_CHAT_TIMEOUT_SECONDS := 90.0
const DEFAULT_CONTEXT_SIZE := 4096
const DEFAULT_PARALLEL_SLOTS := 1
const DEFAULT_THREADS := 4
const DEFAULT_BATCH_SIZE := 64
const DEFAULT_UBATCH_SIZE := 32
# A disconnected HTTP client does not guarantee that llama.cpp has released
# its single generation slot. Bound cleanup, never extend the old request.
const SLOT_RECOVERY_GRACE_MSEC := 1600
const SLOT_RECOVERY_PROBE_SECONDS := 0.4
const SLOT_RECOVERY_BACKOFF_SECONDS := 0.08
const SLOT_RETIRE_GRACE_MSEC := 1000
# Windows and Linux report byte counts; allow for usable RAM below the hardware label.
const LIGHT_MEMORY_CEILING := 4608 * 1024 * 1024

static func memory_profile(physical_bytes: int) -> Dictionary:
	var light := physical_bytes > 0 and physical_bytes <= LIGHT_MEMORY_CEILING
	return {
		"light_memory": light,
		"context_size": DEFAULT_CONTEXT_SIZE,
		"parallel_slots": DEFAULT_PARALLEL_SLOTS,
		"threads": 2 if light else DEFAULT_THREADS,
		"batch_size": 32 if light else DEFAULT_BATCH_SIZE,
		"ubatch_size": 16 if light else DEFAULT_UBATCH_SIZE,
		"prompt_cache_ram_mib": 0 if light else null
	}

static func effective_memory_bytes(physical_bytes: int, scoped_limits: Array[String]) -> int:
	var effective := physical_bytes
	for entry in scoped_limits:
		var limit := entry.strip_edges()
		if not limit.is_valid_int():
			continue
		var bytes := int(limit)
		if bytes > 0 and (effective <= 0 or bytes < effective):
			effective = bytes
	return effective

static func _linux_memory_limits() -> Array[String]:
	var limits: Array[String] = []
	var membership := FileAccess.open("/proc/self/cgroup", FileAccess.READ)
	if membership == null:
		return limits
	while not membership.eof_reached():
		var fields := membership.get_line().split(":", true, 2)
		if fields.size() != 3:
			continue
		var mount := ""
		var limit_file := ""
		if fields[0] == "0" and fields[1].is_empty():
			mount = "/sys/fs/cgroup"
			limit_file = "memory.max"
		elif "memory" in fields[1].split(","):
			mount = "/sys/fs/cgroup/memory"
			limit_file = "memory.limit_in_bytes"
		else:
			continue
		var path := fields[2].simplify_path()
		if not path.begins_with("/"):
			continue
		# A parent cgroup can impose a stricter ceiling than this process group.
		while true:
			var candidate := mount.path_join(path.trim_prefix("/")).path_join(limit_file)
			var limit := FileAccess.open(candidate, FileAccess.READ)
			if limit != null:
				limits.append(limit.get_line())
				limit.close()
			if path == "/":
				break
			path = path.get_base_dir()
	membership.close()
	return limits

static func current_memory_profile() -> Dictionary:
	var physical := int(OS.get_memory_info().get("physical", 0))
	var effective := effective_memory_bytes(physical, _linux_memory_limits()) if OS.get_name() == "Linux" else physical
	return memory_profile(effective)

var server_pid := 0
var active_model := ""
var starting := false
var _active_streams: Array[HTTPClient] = []
var _stream_cancel_epoch := 0
const IDLE_RELEASE_MSEC := 20 * 60 * 1000
var _idle_timer: Timer
var _active_core_uses := 0
var _last_core_use_msec := 0
var _owned_process_start := ""
var _abandoned_slot_pid := 0
var _abandoned_slot_start := ""
var _slot_recovery_active := false
var _retired_slot_pid := 0
var _retired_slot_start := ""

func _ready() -> void:
	_idle_timer = Timer.new()
	_idle_timer.one_shot = true
	_idle_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_idle_timer.ignore_time_scale = true
	_idle_timer.timeout.connect(_on_idle_timeout)
	add_child(_idle_timer)

func _begin_core_use() -> void:
	_active_core_uses += 1
	_last_core_use_msec = Time.get_ticks_msec()
	if is_instance_valid(_idle_timer):
		_idle_timer.stop()

func _finish_core_use() -> void:
	_active_core_uses = maxi(0, _active_core_uses - 1)
	_last_core_use_msec = Time.get_ticks_msec()
	_arm_idle_release()

func _arm_idle_release() -> void:
	if not is_instance_valid(_idle_timer) or _active_core_uses > 0 or starting or server_pid <= 0:
		return
	var remaining := IDLE_RELEASE_MSEC - (Time.get_ticks_msec() - _last_core_use_msec)
	_idle_timer.start(maxf(0.001, float(remaining) / 1000.0))

func _idle_release_due(now_msec: int) -> bool:
	return server_pid > 0 and not starting and _active_core_uses == 0 and _active_streams.is_empty() \
		and now_msec - _last_core_use_msec >= IDLE_RELEASE_MSEC

func _on_idle_timeout() -> void:
	if _idle_release_due(Time.get_ticks_msec()):
		# This timer does not probe /health or launch a worker. Release only the
		# PID returned by our own create_process() call, with Linux identity checked.
		stop()
	elif _active_core_uses == 0 and _active_streams.is_empty():
		_arm_idle_release()

func _linux_process_start(pid: int) -> String:
	if OS.get_name() != "Linux" or pid <= 0:
		return ""
	var file := FileAccess.open("/proc/%d/stat" % pid, FileAccess.READ)
	if file == null:
		return ""
	var stat := file.get_line()
	file.close()
	var end_name := stat.rfind(")")
	if end_name < 0:
		return ""
	var fields := stat.substr(end_name + 2).split(" ", false)
	# Field 22, process start time. The slice starts at field 3.
	return fields[19] if fields.size() > 19 else ""

func _owned_process_matches() -> bool:
	if server_pid <= 0:
		return false
	if OS.get_name() == "Linux" and (_owned_process_start.is_empty() or _linux_process_start(server_pid) != _owned_process_start):
		return false
	return OS.is_process_running(server_pid)

func _exit_tree() -> void:
	# Tree teardown is the one path that must always terminate an owned process,
	# even when the model is still loading.
	stop(true)

func is_available() -> bool:
	return not engine_path().is_empty()

func engine_path() -> String:
	var platform := OS.get_name()
	if platform != "Windows" and platform != "Linux": return ""
	if platform == "Windows" and OwnedCore.needs_managed_resolution():
		return OwnedCore.path_for(OwnedCore.ENGINE)
	var executable := "llama-server.exe" if platform == "Windows" else "llama-server"
	for root in _candidate_roots():
		var direct := root.path_join("engine").path_join(executable)
		if _valid_engine_file(direct): return direct
		var nested := _find_server_recursive(root.path_join("engine"), executable, 2)
		if not nested.is_empty(): return nested
	return ""

func installer_path() -> String:
	if OS.get_name() != "Windows" or OwnedCore.needs_managed_resolution(): return ""
	for root in _candidate_roots():
		var path := root.path_join("install_core.ps1")
		if FileAccess.file_exists(path): return path
	return ""

func chat(model_path: String, messages: Array, options: Dictionary = {}) -> Dictionary:
	if not await _await_slot_recovery_gate():
		return _slot_recovery_busy()
	_begin_core_use()
	var result := await _chat_with_core(model_path, messages, options)
	# If another legitimate stream survived a targeted cancel, defer cleanup
	# until the last Core use completes. The failed task is never replayed.
	var recovery := await _recover_abandoned_slot(1)
	if not recovery.is_empty() and not bool(result.get("ok", false)):
		result["slot_recovery"] = recovery
	_finish_core_use()
	return result

func _chat_with_core(model_path: String, messages: Array, options: Dictionary) -> Dictionary:
	if OS.get_name() not in ["Windows", "Linux"]: return {"ok": false, "runtime": "aurora_core_desktop", "error": "Desktop Core runtime is not supported on this platform"}
	var absolute_model := ProjectSettings.globalize_path(model_path) if model_path.begins_with("user://") or model_path.begins_with("res://") else model_path
	if not FileAccess.file_exists(absolute_model): return {"ok": false, "runtime": "aurora_core_desktop", "error": "Встроенный AuroraFox Core отсутствует или повреждён. Восстановите установку AuroraFox.", "model_path": model_path}
	var stop_check: Callable = options.get("stop_check", Callable())
	if stop_check.is_valid() and bool(stop_check.call()):
		return {"ok": false, "error": "Core request cancelled", "failure_scope": "cancelled", "model_failure": false, "retryable": false, "cancelled": true}
	var ready := await ensure_server(absolute_model)
	if stop_check.is_valid() and bool(stop_check.call()):
		return {"ok": false, "error": "Core request cancelled", "failure_scope": "cancelled", "model_failure": false, "retryable": false, "cancelled": true}
	if not bool(ready.get("ok", false)): return ready
	# A peer may have abandoned its slot while this caller awaited warmup.
	if _abandoned_slot_pid > 0 or _slot_recovery_active or _retired_slot_still_exiting():
		return _slot_recovery_busy()
	var separated := AdaptiveChatContext.split_optional_knowledge(messages)
	var visible: Array = separated.full
	var required: Array = separated.required
	var optional_count: int = separated.optional_count
	var profile_messages: Array = required if optional_count > 0 else visible
	var structured_request := _is_strict_structured_request(profile_messages)
	# A strict JSON plan may say "только строгий JSON"; the broad terse
	# marker "только с" must not give it the short reply token budget.
	var extended_direct := _is_extended_direct_request(profile_messages)
	var terse_request := not structured_request and not extended_direct and _is_explicit_terse_request(profile_messages)
	var max_tokens := _generation_budget(options, terse_request)
	if max_tokens == -2:
		return {"ok": false, "error": "Invalid Core token budget: expected integer -1..2147483647", "model_failure": false, "retryable": false, "failure_scope": "request_budget"}
	var request_timeout := maxf(0.0, float(options.get("timeout_seconds", DEFAULT_CHAT_TIMEOUT_SECONDS)))
	var wait_limits := CoreWaitPolicy.limits()
	var stall_timeout := float(wait_limits.stall_timeout_seconds)
	# Preserve an explicit per-request override without making it a total deadline.
	if options.has("timeout_seconds"): stall_timeout = request_timeout
	var total_timeout := float(wait_limits.total_timeout_seconds)
	var response_bytes := int(wait_limits.response_max_bytes)
	var payload := {
		"model": MODEL_ALIAS,
		"messages": visible,
		"temperature": float(options.get("temperature", 0.2)),
		"max_tokens": max_tokens,
		"stream": true,
		"return_progress": true
	}
	# Exact terse and strict structured responses do not benefit from hidden
	# reasoning tokens that can consume the whole request deadline before any
	# visible JSON is emitted. Current bundled llama.cpp maps the OpenAI-style
	# "none" override to enable_thinking=false. Normal conversations retain the
	# full reasoning path and strict JSON keeps the normal 2048-token ceiling.
	if (terse_request or structured_request or extended_direct) and not options.has("reasoning_effort"):
		payload["reasoning_effort"] = "none"
	elif options.has("reasoning_effort"):
		payload["reasoning_effort"] = str(options.get("reasoning_effort", ""))
	# Bundled llama.cpp supports grammar-backed JSON objects on this local
	# endpoint. Apply it only when the caller explicitly asks for strict JSON.
	if structured_request:
		payload["response_format"] = {"type": "json_object"}
	# The old 3200-byte estimate remains the zero-extra-call fast path.
	# Long trusted ordinary Chat is admitted only by the already-owned
	# engine's tokenizer. No Work/tool route receives this deferral.
	var adaptive := {}
	if not PromptBudget.fits(visible) and AdaptiveChatContext.can_defer(visible):
		var counted_at := Time.get_ticks_msec()
		var exact := await _count_adaptive_prompt_tokens(visible, payload, stop_check)
		if stop_check.is_valid() and bool(stop_check.call()):
			return {"ok":false,"error":"Core request cancelled","failure_scope":"cancelled","model_failure":false,"retryable":false,"cancelled":true}
		adaptive = AdaptiveChatContext.admit(int(exact.get("tokens",-1)),max_tokens,DEFAULT_CONTEXT_SIZE)
		if not adaptive.get("ok",false) and optional_count > 0:
			# One complete optional note, not a second model pass. If the
			# required prompt still fits the old conservative bound, retain
			# the previous safe behavior; otherwise count it once exactly.
			payload["messages"] = required
			if PromptBudget.fits(required) and max_tokens > 0 and PromptBudget.cost(required)+max_tokens+AdaptiveChatContext.TEMPLATE_SAFETY_TOKENS <= DEFAULT_CONTEXT_SIZE:
				adaptive = {"ok":true,"max_tokens":max_tokens,"context_tokens":DEFAULT_CONTEXT_SIZE,"method":"legacy_byte_fallback"}
			else:
				var mandatory_count := await _count_adaptive_prompt_tokens(required,payload,stop_check)
				if stop_check.is_valid() and bool(stop_check.call()):
					return {"ok":false,"error":"Core request cancelled","failure_scope":"cancelled","model_failure":false,"retryable":false,"cancelled":true}
				adaptive = AdaptiveChatContext.admit(int(mandatory_count.get("tokens",-1)),max_tokens,DEFAULT_CONTEXT_SIZE)
			adaptive["omitted_optional_knowledge"] = optional_count
		adaptive["count_ms"] = Time.get_ticks_msec()-counted_at
		if not adaptive.get("ok",false):
			var refused := PromptBudget.refusal()
			refused["context_admission"] = adaptive
			if adaptive.get("reason","") == "token_count_unavailable":
				refused["error"] = "Контекст запроса превышает безопасный предел локальной модели. Не удалось подтвердить точный объём; сократите запрос или разделите работу на части."
			return refused
		if not _owned_process_matches() or _abandoned_slot_pid > 0 or _slot_recovery_active or _retired_slot_still_exiting():
			return _slot_recovery_busy()
		max_tokens = int(adaptive.max_tokens)
		payload["max_tokens"] = max_tokens
		if OS.get_environment("TRENVOQ_SYNTHETIC_ROUTE_TRACE") == "1":
			print("TRENVOQ_ADAPTIVE_CONTEXT input_tokens=",adaptive.get("input_tokens",-1)," output_tokens=",max_tokens," count_ms=",adaptive.count_ms," omitted_knowledge=",adaptive.get("omitted_optional_knowledge",0))
	var trace_route := OS.get_environment("TRENVOQ_SYNTHETIC_ROUTE_TRACE") == "1"
	var trace_start := Time.get_ticks_msec()
	if trace_route:
		print("TRENVOQ_MODEL_REQUEST start_ms=",trace_start," terse=",terse_request," structured=",structured_request," max_tokens=",max_tokens," reasoning=",payload.get("reasoning_effort","default"))
	var response := await _request_progress_json(payload, stall_timeout, total_timeout, response_bytes, PORT, stop_check)
	if trace_route:
		var progress: Dictionary = response.get("progress", response)
		print("TRENVOQ_MODEL_REQUEST end_ms=", Time.get_ticks_msec(), " elapsed_ms=", Time.get_ticks_msec() - trace_start," ok=",bool(response.get("ok",false))," scope=",str(response.get("failure_scope","none"))," generated_bytes=",int(progress.get("generated_bytes",0))," prompt_tokens=",int(progress.get("prompt_tokens_processed",0)))
	if not bool(response.get("ok", false)): return response
	var data: Dictionary = response.get("data", {})
	var choices: Array = data.get("choices", [])
	if choices.is_empty() or not choices[0] is Dictionary:
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "AuroraFox Core вернул ответ без choices", "raw": data, "failure_scope": "request", "model_failure": false, "retryable": true}
	var message = choices[0].get("message", {})
	if not message is Dictionary:
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "AuroraFox Core вернул некорректное сообщение", "raw": data, "failure_scope": "request", "model_failure": false, "retryable": true}
	if trace_route:
		print("TRENVOQ_MODEL_RESULT answer_bytes=",str(message.get("content","")).to_utf8_buffer().size()," reasoning_bytes=",str(message.get("reasoning_content","")).to_utf8_buffer().size())
	return {"ok": true, "runtime": "aurora_core_desktop", "content": str(message.get("content", "")), "raw": data, "model": MODEL_ALIAS, "model_path": model_path, "max_tokens": max_tokens, "terse_request": terse_request, "structured_request": structured_request, "context_admission": adaptive}

func ensure_server(model_absolute_path: String) -> Dictionary:
	if not await _await_slot_recovery_gate():
		return _slot_recovery_busy()
	_begin_core_use()
	var result := await _ensure_server(model_absolute_path)
	_finish_core_use()
	return result

func _ensure_server(model_absolute_path: String) -> Dictionary:
	if not is_available():
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "Встроенный AuroraFox Core Engine отсутствует или повреждён", "installer": installer_path()}

	# Multiple messages can arrive while the first on-demand startup is loading.
	# Join the same bounded startup instead of spawning competing engine processes.
	if starting:
		return await _wait_for_existing_start(model_absolute_path)

	if server_pid > 0 and OS.is_process_running(server_pid) and active_model == model_absolute_path:
		var health := await _request_json("/health", HTTPClient.METHOD_GET, {}, 2.0)
		if bool(health.get("ok", false)): return {"ok": true, "runtime": "aurora_core_desktop", "reused": true}
		stop()

	starting = true
	var exe := engine_path()
	var profile := current_memory_profile()
	var args := PackedStringArray([
		"-m", model_absolute_path,
		"--host", HOST,
		"--port", str(PORT),
		"--ctx-size", str(profile.context_size),
		"--parallel", str(profile.parallel_slots),
		"--threads", str(profile.threads),
		"--threads-batch", str(profile.threads),
		"--batch-size", str(profile.batch_size),
		"--ubatch-size", str(profile.ubatch_size),
		"--alias", MODEL_ALIAS,
		"--jinja"
	])
	# On small machines don't keep extra prompt snapshots in RAM. The active
	# conversation's KV and the mmap'd weights still belong to llama.cpp.
	if bool(profile.light_memory):
		args.append_array(PackedStringArray(["--cache-ram", str(profile.prompt_cache_ram_mib)]))
	# Opt-in CI synthetic benchmark log; normal private chat enables no file log.
	var benchmark_log := OS.get_environment("AURORAFOX_BENCHMARK_CORE_LOG_PATH")
	if not benchmark_log.is_empty():
		args.append_array(PackedStringArray(["--log-file", benchmark_log]))
	server_pid = OS.create_process(exe, args, false)
	_owned_process_start = _linux_process_start(server_pid)
	if server_pid <= 0:
		starting = false
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "Не удалось запустить встроенный AuroraFox Core Engine", "engine": exe}
	active_model = model_absolute_path
	var launched_pid := server_pid
	var health_state := await _wait_for_start_health(launched_pid, _startup_ticks_ms() + STARTUP_TIMEOUT_MS)
	if health_state == "cancelled":
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "Подготовка AuroraFox Core отменена", "failure_scope": "cancelled", "model_failure": false, "retryable": false}
	starting = false
	if health_state == "ready":
		return {"ok": true, "runtime": "aurora_core_desktop", "engine": exe, "pid": launched_pid}
	if health_state == "exited":
		server_pid = 0
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "AuroraFox Core Engine завершился во время загрузки встроенного AI"}
	stop()
	return {"ok": false, "runtime": "aurora_core_desktop", "error": "AuroraFox Core не успел подготовиться за 120 секунд"}

func _startup_ticks_ms() -> int:
	return Time.get_ticks_msec()

func _wait_for_start_health(launched_pid: int, deadline_ms: int) -> String:
	while true:
		# A stopped or replaced launch must not accept a late /health from
		# another process, reset its state, or kill it on this deadline.
		if not starting or server_pid != launched_pid:
			return "cancelled"
		if not _owned_process_matches():
			return "exited"
		var remaining_ms := deadline_ms - _startup_ticks_ms()
		if remaining_ms <= 0:
			return "timeout"
		var health := await _request_json("/health", HTTPClient.METHOD_GET, {}, minf(STARTUP_PROBE_MAX_SECONDS, remaining_ms / 1000.0))
		if not starting or server_pid != launched_pid:
			return "cancelled"
		if not _owned_process_matches():
			return "exited"
		remaining_ms = deadline_ms - _startup_ticks_ms()
		if remaining_ms <= 0:
			return "timeout"
		if bool(health.get("ok", false)):
			return "ready"
		await get_tree().create_timer(minf(STARTUP_BACKOFF_MAX_SECONDS, remaining_ms / 1000.0), true, false, true).timeout
	return "timeout"

func _wait_for_existing_start(model_absolute_path: String) -> Dictionary:
	for _attempt in range(JOINED_WARMUP_ATTEMPTS):
		if not starting:
			if server_pid > 0 and OS.is_process_running(server_pid) and active_model == model_absolute_path:
				var final_health := await _request_json("/health", HTTPClient.METHOD_GET, {}, 2.0)
				if bool(final_health.get("ok", false)):
					return {"ok": true, "runtime": "aurora_core_desktop", "reused": true, "joined_warmup": true}
			return {"ok": false, "runtime": "aurora_core_desktop", "error": "Фоновая подготовка AuroraFox Core завершилась неуспешно"}
		if active_model != model_absolute_path and not active_model.is_empty():
			return {"ok": false, "runtime": "aurora_core_desktop", "error": "AuroraFox Core занят подготовкой другого внутреннего профиля"}
		await get_tree().create_timer(0.25).timeout
	return {
		"ok": false,
		"runtime": "aurora_core_desktop",
		"error": "AuroraFox Core продолжает подготовку в фоне; повторите запрос через несколько секунд",
		"failure_scope": "startup",
		"model_failure": false,
		"retryable": true,
		"background_warmup_continues": true
	}

func _slot_recovery_busy() -> Dictionary:
	return {"ok": false, "runtime": "aurora_core_desktop", "error": "AuroraFox Core освобождает предыдущий запрос; повторите новый запрос через несколько секунд", "failure_scope": "slot_recovery", "model_failure": false, "retryable": false}

func _retired_slot_still_exiting() -> bool:
	if _retired_slot_pid <= 0:
		return false
	var running := OS.is_process_running(_retired_slot_pid)
	if OS.get_name() == "Linux":
		running = running and not _retired_slot_start.is_empty() and _linux_process_start(_retired_slot_pid) == _retired_slot_start
	if not running:
		_retired_slot_pid = 0
		_retired_slot_start = ""
	return running

func _await_slot_recovery_gate() -> bool:
	# New calls wait outside Core-use accounting: an already recovering caller
	# can finish without being mistaken for a competing active generation.
	var deadline := Time.get_ticks_msec() + SLOT_RECOVERY_GRACE_MSEC + SLOT_RETIRE_GRACE_MSEC + 500
	while _slot_recovery_active and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if _slot_recovery_active:
		return false
	if _abandoned_slot_pid > 0 and _active_core_uses == 0:
		await _recover_abandoned_slot(0)
	return not _slot_recovery_active and _abandoned_slot_pid == 0 and not _retired_slot_still_exiting()

func _slot_recovery_safe(pid: int, identity: String, max_core_uses: int) -> bool:
	return pid > 0 and server_pid == pid and _owned_process_start == identity \
		and _abandoned_slot_pid == pid and _abandoned_slot_start == identity \
		and not starting and _active_streams.is_empty() and _active_core_uses <= max_core_uses \
		and _owned_process_matches()

func _slot_released(response: Dictionary) -> bool:
	if not bool(response.get("ok", false)):
		return false
	var slots = response.get("data")
	if not slots is Array or slots.size() != DEFAULT_PARALLEL_SLOTS:
		return false
	for slot in slots:
		if not slot is Dictionary or not slot.has("is_processing") or not slot["is_processing"] is bool or slot["is_processing"]:
			return false
	return true

func _recover_abandoned_slot(max_core_uses: int) -> String:
	if _slot_recovery_active or _abandoned_slot_pid <= 0:
		return ""
	var pid := _abandoned_slot_pid
	var identity := _abandoned_slot_start
	if server_pid != pid or _owned_process_start != identity or not _owned_process_matches():
		# The original child already exited or was replaced. Never touch the replacement.
		_abandoned_slot_pid = 0
		_abandoned_slot_start = ""
		return "already_exited"
	if not _slot_recovery_safe(pid, identity, max_core_uses):
		return ""
	_slot_recovery_active = true
	var deadline := Time.get_ticks_msec() + SLOT_RECOVERY_GRACE_MSEC
	while Time.get_ticks_msec() < deadline:
		var remaining := float(deadline - Time.get_ticks_msec()) / 1000.0
		if remaining <= 0.0:
			break
		var status := await _request_json("/slots", HTTPClient.METHOD_GET, {}, minf(SLOT_RECOVERY_PROBE_SECONDS, remaining))
		if not _slot_recovery_safe(pid, identity, max_core_uses):
			_slot_recovery_active = false
			return "deferred"
		if _slot_released(status):
			_abandoned_slot_pid = 0
			_abandoned_slot_start = ""
			_slot_recovery_active = false
			return "released"
		var delay := minf(SLOT_RECOVERY_BACKOFF_SECONDS, float(deadline - Time.get_ticks_msec()) / 1000.0)
		if delay > 0.0:
			await get_tree().create_timer(delay, true, false, true).timeout
	if not _slot_recovery_safe(pid, identity, max_core_uses):
		_slot_recovery_active = false
		return "deferred"
	# Only our registered child, with no remaining streams or competing
	# Core uses. If it refuses to exit, do not launch another against its port.
	stop()
	_retired_slot_pid = pid
	_retired_slot_start = identity
	var exit_deadline := Time.get_ticks_msec() + SLOT_RETIRE_GRACE_MSEC
	while _retired_slot_still_exiting() and Time.get_ticks_msec() < exit_deadline:
		await get_tree().process_frame
	var exited := not _retired_slot_still_exiting()
	_slot_recovery_active = false
	return "retired" if exited else "retiring"

func cancel_active_requests() -> void:
	_stream_cancel_epoch += 1
	for client in _active_streams: client.close()

func stop(force := false) -> void:
	cancel_active_requests()
	# A foreground chat can time out its short join while the background loader
	# still legitimately owns the same llama-server startup. Generic recovery
	# must not kill that process and reset a slow machine back to zero. Explicit
	# teardown remains available through force=true from _exit_tree().
	if starting and not force:
		return
	if _owned_process_matches(): OS.kill(server_pid)
	if is_instance_valid(_idle_timer):
		_idle_timer.stop()
	_owned_process_start = ""
	_abandoned_slot_pid = 0
	_abandoned_slot_start = ""
	server_pid = 0
	active_model = ""
	starting = false

func runtime_info() -> Dictionary:
	return {
		"backend": "AuroraFox Core Engine",
		"engine_installed": is_available(),
		"engine_path": engine_path(),
		"installer": installer_path(),
		"running": server_pid > 0 and OS.is_process_running(server_pid),
		"starting": starting,
		"pid": server_pid,
		"active_model": active_model,
		"endpoint": BASE_URL,
		"default_chat_max_tokens": DEFAULT_CHAT_MAX_TOKENS,
		"terse_chat_max_tokens": TERSE_CHAT_MAX_TOKENS,
		"default_chat_timeout_seconds": DEFAULT_CHAT_TIMEOUT_SECONDS,
		"request_wait_policy": "confirmed_progress",
		"owner_wait_limits": CoreWaitPolicy.limits(),
		"owner_generation_tokens": {"chat": OwnerResourcePolicy.value("chat_max_tokens"), "terse": OwnerResourcePolicy.value("terse_max_tokens")},
	}.merged(current_memory_profile())


func _is_extended_direct_request(messages: Array) -> bool:
	# Only the trusted first system message can opt into this reply profile.
	return not messages.is_empty() and messages[0] is Dictionary and str(messages[0].get("role", "")) == "system" and str(messages[0].get("content", "")).begins_with("[AURORA_DIRECT_CHAT_EXTENDED]")

func _is_explicit_terse_request(messages: Array) -> bool:
	var prompt := ""
	for message in messages:
		if message is Dictionary and str(message.get("role", "")) == "system" and str(message.get("content", "")).contains("[AURORA_DIRECT_CHAT]"):
			return true
	for i in range(messages.size() - 1, -1, -1):
		if messages[i] is Dictionary and str(messages[i].get("role", "")) == "user":
			prompt = str(messages[i].get("content", "")).to_lower().strip_edges()
			break
	if prompt.is_empty():
		return false
	var markers := [
		"reply only", "reply exactly", "output exactly", "nothing else",
		"one word", "one short", "только с", "ответь ровно", "выведи ровно",
		"ничего больше", "одной короткой", "только маркер", "только кодовое"
	]
	for marker in markers:
		if prompt.contains(marker):
			return true
	return false

func _is_strict_structured_request(messages: Array) -> bool:
	var prompt := ""
	for i in range(messages.size() - 1, -1, -1):
		if messages[i] is Dictionary and str(messages[i].get("role", "")) == "user":
			prompt = str(messages[i].get("content", "")).to_lower()
			break
	return (
		prompt.contains("return strict json only")
		or prompt.contains("return one strict json object only")
		or prompt.contains("верни только строгий json")
	)

# Only already-owned server; exact template rendering and tokenizer
# endpoints do not launch a generation slot or a second model.
func _count_adaptive_prompt_tokens(messages: Array, payload: Dictionary, stop_check: Callable) -> Dictionary:
	if not _owned_process_matches() or not AdaptiveChatContext.can_defer(messages):
		return {}
	var template := {"messages":messages,"add_generation_prompt":true}
	if payload.has("reasoning_effort"):
		template["reasoning_effort"] = payload.reasoning_effort
	var rendered := await _request_json_bounded("/apply-template",HTTPClient.METHOD_POST,template,3.0,1024*1024)
	if stop_check.is_valid() and bool(stop_check.call()): return {}
	if not _owned_process_matches() or not rendered.get("ok",false): return {}
	var data = rendered.get("data",{})
	if not data is Dictionary or not data.get("prompt") is String: return {}
	var prompt: String = data.prompt
	if prompt.is_empty() or prompt.to_utf8_buffer().size() > AdaptiveChatContext.MAX_COUNT_BYTES+16384: return {}
	# GGUF tokenizer.add_bos_token=false; the full chat template already
	# contains role/generation markers. Parse them as special tokens.
	var tokenized := await _request_json_bounded("/tokenize",HTTPClient.METHOD_POST,{"content":prompt,"add_special":false,"parse_special":true},3.0,1024*1024)
	if not _owned_process_matches() or not tokenized.get("ok",false): return {}
	var tokens = tokenized.get("data",{}).get("tokens",null)
	if not tokens is Array or tokens.is_empty(): return {}
	for token in tokens:
		if not (token is int or (token is float and is_finite(token) and floor(token)==token)): return {}
	return {"tokens":tokens.size()}

func _request_json(path: String, method: HTTPClient.Method, payload: Dictionary, timeout: float) -> Dictionary:
	return await _request_json_bounded(path,method,payload,timeout,-1)

func _request_json_bounded(path: String, method: HTTPClient.Method, payload: Dictionary, timeout: float, body_limit: int) -> Dictionary:
	var req := HTTPRequest.new()
	req.timeout = timeout
	if body_limit > 0: req.body_size_limit = body_limit
	add_child(req)
	var body := "" if payload.is_empty() else JSON.stringify(payload)
	var headers := PackedStringArray(["Content-Type: application/json"])
	var err := req.request(BASE_URL + path, headers, method, body)
	if err != OK:
		req.queue_free()
		return {"ok": false, "runtime": "aurora_core_desktop", "error": "Core Engine request: %s" % error_string(err), "failure_scope": "request", "model_failure": false, "retryable": true}
	var result: Array = await req.request_completed
	req.queue_free()
	var transport_result := int(result[0])
	var code := int(result[1])
	var raw := (result[3] as PackedByteArray).get_string_from_utf8()
	if transport_result != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "runtime": "aurora_core_desktop", "http": code, "transport_result": transport_result, "error": "Core Engine request failed: transport result %d" % transport_result, "failure_scope": "request", "model_failure": false, "retryable": true}
	var parsed = null
	if not raw.strip_edges().is_empty():
		parsed = JSON.parse_string(raw)
	if code >= 200 and code < 300:
		if not parsed is Dictionary and not (path == "/slots" and parsed is Array):
			var detail := "empty response" if raw.strip_edges().is_empty() else "invalid JSON response"
			return {"ok": false, "runtime": "aurora_core_desktop", "http": code, "error": "Core Engine returned %s" % detail, "raw": OwnerResourcePolicy.clip(raw, "core_http_error_chars"), "failure_scope": "request", "model_failure": false, "retryable": true}
		return {"ok": true, "http": code, "data": parsed, "raw": raw}
	return {"ok": false, "runtime": "aurora_core_desktop", "http": code, "error": OwnerResourcePolicy.clip(raw, "core_http_error_chars")}

func _candidate_roots() -> Array[String]:
	return [
		OS.get_executable_path().get_base_dir().path_join("core_runtime"),
		ProjectSettings.globalize_path("res://core_runtime")
	]

func _valid_engine_file(path: String) -> bool:
	if not FileAccess.file_exists(path): return false
	if OS.get_name() != "Linux": return true
	return (FileAccess.get_unix_permissions(path) & 0x49) != 0

func _find_server_recursive(root: String, executable: String, depth: int) -> String:
	if depth < 0 or not DirAccess.dir_exists_absolute(root): return ""
	var dir := DirAccess.open(root)
	if dir == null: return ""
	dir.list_dir_begin()
	while true:
		var name := dir.get_next()
		if name.is_empty(): break
		if name in [".", ".."]: continue
		var is_dir := dir.current_is_dir()
		var full := root.path_join(name)
		if not is_dir and name.to_lower() == executable and _valid_engine_file(full):
			dir.list_dir_end()
			return full
		if is_dir and depth > 0:
			var found := _find_server_recursive(full, executable, depth - 1)
			if not found.is_empty():
				dir.list_dir_end()
				return found
	dir.list_dir_end()
	return ""


func _request_progress_json(payload: Dictionary, stall_seconds: float, total_seconds: float, byte_budget: int, port: int = PORT, stop_check: Callable = Callable()) -> Dictionary:
	var client := HTTPClient.new()
	var stream := CoreProgressStream.new()
	stream.configure(Time.get_ticks_msec(), stall_seconds, total_seconds, byte_budget)
	var epoch := _stream_cancel_epoch
	var request_pid := server_pid if port == PORT else 0
	var request_identity := _owned_process_start
	_active_streams.append(client)
	var failure := ""
	var scope := "request"
	var response_code := 0
	var sent := false
	var submitted := false
	var headers_read := false
	var err := client.connect_to_host(HOST, port)
	if err != OK: failure = "Core connection failed: %s" % error_string(err)
	while failure.is_empty() and not stream.done:
		if epoch != _stream_cancel_epoch or (stop_check.is_valid() and bool(stop_check.call())):
			failure = "Core request cancelled"
			scope = "cancelled"
			break
		var timeout_reason := stream.timeout_reason(Time.get_ticks_msec())
		if not timeout_reason.is_empty():
			failure = "Core request deadline: %s" % timeout_reason
			scope = timeout_reason
			break
		err = client.poll()
		if err != OK:
			failure = "Core transport failed: %s" % error_string(err)
			break
		var status := client.get_status()
		if status == HTTPClient.STATUS_CONNECTED and not sent:
			err = client.request(HTTPClient.METHOD_POST, "/v1/chat/completions", PackedStringArray(["Content-Type: application/json", "Accept: text/event-stream"]), JSON.stringify(payload))
			if err != OK: failure = "Core request failed: %s" % error_string(err)
			submitted = err == OK
			sent = true
		if client.has_response() and not headers_read:
			headers_read = true
			response_code = client.get_response_code()
			if response_code < 200 or response_code >= 300:
				failure = "Core HTTP error %d" % response_code
		if status == HTTPClient.STATUS_BODY and failure.is_empty():
			var bytes := client.read_response_body_chunk()
			if not bytes.is_empty(): stream.feed(bytes, Time.get_ticks_msec())
			if not stream.error.is_empty():
				failure = stream.error
				scope = "response_budget" if failure.contains("byte budget") else "protocol"
		elif sent and headers_read and status in [HTTPClient.STATUS_CONNECTED, HTTPClient.STATUS_DISCONNECTED]:
			failure = "Core stream ended before a complete response"
		elif sent and status == HTTPClient.STATUS_DISCONNECTED:
			failure = "Core disconnected before a complete response"
		elif status in [HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR]:
			failure = "Core connection failed with status %d" % status
		if failure.is_empty() and not stream.done: await get_tree().process_frame
	client.close()
	_active_streams.erase(client)
	if not failure.is_empty():
		# A POST that reached the owned engine may outlive transport closure.
		# Low-level fixture/foreign ports and requests that never sent are excluded.
		if submitted and request_pid > 0 and request_pid == server_pid and request_identity == _owned_process_start and _owned_process_matches():
			_abandoned_slot_pid = request_pid
			_abandoned_slot_start = request_identity
		return {"ok": false, "runtime": "aurora_core_desktop", "http": response_code, "error": failure, "failure_scope": scope, "model_failure": false, "retryable": scope == "request" and not (submitted and request_pid > 0), "cancelled": scope == "cancelled", "prompt_tokens_processed": stream.processed, "generated_bytes": stream.generated_bytes}
	return {"ok": true, "http": response_code, "data": stream.result(), "progress": {"prompt_tokens_processed": stream.processed, "generated_bytes": stream.generated_bytes, "received_bytes": stream.received_bytes}}

func _generation_budget(options: Dictionary, terse_request: bool) -> int:
	var default_max_tokens := OwnerResourcePolicy.value("terse_max_tokens" if terse_request else "chat_max_tokens")
	var candidate = options.get("max_tokens", default_max_tokens)
	if not (candidate is int or candidate is float): return -2
	var number := float(candidate)
	if not is_finite(number) or number != floor(number) or number < -1 or number > 2147483647.0: return -2
	var requested_tokens := int(candidate)
	# llama.cpp -1 disables the token ceiling, not the real model context capacity.
	return -1 if requested_tokens <= 0 else requested_tokens
