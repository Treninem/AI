class_name FileIntelligenceClient
extends Node

const BASE_URL := "http://127.0.0.1:8767"
const ANDROID_OCR_EXTENSIONS := ["pdf", "png", "jpg", "jpeg", "webp", "bmp", "tif", "tiff"]

# Windows File Intelligence resource budgets are owner settings. They are
# exported to the local backend process before startup/restart, so changing a
# value does not require editing source or environment variables by hand.
const OWNER_LIMIT_DEFAULTS := {
	"path_max_chars": 8192,
	"question_max_chars": 12000,
	"query_max_chars": 1000,
	"cache_max_bytes": 536870912,
	"epub_max_chapters": 2000,
	"archive_text_entry_max": 4194304,
	"archive_text_entries": 24,
	"vision_timeout_seconds": 180,
	"ollama_health_timeout_ms": 1500,
	"voice_health_timeout_ms": 1500,
	"stt_timeout_seconds": 300,
	"video_timeout_seconds": 240,
	"video_max_frames": 8,
	"video_frame_interval_seconds": 30,
	"video_frame_max_width": 1280,
	"vision_image_max_width": 2048,

	"max_file_bytes": 1024 * 1024 * 1024,
	"max_text_chars": 160000,
	"request_max_text_chars": 500000,
	"spreadsheet_max_cells": 50000,
	"xls_max_rows": 10000,
	"tree_max_items": 5000,
	"search_max_results": 100,
	"search_excerpt_chars": 1200,
	"archive_listing_max_chars": 40000,
	"archive_listing_percent": 25,
	"archive_max_entries": 5000,
	"archive_max_expanded": 512 * 1024 * 1024,
	"archive_text_member_max": 8 * 1024 * 1024,
	"archive_text_total_max": 32 * 1024 * 1024,
	"ocr_max_pdf_bytes": 256 * 1024 * 1024,
	"ocr_max_pdf_pages": 1000,
	"ocr_max_pages": 500,
	"analysis_timeout_seconds": 600,
	"client_health_timeout_seconds": 4,
	"client_tree_timeout_seconds": 60,
	"client_cache_timeout_seconds": 30,
	"android_pending_file_jobs": 8,
	"ocr_max_input_pixels": 64000000,
	"ocr_max_render_pixels": 8000000,
	"ocr_max_render_scale_percent": 200
}
const OWNER_LIMIT_MINIMUMS := {
	"path_max_chars": 1,
	"question_max_chars": 1,
	"query_max_chars": 1,
	"cache_max_bytes": 0,
	"epub_max_chapters": 1,
	"archive_text_entry_max": 1,
	"archive_text_entries": 1,
	"vision_timeout_seconds": 0,
	"ollama_health_timeout_ms": 0,
	"voice_health_timeout_ms": 0,
	"stt_timeout_seconds": 0,
	"video_timeout_seconds": 0,
	"video_max_frames": 1,
	"video_frame_interval_seconds": 1,
	"video_frame_max_width": 1,
	"vision_image_max_width": 1,

	"max_file_bytes": 1,
	"max_text_chars": 1,
	"request_max_text_chars": 1,
	"spreadsheet_max_cells": 1,
	"xls_max_rows": 1,
	"tree_max_items": 1,
	"search_max_results": 1,
	"search_excerpt_chars": 1,
	"archive_listing_max_chars": 0,
	"archive_listing_percent": 0,
	"archive_max_entries": 1,
	"archive_max_expanded": 1,
	"archive_text_member_max": 1,
	"archive_text_total_max": 1,
	"ocr_max_pdf_bytes": 1,
	"ocr_max_pdf_pages": 1,
	"ocr_max_pages": 1,
	"analysis_timeout_seconds": 1,
	"client_health_timeout_seconds": 0,
	"client_tree_timeout_seconds": 0,
	"client_cache_timeout_seconds": 0,
	"android_pending_file_jobs": 1,
	"ocr_max_input_pixels": 1,
	"ocr_max_render_pixels": 1,
	"ocr_max_render_scale_percent": 0
}
const OWNER_LIMIT_ENV := {
	"path_max_chars": "AURORAFOX_FILE_PATH_MAX_CHARS",
	"question_max_chars": "AURORAFOX_FILE_QUESTION_MAX_CHARS",
	"query_max_chars": "AURORAFOX_FILE_QUERY_MAX_CHARS",
	"cache_max_bytes": "AURORAFOX_FILE_CACHE_MAX_BYTES",
	"epub_max_chapters": "AURORAFOX_EPUB_MAX_CHAPTERS",
	"archive_text_entry_max": "AURORAFOX_ARCHIVE_TEXT_ENTRY_MAX",
	"archive_text_entries": "AURORAFOX_ARCHIVE_TEXT_ENTRIES",
	"vision_timeout_seconds": "AURORAFOX_FILE_VISION_TIMEOUT_SECONDS",
	"ollama_health_timeout_ms": "AURORAFOX_FILE_OLLAMA_HEALTH_TIMEOUT_MS",
	"voice_health_timeout_ms": "AURORAFOX_FILE_VOICE_HEALTH_TIMEOUT_MS",
	"stt_timeout_seconds": "AURORAFOX_FILE_STT_TIMEOUT_SECONDS",
	"video_timeout_seconds": "AURORAFOX_FILE_VIDEO_TIMEOUT_SECONDS",
	"video_max_frames": "AURORAFOX_FILE_VIDEO_MAX_FRAMES",
	"video_frame_interval_seconds": "AURORAFOX_FILE_VIDEO_FRAME_INTERVAL_SECONDS",
	"video_frame_max_width": "AURORAFOX_FILE_VIDEO_FRAME_MAX_WIDTH",
	"vision_image_max_width": "AURORAFOX_FILE_VISION_IMAGE_MAX_WIDTH",

	"max_file_bytes": "AURORAFOX_FILE_MAX_BYTES",
	"max_text_chars": "AURORAFOX_FILE_MAX_TEXT",
	"request_max_text_chars": "AURORAFOX_FILE_REQUEST_MAX_TEXT",
	"spreadsheet_max_cells": "AURORAFOX_FILE_SPREADSHEET_MAX_CELLS",
	"xls_max_rows": "AURORAFOX_FILE_XLS_MAX_ROWS",
	"tree_max_items": "AURORAFOX_FILE_TREE_MAX_ITEMS",
	"search_max_results": "AURORAFOX_FILE_SEARCH_MAX_RESULTS",
	"search_excerpt_chars": "AURORAFOX_FILE_SEARCH_EXCERPT_CHARS",
	"archive_listing_max_chars": "AURORAFOX_ARCHIVE_LISTING_MAX_CHARS",
	"archive_listing_percent": "AURORAFOX_ARCHIVE_LISTING_PERCENT",
	"archive_max_entries": "AURORAFOX_ARCHIVE_MAX_ENTRIES",
	"archive_max_expanded": "AURORAFOX_ARCHIVE_MAX_EXPANDED",
	"archive_text_member_max": "AURORAFOX_ARCHIVE_TEXT_MEMBER_MAX",
	"archive_text_total_max": "AURORAFOX_ARCHIVE_TEXT_TOTAL_MAX",
	"ocr_max_pdf_bytes": "AURORAFOX_OCR_MAX_PDF_BYTES",
	"ocr_max_pdf_pages": "AURORAFOX_OCR_MAX_PDF_PAGES",
	"ocr_max_pages": "AURORAFOX_OCR_MAX_PAGES",
	"ocr_max_input_pixels": "AURORAFOX_OCR_MAX_INPUT_PIXELS",
	"ocr_max_render_pixels": "AURORAFOX_OCR_MAX_RENDER_PIXELS",
	"ocr_max_render_scale_percent": "AURORAFOX_OCR_MAX_RENDER_SCALE_PERCENT"
}

var owner_limits_path := OwnerLimitPersistence.PATH
var _owner_limits_loaded := false
var _owner_persistence_error := ""

var backend_pid := 0
var runtime_root := ""
var _active_request: HTTPRequest = null
var _active_android_job_id := ""
var _cancel_requested := false
var _analysis_admitted := false
var _analysis_cancel_uncertain := false
var _setup_probe_active := false
var _cache_clear_active := false

func _ready() -> void:
	_export_owner_limits_to_environment()

func owner_limits() -> Dictionary:
	_load_owner_limits()
	var result := {}
	for key in OWNER_LIMIT_DEFAULTS:
		var minimum := int(OWNER_LIMIT_MINIMUMS.get(key, 1))
		result[key] = maxi(minimum, int(ProjectSettings.get_setting("aurorafox/files/" + str(key), OWNER_LIMIT_DEFAULTS[key])))
	# A percentage cannot allocate more than the entire request budget.
	result["archive_listing_percent"] = mini(100, int(result["archive_listing_percent"]))
	if not _owner_persistence_error.is_empty(): result["persistence_error"] = _owner_persistence_error
	result["owner_adjustable"] = true
	result["backend_restart_on_apply"] = OS.get_name() == "Windows"
	return result

func _load_owner_limits() -> void:
	if _owner_limits_loaded: return
	_owner_limits_loaded = true
	var loaded := OwnerLimitPersistence.load_group("files", owner_limits_path)
	if not loaded.ok:
		_owner_persistence_error = str(loaded.error)
		return
	for key in OWNER_LIMIT_DEFAULTS:
		if not loaded.values.has(key): continue
		var candidate = loaded.values[key]
		if _valid_owner_value(key, candidate):
			ProjectSettings.set_setting("aurorafox/files/" + str(key), int(candidate))
		else:
			_owner_persistence_error = "Некорректное сохранённое ограничение обработки файлов: " + str(key)

func _valid_owner_value(key: String, value: Variant) -> bool:
	return OwnerLimitPersistence.valid_number(value, float(OWNER_LIMIT_MINIMUMS.get(key, 1))) and (key != "archive_listing_percent" or float(value) <= 100.0)

func apply_owner_limits(overrides: Dictionary, persist := false, restart := true) -> Dictionary:
	for key in overrides:
		if not OWNER_LIMIT_DEFAULTS.has(key): return {"ok": false, "error": "Неизвестный параметр ограничения: " + str(key)}
	var current := owner_limits()
	var next_limits: Dictionary = {}
	for key in OWNER_LIMIT_DEFAULTS:
		var candidate = overrides.get(key, current[key])
		if not _valid_owner_value(key, candidate): return {"ok": false, "error": "Недопустимое ограничение обработки файлов: " + str(key)}
		next_limits[key] = int(candidate)
	if persist:
		var saved := OwnerLimitPersistence.save_group("files", next_limits, owner_limits_path)
		if saved != OK: return {"ok": false, "error": "Не удалось сохранить ограничения обработки файлов: " + error_string(saved)}
	for key in next_limits: ProjectSettings.set_setting("aurorafox/files/" + str(key), next_limits[key])
	_owner_persistence_error = ""
	_export_owner_limits_to_environment()
	if restart and OS.get_name() == "Windows": restart_backend()
	var result := owner_limits()
	result["ok"] = true
	return result

func _export_owner_limits_to_environment() -> void:
	var limits := owner_limits()
	for key in OWNER_LIMIT_ENV:
		OS.set_environment(str(OWNER_LIMIT_ENV[key]), str(int(limits.get(key, OWNER_LIMIT_DEFAULTS[key]))))

func _exit_tree() -> void:
	if _active_request != null:
		_active_request.cancel_request()
		_active_request = null
	if OS.get_name() == "Android" and not _active_android_job_id.is_empty() and Engine.has_singleton("AuroraFoxRuntime"):
		var plugin := Engine.get_singleton("AuroraFoxRuntime")
		# Godot Android release singletons expose @UsedByGodot methods through
		# call(), but has_method() can incorrectly report false (see
		# AndroidLocalRuntime). The job id exists only after this known API was
		# called successfully, so cancel directly and fail closed nowhere else.
		if plugin != null:
			plugin.call("cancelAnalyzeLocalFile", _active_android_job_id)
		_active_android_job_id = ""
	if OS.get_name() == "Windows":
		# The app-owned idle supervisor will drain active parsing and writes,
		# then exit. Do not send a shutdown request to an unknown fixed port.
		backend_pid = 0

func health() -> Dictionary:
	if OS.get_name() == "Android":
		if not Engine.has_singleton("AuroraFoxRuntime"):
			return {"ok": false, "error": "Модуль Android недоступен."}
		var plugin := Engine.get_singleton("AuroraFoxRuntime")
		var raw = plugin.call("getCapabilitiesJson")
		var caps = JSON.parse_string(str(raw))
		if not caps is Dictionary:
			return {"ok": false, "error": "Не удалось проверить возможности модуля Android."}
		var file_ready := bool(caps.get("file_intelligence", false))
		var ocr_ready := bool(caps.get("local_ocr", false))
		var warnings: Array[String] = []
		if not file_ready:
			warnings.append("Модуль обработки файлов Android недоступен.")
		elif not ocr_ready:
			warnings.append("Распознавание текста на изображениях недоступно; обычные файлы можно обрабатывать.")
		return {
			"ok": file_ready,
			"backend": "AuroraFileIntelligence",
			"runtime": "android-native",
			"vision_online": false,
			"vision_model": "",
			"voice_online": bool(caps.get("sherpa_stt", false)),
			"local_tts": bool(caps.get("local_tts", false)),
			"local_ocr": ocr_ready,
			"ocr": caps.get("local_ocr_health", {}),
			"cancellation_supported": bool(caps.get("file_analysis_cancel", false)),
			"external_ai_required": false,
			"capabilities": caps,
			"warnings": warnings
		}
	if OS.get_name() != "Windows":
		return {"ok": false, "error": "Обработка файлов на этой платформе пока недоступна.", "platform": OS.get_name()}
	var status := await _request("/health", HTTPClient.METHOD_GET, {}, _client_timeout("client_health_timeout_seconds"), false, false)
	if bool(status.get("ok", false)):
		status["cancellation_supported"] = true
	elif bool(status.get("connection_unavailable", false)) and runtime_is_installed():
		return {"ok": false, "standby": true, "runtime_installed": true}
	return status

func is_processing_busy() -> bool:
	return _analysis_admitted or _setup_probe_active or _analysis_cancel_uncertain or _cache_clear_active

func analyze_file(path: String, question := "", visual := true, max_chars := 160000) -> Dictionary:
	if TrenvoqModuleSetupOperation.any_busy():
		return {"ok":false, "error":"Дождитесь завершения подготовки модуля.", "busy":true}
	if _analysis_admitted or _setup_probe_active or _cache_clear_active:
		return {"ok":false, "error":"Другая операция с файлами ещё не завершена.", "busy":true}
	_analysis_admitted = true
	if _analysis_cancel_uncertain and OS.get_name() == "Windows":
		var state := await _request("/analysis_state", HTTPClient.METHOD_GET, {}, 2.0, false, false)
		var runtime := _find_runtime()
		var expected := "portable" if bool(runtime.get("portable")) else "managed"
		if (backend_pid > 0 and not OS.is_process_running(backend_pid)) or (state.get("ok") == true and state.get("backend") == "AuroraFileIntelligence" and state.get("runtime") == expected and state.get("busy") == false):
			_analysis_cancel_uncertain = false
		else:
			_analysis_admitted = false
			return {"ok":false, "error":"Предыдущая обработка ещё не завершена. Повторите позже.", "busy":true}
	var result := await _analyze_file_owned(path, question, visual, max_chars)
	_analysis_admitted = false
	return result

func _analyze_file_owned(path: String, question := "", visual := true, max_chars := 160000) -> Dictionary:
	_cancel_requested = false
	if OS.get_name() == "Android":
		if not Engine.has_singleton("AuroraFoxRuntime"):
			return {"ok": false, "error": "Модуль Android недоступен."}
		var private_path := _android_private_copy(path)
		if private_path.is_empty():
			return {"ok": false, "error": "Не удалось скопировать выбранный файл в защищённую область приложения."}
		var plugin := Engine.get_singleton("AuroraFoxRuntime")
		var extension := path.get_extension().to_lower()
		# Do not use Object.has_method() here. In a release Android APK it may
		# hide a callable @UsedByGodot plugin method and incorrectly turn local
		# OCR into an "unsupported" external-AI error.
		var limits := _native_budget_snapshot(owner_limits())
		var bounded_chars := clampi(max_chars, 1, int(limits.get("request_max_text_chars", 500000)))
		limits["_request_max_chars"] = bounded_chars
		var async_result: Dictionary = await _analyze_android_job(plugin, private_path, question, visual, limits)
		if extension in ANDROID_OCR_EXTENSIONS:
			async_result = _validate_android_ocr_result(async_result)
		return _decorate_android_result(async_result, path, private_path, bounded_chars)
	if OS.get_name() != "Windows":
		return {"ok": false, "error": "Расширенная обработка файлов на этой платформе пока недоступна.", "platform": OS.get_name()}
	var absolute := ProjectSettings.globalize_path(path) if path.begins_with("res://") or path.begins_with("user://") else path
	return await _request("/analyze", HTTPClient.METHOD_POST, {
		"path": absolute,
		"question": question,
		"visual": visual,
		"max_chars": clampi(max_chars, 1, int(owner_limits().get("request_max_text_chars", 500000)))
	}, float(owner_limits().get("analysis_timeout_seconds", 600)), true)

func cancel_active_analysis() -> Dictionary:
	_cancel_requested = true
	if OS.get_name() == "Android":
		if _active_android_job_id.is_empty() or not Engine.has_singleton("AuroraFoxRuntime"):
			return {"ok": true, "cancel_requested": false, "reason": "no_active_analysis"}
		var plugin := Engine.get_singleton("AuroraFoxRuntime")
		if plugin == null:
			return {"ok": false, "cancel_requested": false, "error": "Отмена обработки на Android недоступна."}
		var raw = plugin.call("cancelAnalyzeLocalFile", _active_android_job_id)
		var parsed = JSON.parse_string(str(raw))
		return parsed if parsed is Dictionary else {"ok": true, "cancel_requested": true}
	if OS.get_name() == "Windows":
		if _active_request == null:
			return {"ok": true, "cancel_requested": false, "reason": "no_active_analysis"}
		return {"ok": true, "cancel_requested": true, "mode": "client_request_cancel"}
	return {"ok": true, "cancel_requested": false, "reason": "unsupported_platform"}

func tree(path: String, max_items := 2000) -> Dictionary:
	if max_items < 1: return {"ok": false, "error": "Предел числа элементов папки должен быть больше нуля."}
	if OS.get_name() == "Android":
		if not path.begins_with("user://") or not Engine.has_singleton("AuroraFoxRuntime"):
			return {"ok": false, "error": "На Android доступны только папки приложения."}
		var plugin := Engine.get_singleton("AuroraFoxRuntime")
		var raw = plugin.call("treeLocal", ProjectSettings.globalize_path(path), clampi(max_items, 1, int(owner_limits().get("tree_max_items", 5000))))
		return _parse_native(raw)
	if OS.get_name() != "Windows":
		return {"ok": false, "error": "Просмотр содержимого папок на этой платформе пока недоступен."}
	var absolute := ProjectSettings.globalize_path(path) if path.begins_with("res://") or path.begins_with("user://") else path
	return await _request("/tree", HTTPClient.METHOD_POST, {"path": absolute, "max_items": clampi(max_items, 1, int(owner_limits().get("tree_max_items", 5000)))}, _client_timeout("client_tree_timeout_seconds"))

func search_cache(query: String, limit := 20) -> Dictionary:
	if OS.get_name() != "Windows":
		return {"ok": false, "results": [], "error": "Поиск по кэшу пока доступен только в Windows."}
	return await _request("/cache/search", HTTPClient.METHOD_POST, {"query": query, "limit": clampi(limit, 1, int(owner_limits().get("search_max_results", 100)))}, _client_timeout("client_cache_timeout_seconds"))

func clear_cache() -> Dictionary:
	if is_processing_busy() or TrenvoqModuleSetupOperation.any_busy():
		return {"ok":false, "error":"Сначала завершите текущую обработку файлов."}
	if OS.get_name() == "Android":
		if not Engine.has_singleton("AuroraFoxRuntime"):
			return {"ok": false, "error": "Модуль Android недоступен."}
		var plugin := Engine.get_singleton("AuroraFoxRuntime")
		if not plugin.has_method("clearFileCache"):
			return {"ok": false, "error": "Очистка кэша пока недоступна."}
		return _parse_native(plugin.call("clearFileCache"))
	if not _desktop_service_supported():
		return {"ok": false, "error": "Очистка кэша на этой платформе пока недоступна."}
	_cache_clear_active = true
	var result := await _request("/cache/clear", HTTPClient.METHOD_POST, {}, _client_timeout("client_cache_timeout_seconds"))
	_cache_clear_active = false
	return result

func runtime_is_installed() -> bool:
	if OS.get_name() == "Android":
		return Engine.has_singleton("AuroraFoxRuntime")
	return not _find_runtime().is_empty()

func installer_path() -> String:
	if OS.get_name() != "Windows":
		return ""
	for root in _candidate_roots():
		var path := root.path_join("install_files.ps1")
		if FileAccess.file_exists(path):
			return path
	return ""

func restart_backend() -> void:
	if OS.get_name() != "Windows":
		return
	_export_owner_limits_to_environment()
	if backend_pid > 0 and not OS.is_process_running(backend_pid):
		backend_pid = 0
	# A live parser may own a document job or a cache write even if the
	# local client stopped waiting. New limits take effect on its next
	# on-demand launch; the app-owned parser drains and exits when idle.

func _start_backend_if_installed() -> void:
	if backend_pid > 0 and OS.is_process_running(backend_pid):
		return
	backend_pid = 0
	_export_owner_limits_to_environment()
	var found := _find_runtime()
	if found.is_empty():
		return
	runtime_root = str(found.get("root", ""))
	var executable := str(found.get("pythonw", ""))
	if executable.is_empty() or not FileAccess.file_exists(executable):
		executable = str(found.get("python", ""))
	if executable.is_empty() or not FileAccess.file_exists(executable):
		return
	OS.set_environment("AURORAFOX_USER_DIR", ProjectSettings.globalize_path("user://"))
	var vendor := str(found.get("vendor", ""))
	var inject_vendor := not vendor.is_empty() and DirAccess.dir_exists_absolute(vendor)
	var had_pythonpath := OS.has_environment("PYTHONPATH")
	var previous_pythonpath := OS.get_environment("PYTHONPATH") if had_pythonpath else ""
	if inject_vendor:
		OS.set_environment("PYTHONPATH", vendor)
	var had_kind := OS.has_environment("AURORAFOX_FILE_RUNTIME_KIND")
	var old_kind := OS.get_environment("AURORAFOX_FILE_RUNTIME_KIND") if had_kind else ""
	OS.set_environment("AURORAFOX_FILE_RUNTIME_KIND", "portable" if bool(found.get("portable")) else "managed")
	backend_pid = OS.create_process(executable, PackedStringArray([str(found.get("service", "")), "--desktop-idle"]), false)
	if had_kind: OS.set_environment("AURORAFOX_FILE_RUNTIME_KIND", old_kind)
	else: OS.unset_environment("AURORAFOX_FILE_RUNTIME_KIND")
	if inject_vendor:
		if had_pythonpath:
			OS.set_environment("PYTHONPATH", previous_pythonpath)
		else:
			OS.unset_environment("PYTHONPATH")

func _find_runtime() -> Dictionary:
	for root in _candidate_roots():
		var service := root.path_join("file_service.py")
		if not FileAccess.file_exists(service): continue
		var pythonw := root.path_join(".venv/Scripts/pythonw.exe")
		var python := root.path_join(".venv/Scripts/python.exe")
		var managed := FileAccess.file_exists(pythonw) or FileAccess.file_exists(python)
		var prefer_managed := FileAccess.file_exists(root.path_join("runtime_repair_managed.ok"))
		if prefer_managed:
			if FileAccess.get_file_as_string(root.path_join("runtime_repair_managed.ok")).strip_edges() != "managed-v1" or not managed:
				return {}
			return {"root":root,"service":service,"pythonw":pythonw,"python":python,"vendor":"","portable":false}
		var portable_pythonw := root.path_join("python/pythonw.exe")
		var portable_python := root.path_join("python/python.exe")
		var vendor := root.path_join("vendor")
		if FileAccess.file_exists(portable_pythonw) or FileAccess.file_exists(portable_python):
			if not DirAccess.dir_exists_absolute(vendor.path_join("fastapi")) or not DirAccess.dir_exists_absolute(vendor.path_join("docx")):
				return {}
			return {"root":root,"service":service,"pythonw":portable_pythonw,"python":portable_python,"vendor":vendor,"portable":true}
		if managed:
			return {"root":root,"service":service,"pythonw":pythonw,"python":python,"vendor":"","portable":false}
	return {}

func verify_file_module() -> Dictionary:
	if not _desktop_service_supported(): return {"ok":false,"error":"Проверка модуля доступна в Windows."}
	if is_processing_busy():
		return {"ok":false,"error":"Другая обработка ещё не завершена.","busy":true}
	var runtime := _find_runtime()
	if runtime.is_empty(): return {"ok":false,"error":"Среда обработки файлов не найдена.","missing":true}
	var service_path := str(runtime.get("service", ""))
	var expected_source := FileAccess.get_sha256(service_path)
	if expected_source.length() != 64:
		return {"ok":false,"error":"Не удалось проверить файл модуля обработки."}
	_setup_probe_active = true
	var result := await _request("/setup_probe",HTTPClient.METHOD_POST,{},20.0,false,true)
	_setup_probe_active = false
	if result.get("busy") == true:
		return {"ok":false,"busy":true,"error":str(result.get("error","Другой файл ещё обрабатывается."))}
	var expected := "portable" if bool(runtime.get("portable")) else "managed"
	if int(result.get("http",0)) == 404 or (result.get("ok") == true and result.get("runtime") != expected):
		return {"ok":false,"restart_required":true,"error":"Работает прежняя среда обработки файлов. Перезапустите приложение и повторите проверку."}
	if result.get("ok") != true or result.get("backend") != "AuroraFileIntelligence" or result.get("probe") != "docx_v1":
		return {"ok":false,"error":str(result.get("error","Работа выбранной среды не подтверждена."))}
	# A same-kind old process on the local port must not certify this new file.
	# This is a generation check, not an authenticated process identity.
	if _find_runtime() != runtime or FileAccess.get_sha256(service_path) != expected_source or not result.get("source_sha256") is String or result.get("source_sha256") != expected_source:
		return {"ok":false,"restart_required":true,"error":"Версия запущенного модуля не подтверждена. Перезапустите приложение и повторите проверку."}
	return result

func _candidate_roots() -> Array[String]:
	return [
		OS.get_executable_path().get_base_dir().path_join("file_intelligence"),
		ProjectSettings.globalize_path("res://file_intelligence")
	]

func _android_private_copy(path: String) -> String:
	var user_root := ProjectSettings.globalize_path("user://")
	var absolute := ProjectSettings.globalize_path(path) if path.begins_with("user://") or path.begins_with("res://") else path
	if absolute.begins_with(user_root):
		var private_file := FileAccess.open(absolute, FileAccess.READ)
		if private_file == null:
			return ""
		var within_limit := private_file.get_length() <= int(owner_limits().get("max_file_bytes", 1024 * 1024 * 1024))
		private_file.close()
		return absolute if within_limit else ""
	var src := FileAccess.open(path, FileAccess.READ)
	if src == null and absolute != path:
		src = FileAccess.open(absolute, FileAccess.READ)
	if src == null:
		return ""
	if src.get_length() > int(owner_limits().get("max_file_bytes", 1024 * 1024 * 1024)):
		src.close()
		return ""
	var target_dir := "user://file_inputs"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target_dir))
	var safe_name := _safe_filename(path.get_file())
	var target := "%s/%d_%s" % [target_dir, Time.get_ticks_msec(), safe_name]
	var dst := FileAccess.open(target, FileAccess.WRITE)
	if dst == null:
		src.close()
		return ""
	var total := src.get_length()
	while src.get_position() < total:
		var remaining := total - src.get_position()
		var chunk := src.get_buffer(mini(1024 * 1024, remaining))
		if chunk.is_empty():
			src.close()
			dst.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			return ""
		dst.store_buffer(chunk)
		if dst.get_error() != OK:
			src.close()
			dst.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			return ""
	src.close()
	dst.close()
	return ProjectSettings.globalize_path(target)

func _safe_filename(value: String) -> String:
	var out := value
	for bad in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		out = out.replace(bad, "_")
	out = out.strip_edges()
	if out.is_empty():
		out = "file.bin"
	return out.substr(0, 120)

func _parse_native(raw: Variant) -> Dictionary:
	var parsed = JSON.parse_string(str(raw))
	return parsed if parsed is Dictionary else {"ok": false, "error": "Не удалось прочитать ответ модуля Android."}

func _decorate_android_result(parsed: Dictionary, original_path: String, private_path: String, max_chars: int) -> Dictionary:
	parsed["path"] = original_path
	parsed["private_copy"] = private_path
	if str(parsed.get("content", "")).length() > max_chars:
		parsed["content"] = str(parsed.get("content", "")).substr(0, max_chars)
		if parsed.has("text"):
			parsed["text"] = parsed["content"]
		parsed["truncated"] = true
		var metadata: Dictionary = parsed.get("metadata", {})
		metadata["output_truncated"] = true
		parsed["metadata"] = metadata
	return parsed

func _validate_android_ocr_result(result: Dictionary) -> Dictionary:
	if bool(result.get("ok", false)) and str(result.get("content", "")).strip_edges().is_empty():
		result["ok"] = false
		result["error"] = "Распознавание текста на Android не дало результата."
	return result

func _analyze_android_job(plugin: Object, private_path: String, question: String, visual: bool, limits: Dictionary) -> Dictionary:
	var start_raw = plugin.call("startAnalyzeLocalFileWithLimits", private_path, question, visual, JSON.stringify(limits))
	var start = JSON.parse_string(str(start_raw))
	if not start is Dictionary or not bool(start.get("ok", false)):
		return start if start is Dictionary else {"ok": false, "error": "Не удалось получить подтверждение начала обработки на Android."}
	var job_id := str(start.get("job_id", ""))
	if job_id.is_empty():
		return {"ok": false, "error": "Модуль Android не подтвердил начало обработки."}
	_active_android_job_id = job_id
	var started_ms := Time.get_ticks_msec()
	var cancel_sent := false
	var timeout_ms := int(limits.get("analysis_timeout_seconds", 600)) * 1000
	while Time.get_ticks_msec() - started_ms <= timeout_ms:
		if _cancel_requested and not cancel_sent:
			plugin.call("cancelAnalyzeLocalFile", job_id)
			cancel_sent = true
		var poll_raw = plugin.call("pollAnalyzeLocalFile", job_id)
		var poll = JSON.parse_string(str(poll_raw))
		if not poll is Dictionary:
			_active_android_job_id = ""
			return {"ok": false, "error": "Не удалось прочитать состояние обработки на Android."}
		if not bool(poll.get("pending", false)):
			_active_android_job_id = ""
			var result = poll.get("result", {})
			if result is Dictionary:
				return result
			return {"ok": false, "error": str(poll.get("error", "Обработка на Android не вернула результат."))}
		await get_tree().create_timer(0.05).timeout
	plugin.call("cancelAnalyzeLocalFile", job_id)
	_active_android_job_id = ""
	return {"ok": false, "cancelled": true, "error": "Превышено время ожидания обработки на Android."}

func _client_timeout(key: String) -> float:
	return float(owner_limits()[key])

func _new_http_request(timeout: float) -> HTTPRequest:
	var req := HTTPRequest.new()
	req.timeout = timeout
	# A fixed local service must never forward requests to another endpoint.
	req.max_redirects = 0
	add_child(req)
	return req

func _request(path: String, method: HTTPClient.Method, payload: Dictionary, timeout: float, track_analysis := false, allow_launch := true) -> Dictionary:
	# A transport failure can report CANT_CONNECT even after a POST reached
	# the service. Start/reuse the runtime through a read-only readiness probe,
	# then emit the operation at most once. Never replay a possibly sent POST.
	if method == HTTPClient.METHOD_POST and allow_launch and _desktop_service_supported() and runtime_is_installed():
		if track_analysis and _cancel_requested:
			return {"ok": false, "cancelled": true, "error": "Обработка файла отменена."}
		var ready := await _request("/ready", HTTPClient.METHOD_GET, {}, 2.0, false, false)
		if ready.get("ok") != true or ready.get("backend") != "AuroraFileIntelligence":
			if not ready.get("connection_unavailable", false):
				return {"ok": false, "error": "Готовность модуля обработки файлов не подтверждена."}
			_start_backend_if_installed()
			if not await _wait_desktop_service_ready(track_analysis):
				return {"ok": false, "cancelled": track_analysis and _cancel_requested, "error": "Модуль обработки файлов не готов к работе."}
	var last_error := ""
	var connection_unavailable := false
	for attempt in range(2 if method == HTTPClient.METHOD_GET else 1):
		if track_analysis and _cancel_requested:
			return {"ok": false, "cancelled": true, "error": "Обработка файла отменена."}
		var req := _new_http_request(timeout)
		var headers := PackedStringArray(["Content-Type: application/json"])
		var body := "" if payload.is_empty() else JSON.stringify(payload)
		var err := req.request(_desktop_service_url() + path, headers, method, body)
		if err != OK:
			connection_unavailable = err == ERR_CANT_CONNECT
			last_error = "Не удалось отправить запрос обработки файлов (код %d)." % err
			req.queue_free()
		else:
			var result: Array = []
			if track_analysis:
				_active_request = req
				var state := {"done": false, "result": []}
				req.request_completed.connect(func(result_code, response_code, response_headers, response_body):
					state["done"] = true
					state["result"] = [result_code, response_code, response_headers, response_body]
				, CONNECT_ONE_SHOT)
				while not bool(state.get("done", false)):
					if _cancel_requested:
						_analysis_cancel_uncertain = true
						req.cancel_request()
						if _active_request == req:
							_active_request = null
						req.queue_free()
						return {"ok": false, "cancelled": true, "error": "Обработка файла отменена."}
					await get_tree().process_frame
				result = state.get("result", [])
				if _active_request == req:
					_active_request = null
			else:
				result = await req.request_completed
			req.queue_free()
			if result.size() < 4:
				last_error = "Модуль обработки файлов вернул неполный ответ."
				if track_analysis:
					_analysis_cancel_uncertain = true
			else:
				var transport := int(result[0])
				var code := int(result[1])
				connection_unavailable = method == HTTPClient.METHOD_GET and transport == HTTPRequest.RESULT_CANT_CONNECT
				# A complete JSON object is not proof of a completed HTTP transfer.
				if transport != HTTPRequest.RESULT_SUCCESS:
					if track_analysis:
						_analysis_cancel_uncertain = true
					last_error = "Не удалось получить полный ответ модуля обработки файлов."
					if transport == HTTPRequest.RESULT_TIMEOUT:
						last_error = "Превышено время ожидания обработки файлов."
					elif transport == HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED:
						last_error = "Модуль обработки файлов попытался перенаправить запрос."
				else:
					var raw := (result[3] as PackedByteArray).get_string_from_utf8()
					var decoder := JSON.new()
					var parsed: Variant = decoder.data if decoder.parse(raw) == OK else null
					if code >= 200 and code < 300:
						if parsed is Dictionary and parsed.get("ok") is bool:
							return parsed
						if track_analysis:
							_analysis_cancel_uncertain = true
						return {"ok": false, "http": code, "error": "Модуль обработки файлов вернул неполный ответ."}
					if code > 0:
						if track_analysis and (code >= 500 or code == 408):
							_analysis_cancel_uncertain = true
						return _file_http_error(path, code, parsed, raw)
					last_error = "Служба обработки файлов не готова к работе."
		if method != HTTPClient.METHOD_GET or attempt != 0 or not allow_launch or not connection_unavailable or not _desktop_service_supported() or not runtime_is_installed():
			break
		_start_backend_if_installed()
		if not await _wait_desktop_service_ready(track_analysis):
			break
	if track_analysis and _cancel_requested:
		return {"ok": false, "cancelled": true, "error": "Обработка файла отменена."}
	return {"ok": false, "connection_unavailable": connection_unavailable, "error": last_error if not last_error.is_empty() else "Модуль обработки файлов недоступен."}

func _desktop_service_url() -> String:
	return BASE_URL

func _desktop_service_supported() -> bool:
	return OS.get_name() == "Windows"

func _wait_desktop_service_ready(track_analysis: bool) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		if track_analysis and _cancel_requested:
			return false
		var ready := await _request("/ready", HTTPClient.METHOD_GET, {}, 0.8, false, false)
		if bool(ready.get("ok", false)) and ready.get("backend") == "AuroraFileIntelligence":
			return true
		await get_tree().create_timer(0.25).timeout
	return false
func _native_budget_snapshot(values: Dictionary) -> Dictionary:
	var snapshot := values.duplicate(true)
	for key in ["android_xls_file_bytes", "android_xls_directory_entries", "android_xls_directory_depth", "android_xls_shared_strings", "android_xls_sheets"]:
		snapshot[key] = OwnerResourcePolicy.value(key)
	return snapshot

func _file_http_error(path: String, code: int, parsed: Variant, _raw: String) -> Dictionary:
	# Do not display arbitrary response bodies, validation objects, file paths or
	# exception text. Keep the existing status/return semantics for callers.
	var detail: Variant = parsed.get("detail", parsed.get("error", "")) if parsed is Dictionary else ""
	var message := _file_http_message(path, code, detail)
	return {"ok": false, "http": code, "error": message}

func _file_http_message(path: String, code: int, detail: Variant) -> String:
	var known := str(detail) if detail is String else ""
	match code:
		400:
			if path == "/tree" and known in ["Path is not a directory", "Выбранный путь не является папкой."]: return "Выбранный путь не является папкой."
			if path == "/analyze" and known in ["Path is not a file", "Выбранный путь не является файлом."]: return "Выбранный путь не является файлом."
			return "Не удалось выполнить запрос обработки файлов."
		404:
			if path == "/tree" and (known.begins_with("Directory not found: ") or known == "Папка не найдена."): return "Папка не найдена."
			if path == "/analyze" and (known.begins_with("File not found: ") or known == "Файл не найден."): return "Файл не найден."
			return "Запрошенная функция обработки файлов недоступна."
		409:
			return "Другой файл ещё обрабатывается." if known == "Другой файл ещё обрабатывается." else "Операция обработки файлов пока недоступна."
		413:
			var size := _file_error_number(known, "^File is too large: ([0-9]{1,19}) bytes$")
			if size.is_empty(): size = _file_error_number(known, "^Файл превышает допустимый размер: ([0-9]{1,19}) байт[.]$")
			if not size.is_empty(): return "Файл превышает допустимый размер: %s байт." % size
			return "Файл превышает допустимый размер."
		422:
			var bytes := _file_error_number(known, "^PDF exceeds local OCR limit of ([0-9]{1,19}) bytes$")
			if bytes.is_empty(): bytes = _file_error_number(known, "^PDF превышает установленный предел: ([0-9]{1,19}) байт[.]$")
			if not bytes.is_empty(): return "PDF превышает установленный предел: %s байт." % bytes
			var counts := _file_error_numbers(known, "^PDF has ([0-9]{1,19}) pages; limit is ([0-9]{1,19})$")
			if counts.is_empty(): counts = _file_error_numbers(known, "^В PDF ([0-9]{1,19}) страниц; установленный предел — ([0-9]{1,19})[.]$")
			if counts.size() == 2: return "В PDF %s страниц; установленный предел — %s." % [counts[0], counts[1]]
			return "Не удалось обработать файл. Проверьте формат и целостность файла."
		401, 403:
			return "Нет доступа к обработке файлов."
		408, 504:
			return "Превышено время ожидания обработки файлов."
		429:
			return "Слишком много запросов. Повторите позже."
		503:
			return "Обработка файлов временно недоступна."
	if code >= 200 and code < 300: return "Модуль обработки файлов вернул неполный ответ."
	if code >= 500: return "Внутренняя ошибка модуля обработки файлов."
	return "Не удалось выполнить запрос обработки файлов (HTTP %d)." % code

func _file_error_numbers(value: String, pattern: String) -> PackedStringArray:
	if value.length() > 200: return PackedStringArray()
	var regex := RegEx.new()
	if regex.compile(pattern) != OK: return PackedStringArray()
	var found := regex.search(value)
	if found == null: return PackedStringArray()
	# Exact whole string, including a possible final newline.
	if found.get_string(0) != value: return PackedStringArray()
	var groups := found.strings
	return groups.slice(1)

func _file_error_number(value: String, pattern: String) -> String:
	var groups := _file_error_numbers(value, pattern)
	return groups[0] if groups.size() == 1 else ""

