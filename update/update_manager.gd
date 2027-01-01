class_name AuroraUpdateManager
extends Node

signal update_check_started
signal update_available(info: Dictionary)
signal update_offer_changed
signal sidebar_update_busy_changed(busy: bool)
signal sidebar_update_progress_changed(progress: Dictionary)
signal no_update(version: String)
signal download_started(info: Dictionary)
signal update_ready(info: Dictionary, package_path: String)
signal update_error(message: String)
signal update_attempt_failed(message: String, background: bool)
signal update_applying(info: Dictionary)
signal settings_changed(settings: Dictionary)

const SETTINGS_PATH := "user://aurora_update_settings.json"
const UPDATES_DIR := "user://updates"
const LOG_PATH := "user://logs/aurora_update.log"
const MANIFEST_URL := "https://github.com/Treninem/AI/releases/latest/download/update.json"
const MANIFEST_SIG_URL := "https://github.com/Treninem/AI/releases/latest/download/update.sig"
const RELEASE_API_URL := "https://api.github.com/repos/Treninem/AI/releases/latest"
const RELEASE_ASSET_API_PREFIX := "https://api.github.com/repos/Treninem/AI/releases/assets/"
const RELEASE_PAGE_URL := "https://github.com/Treninem/AI/releases/latest"
const PUBLIC_KEY_PATH := "res://update/release_public.pub"
const PART_RETRY_MIN_SECONDS := 2.0
const PART_RETRY_MAX_SECONDS := 60.0
const PART_TIMEOUT_MIN_SECONDS := 120.0
const PART_TIMEOUT_MAX_SECONDS := 900.0
const PART_MAX_BYTES := 512 * 1024 * 1024
# Candidate-only until native activation, installed restart and rollback pass.
const WINDOWS_COMPONENT_DOWNLOAD_ENABLED := false
const WINDOWS_COMPONENT_APPLY_ENABLED := false
const WINDOWS_COMPONENT_CANDIDATE_FEATURE := "trenvoq_component_candidate"
## Built into a reviewed Windows export together with the registered native
## service. No project setting, command-line argument, script singleton or
## mutable user configuration can grant the capability.
const MANAGED_NATIVE_FEATURE := "trenvoq_managed_native_v2"
const MANAGED_NATIVE_CLASS := &"TrenvoqWindowsManagedNative"
const ManagedFeed = preload("res://update/windows_managed_github_feed.gd")
const ManagedTransfer = preload("res://update/windows_managed_https_transfer.gd")
var _managed_feed: ManagedFeed
var _managed_lease := ""

const ComponentOffer = preload("res://update/windows_component_offer.gd")
const ComponentPreflight = preload("res://update/windows_component_preflight.gd")
const ComponentReadiness = preload("res://update/windows_component_readiness.gd")
const ComponentHandoff = preload("res://update/windows_component_handoff.gd")
const ComponentPrevious = preload("res://update/windows_component_previous.gd")
const COMPONENT_CACHE_PREFIX := "win-component-v1-"
const COMPONENT_DIR := UPDATES_DIR + "/components"

const MIN_CHECK_INTERVAL_MINUTES := 1
const MAX_CHECK_INTERVAL_MINUTES := 168 * 60
const DEFAULT_CHECK_INTERVAL_MINUTES := 60

const DEFAULT_SETTINGS := {
	"auto_check": true,
	"auto_download": true,
	"auto_apply": true,
	# The component path was previously manual-only and hid the legacy
	# auto switches. Do not silently interpret those defaults as opt-in.
	"component_auto_download": false,
	"component_auto_apply": false,
	"channel": "stable",
	"check_interval_hours": 1, # rollback compatibility; minutes are authoritative
	"check_interval_minutes": DEFAULT_CHECK_INTERVAL_MINUTES,
	"last_check_unix": 0.0,
	"last_windows_auto_attempt": ""
}

var settings: Dictionary = DEFAULT_SETTINGS.duplicate(true)
var current_version := "0.0.0"
var latest_info: Dictionary = {}
var downloaded_path := ""
var _downloaded_identity := ""
var _sidebar_update_busy := false
var _apply_call_active := false
var _sidebar_progress := {"stage": "checking", "received": 0, "total": 0}
var _sidebar_legacy_request: HTTPRequest
var _sidebar_legacy_total := 0
var _component_signed_envelope := PackedByteArray()
var _windows_auto_apply_pending := false
var _component_auto_download_pending := false
var _windows_auto_apply_poll := 0.0
var checking := false
var downloading := false
var _timer := 0.0
var _next_retry_unix := 0.0

const WindowsStartupAdmission = preload("res://startup/windows_generation_startup_admission.gd")

func _ready() -> void:
	if not WindowsStartupAdmission.allows_product_services():
		set_process(false)
		return
	current_version = str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	_load_settings()
	_ensure_dirs()
	set_process(true)
	call_deferred("_initial_check")

func _process(delta: float) -> void:
	if _sidebar_update_busy and is_instance_valid(_sidebar_legacy_request):
		_set_sidebar_progress("downloading", _sidebar_legacy_request.get_downloaded_bytes(), _sidebar_legacy_total)
	if _windows_auto_apply_pending or _component_auto_download_pending:
		_windows_auto_apply_poll += delta
		if _windows_auto_apply_poll >= 1.0:
			_windows_auto_apply_poll = 0.0
			if _component_auto_download_pending:
				_try_windows_component_auto_download()
			else:
				_try_windows_auto_apply()
	if not bool(settings.get("auto_check", true)): return
	_timer += delta
	if _timer < 60.0: return
	_timer = 0.0
	if _automatic_check_due(Time.get_unix_time_from_system()):
		check_for_updates(false)

func _check_interval_seconds() -> float:
	return float(_normalized_interval_minutes(settings)) * 60.0

func _automatic_check_due(now: float) -> bool:
	return bool(settings.get("auto_check", true)) and not checking and not downloading and not _sidebar_update_busy and now >= _next_retry_unix and now - float(settings.get("last_check_unix", 0.0)) >= _check_interval_seconds()

func _normalized_interval_minutes(value: Dictionary) -> int:
	var minutes: Variant = value.get("check_interval_minutes")
	if minutes is int or minutes is float:
		if is_finite(float(minutes)):
			return int(clampf(float(minutes), MIN_CHECK_INTERVAL_MINUTES, MAX_CHECK_INTERVAL_MINUTES))
	var hours: Variant = value.get("check_interval_hours", 1)
	if hours is int or hours is float:
		if is_finite(float(hours)):
			return int(clampf(float(hours), 1.0, 168.0) * 60.0)
	return DEFAULT_CHECK_INTERVAL_MINUTES

func _initial_check() -> void:
	await get_tree().create_timer(2.0).timeout
	if _automatic_check_due(Time.get_unix_time_from_system()):
		await check_for_updates(false)

func check_for_updates(manual := true) -> Dictionary:
	if checking or downloading or _sidebar_update_busy:
		return _fail("Проверка или загрузка обновления уже выполняется", manual)
	var result := await _check_latest_and_clear_stale(manual)
	if not bool(result.get("ok", false)):
		_next_retry_unix = maxf(_next_retry_unix, Time.get_unix_time_from_system() + 300.0)
	return result

func _check_latest_and_clear_stale(manual: bool) -> Dictionary:
	if _managed_claimed():
		return await _check_managed_latest(manual)
	var result := await _perform_latest_check(manual)
	if _component_profile() and not bool(result.get("ok", false)):
		_set_selected_update({})
	return result

func _perform_latest_check(manual: bool) -> Dictionary:
	checking = true
	if manual:
		update_check_started.emit()
	_log("update check started version=%s manual=%s" % [current_version, manual])
	var manifest_response := await _fetch_release_asset("update.json", MANIFEST_URL)
	var code := int(manifest_response.get("code", 0))
	if code == 404:
		checking = false
		_set_selected_update({})
		settings["last_check_unix"] = Time.get_unix_time_from_system()
		_save_settings()
		_log("no published update manifest yet")
		if manual: no_update.emit(current_version)
		return {"ok": true, "available": false, "version": current_version}
	if not bool(manifest_response.get("ok", false)):
		checking = false
		_next_retry_unix = Time.get_unix_time_from_system() + 300.0
		return _fail("Не удалось проверить stable-обновление: %s" % str(manifest_response.get("error", "нет ответа")), manual)

	var manifest_bytes: PackedByteArray = manifest_response.get("body", PackedByteArray())
	if manifest_bytes.is_empty() or manifest_bytes.size() > ComponentPrevious.MAX_MANIFEST:
		checking = false
		return _fail("Размер подписанного описания обновления вне допустимых границ.", manual)
	var raw := manifest_bytes.get_string_from_utf8()
	var untrusted_parsed = JSON.parse_string(raw)
	if not FileAccess.file_exists(PUBLIC_KEY_PATH):
		checking = false
		var untrusted_remote := "0.0.0"
		if untrusted_parsed is Dictionary:
			untrusted_remote = str(untrusted_parsed.get("version", "0.0.0"))
		if _compare_versions(untrusted_remote, current_version) > 0:
			var repair_message := "Обнаружена более новая версия TRENVOQ AI %s, но эта установка не содержит доверенный ключ обновлений. Автоматическая установка заблокирована безопасностью. Выполните одноразовый Repair/Bridge переход и затем обновления будут работать штатно." % untrusted_remote
			_log("repair required current=%s remote=%s release=%s" % [current_version, untrusted_remote, RELEASE_PAGE_URL])
			update_attempt_failed.emit(repair_message, not manual)
			if manual: update_error.emit(repair_message)
			return {
				"ok": false,
				"available": true,
				"repair_required": true,
				"version": untrusted_remote,
				"release_page": RELEASE_PAGE_URL,
				"error": repair_message,
				"background": not manual
			}
		return _fail("В этой сборке отсутствует публичный ключ обновлений TRENVOQ AI", manual)

	var signature_result := await _fetch_manifest_signature()
	if not signature_result.get("ok", false):
		checking = false
		_next_retry_unix = Time.get_unix_time_from_system() + 300.0
		return _fail(str(signature_result.get("error", "Подпись update.json недоступна")), manual)
	if not _verify_manifest_signature(manifest_bytes, signature_result.get("signature", PackedByteArray())):
		checking = false
		_set_selected_update({})
		return _fail("Криптографическая подпись update.json недействительна. Обновление отклонено.", manual)
	_log("update manifest RSA-SHA256 signature verified")
	settings["last_check_unix"] = Time.get_unix_time_from_system()
	_next_retry_unix = 0.0
	_save_settings()

	var parsed = untrusted_parsed
	checking = false
	if not parsed is Dictionary:
		return _fail("Некорректный update.json", manual)
	var info: Dictionary = parsed
	if str(info.get("channel", "stable")) != str(settings.get("channel", "stable")):
		_set_selected_update({})
		if manual: no_update.emit(current_version)
		return {"ok": true, "available": false, "reason": "different_channel"}
	var remote := str(info.get("version", "0.0.0"))
	if _compare_versions(remote, current_version) <= 0:
		_set_selected_update({})
		_log("no update current=%s remote=%s" % [current_version, remote])
		if manual: no_update.emit(current_version)
		return {"ok": true, "available": false, "version": remote}
	if _component_profile():
		checking = true
		return await _check_verified_windows_component(info, manual, _signed_payload_digest(manifest_bytes), manifest_bytes, signature_result.get("signature", PackedByteArray()))
	var asset := _platform_asset(info)
	if asset.is_empty():
		return _fail("Для этой платформы в релизе нет пакета обновления", manual)
	if str(asset.get("url", "")).is_empty() or str(asset.get("sha256", "")).length() != 64:
		return _fail("Релиз опубликован без корректного URL или SHA-256", manual)
	info = info.duplicate()
	info.erase("windows_component_key")
	info["selected_asset"] = asset
	_set_selected_update(info)
	_log("update available %s -> %s" % [current_version, remote])
	update_available.emit(latest_info)
	var response := {"ok": true, "available": true, "info": latest_info}
	if bool(settings.get("auto_download", true)):
		if _uses_windows_update_button() and _has_matching_download():
			if not manual:
				_arm_windows_auto_apply()
		elif _uses_windows_update_button():
			response["download"] = await download_update(manual, not manual)
		else:
			response["download"] = await download_update(manual)
	return response

func _managed_claimed() -> bool:
	return _component_profile() and OS.has_feature(MANAGED_NATIVE_FEATURE)

func _managed_native() -> Object:
	if not _managed_claimed() or not WindowsStartupAdmission.allows_product_services():
		return null
	if not ClassDB.class_exists(MANAGED_NATIVE_CLASS) or not Engine.has_singleton(MANAGED_NATIVE_CLASS):
		return null
	var service := Engine.get_singleton(MANAGED_NATIVE_CLASS)
	if not is_instance_valid(service) or service.get_class() != MANAGED_NATIVE_CLASS or service.get_script() != null:
		return null
	# Do not discover or advertise a managed offer from a partial provider.
	# In particular, a scanner/verifier is not an authenticated cache owner.
	var exact_method := func(method: StringName) -> bool:
		return ClassDB.class_has_method(MANAGED_NATIVE_CLASS, method, true)
	if not _managed_provider_abi_complete(exact_method, ManagedTransfer.NATIVE_METHODS):
		return null
	var grant: Variant = service.call(&"managed_update_ready")
	return service if grant is bool and grant else null

static func _managed_provider_abi_complete(has_native_method: Callable, required_cache_methods: Array) -> bool:
	if not has_native_method.is_valid():
		return false
	for method in [&"managed_update_ready", &"scan_managed_install", &"verify_release_signature"] + required_cache_methods:
		if not has_native_method.call(method):
			return false
	return true

func _managed_verify_signature(service: Object, raw: PackedByteArray, signature: PackedByteArray) -> bool:
	# The native managed route never falls back to the packaged legacy
	# verifier if its compiled trust provider changes or refuses.
	if not is_instance_valid(service) or service != _managed_native():
		return false
	var verified: Variant = service.call(&"verify_release_signature", raw, signature)
	return verified is bool and verified

func _managed_inventory(service: Object) -> Dictionary:
	# Native scanner discovers running installed EXE/version itself. It is
	# not given a caller-selected path or JSON proof from an arbitrary file.
	if service == null:
		return {}
	var proof: Variant = service.call(&"scan_managed_install")
	if not proof is Dictionary or proof.get("version") != current_version:
		return {}
	return proof.duplicate(true)

func _check_managed_latest(manual: bool) -> Dictionary:
	checking = true
	_managed_lease = ""
	_windows_auto_apply_pending = false
	if manual:
		update_check_started.emit()
	var service := _managed_native()
	var proof := _managed_inventory(service)
	if proof.is_empty():
		return _managed_refusal("Проверка установленного приложения для обновления недоступна.", manual)
	if _managed_feed == null:
		_managed_feed = ManagedFeed.new()
		add_child(_managed_feed)
	var verify := func(raw: PackedByteArray, signature: PackedByteArray) -> bool:
		return _managed_verify_signature(service, raw, signature)
	var checked := await _managed_feed.check(proof, verify)
	if service != _managed_native() or not checked.get("ok", false):
		return _managed_refusal("Не удалось подтвердить последнее подписанное обновление Windows.", manual)
	var lease: String = checked["lease"]
	var plan: Dictionary = checked["plan"]
	var version: String = plan["latest"]
	if not _managed_feed.is_current(lease) or _compare_versions(version, current_version) <= 0:
		return _managed_refusal("Нет нового проверенного обновления Windows.", manual)
	_managed_lease = lease
	var info := {"version": version, "windows_managed_identity": lease}
	_set_selected_update(info)
	settings["last_check_unix"] = Time.get_unix_time_from_system()
	_next_retry_unix = 0.0
	_save_settings()
	checking = false
	update_available.emit(info)
	return {"ok": true, "available": true, "info": info}

func _managed_refusal(message: String, manual: bool) -> Dictionary:
	_managed_lease = ""
	if _managed_feed != null:
		_managed_feed.invalidate()
	_set_selected_update({})
	_next_retry_unix = Time.get_unix_time_from_system() + 300.0
	checking = false
	return _fail(message, manual)

func _authorize_managed_sidebar() -> Dictionary:
	# Must be called under the sidebar lock, after the click's own refresh.
	# Intake rechecks the signature and the complete plan against a new native
	# proof, then returns raw signed bytes; a version/lease alone is not enough.
	if not _sidebar_update_busy or _managed_feed == null or _managed_lease.is_empty():
		return {}
	var service := _managed_native()
	var proof := _managed_inventory(service)
	if proof.is_empty() or service != _managed_native():
		return {}
	var verify := func(raw: PackedByteArray, signature: PackedByteArray) -> bool:
		return _managed_verify_signature(service, raw, signature)
	var authorization := _managed_feed.reauthorize_for_stage(_managed_lease, proof, verify)
	if not authorization.get("ok", false) or authorization.get("lease") != _managed_lease:
		return {}
	return authorization

func _install_managed_sidebar() -> Dictionary:
	var refreshed := await _check_managed_latest(true)
	if not refreshed.get("ok", false):
		return refreshed
	var authorization := _authorize_managed_sidebar()
	if authorization.is_empty():
		return _managed_refusal("Подписанное обновление не прошло повторную проверку.", true)
	var service := _managed_native()
	if service == null:
		return _managed_refusal("Защищённое хранилище обновлений недоступно.", true)
	for method in ManagedTransfer.NATIVE_METHODS:
		if not ClassDB.class_has_method(MANAGED_NATIVE_CLASS, method, true):
			return _managed_refusal("Защищённое хранилище обновлений недоступно.", true)
	var lease := _managed_lease
	var valid := func() -> bool:
		return _sidebar_update_busy and is_instance_valid(service) and service == _managed_native() \
			and _managed_lease == lease and _managed_feed != null and _managed_feed.is_current(lease)
	if not ClassDB.class_has_method(MANAGED_NATIVE_CLASS, &"confirm_ordinary_offer_custody", true):
		return _managed_refusal("Защищённое хранилище обновлений недоступно.", true)
	var verify := func(raw: PackedByteArray, signature: PackedByteArray) -> bool:
		return _managed_verify_signature(service, raw, signature)
	var metadata := await _managed_feed.load_ordinary_metadata(lease, current_version, authorization["latest"], verify)
	if metadata.is_empty() or not valid.call():
		return _managed_refusal("Не удалось подтвердить подписанные файлы обновления.", true)
	var consent: Variant = service.call(&"confirm_ordinary_offer_custody", metadata["bridge"], metadata["bridge_signature"],
		authorization["raw"], authorization["signature"], metadata["role"], metadata["role_signature"], authorization["latest"])
	if not consent is bool or not consent:
		return _fail("Загрузка отменена или недоступна.", true)
	if not valid.call():
		service.call(&"close_managed_cache", false)
		return _managed_refusal("Данные обновления изменились. Проверьте ещё раз.", true)
	var transfer := ManagedTransfer.new()
	add_child(transfer)
	var cached := await transfer.obtain(authorization, service, valid)
	transfer.queue_free()
	if not cached:
		# No downloaded/applying flags; only the native cache may keep an
		# incomplete part, and the next click must discover latest afresh.
		return _fail("Загрузка прервана или не подтверждена. Попробуйте снова.", true)
	# Intentionally no install authorization, native staging or activation.
	return {"ok": true, "cached": true, "applying": false}

func _valid_managed_identity(value: String) -> bool:
	if value.length() != 64:
		return false
	for i in range(value.length()):
		if not "0123456789abcdef".contains(value[i]):
			return false
	return true

func _component_profile() -> bool:
	return (WINDOWS_COMPONENT_DOWNLOAD_ENABLED or OS.has_feature(WINDOWS_COMPONENT_CANDIDATE_FEATURE)) and OS.get_name() == "Windows" and not OS.has_feature("editor")

func uses_manual_component_updates() -> bool:
	return _component_profile()

func supports_component_auto_updates() -> bool:
	return _component_profile() and not _managed_claimed() and (WINDOWS_COMPONENT_APPLY_ENABLED or OS.has_feature(WINDOWS_COMPONENT_CANDIDATE_FEATURE))

func _signed_payload_digest(payload: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK or ctx.update(payload) != OK:
		return ""
	return ctx.finish().hex_encode()

func _check_verified_windows_component(info: Dictionary, manual: bool, manifest_digest := "",
		manifest_bytes := PackedByteArray(), signature_bytes := PackedByteArray()) -> Dictionary:
	var version := str(info.get("version", ""))
	var recipe := ComponentOffer.prepare(info, current_version)
	if recipe.get("action") != "verify_installed_inventory":
		return _component_refusal(version, str(recipe.get("reason", "no_component_recipe")), manual)
	var proof := await _scan_windows_component_inventory(recipe)
	var offer := ComponentOffer.qualify(recipe, proof)
	var key := str(offer.get("cache_key", ""))
	if offer.get("action") != "component_offer_for_qualified_applier" or not _valid_component_cache_key(key):
		return _component_refusal(version, str(offer.get("reason", "invalid_component_offer")), manual)
	checking = false
	_set_selected_update({"version": recipe["target"], "selected_asset": offer["asset"],
		"windows_component_key": key, "windows_component_plan": offer["plan"],
		"windows_component_recipe": recipe["descriptor"], "windows_component_base_files": recipe["base_files"],
		"windows_component_manifest": manifest_digest})
	_component_signed_envelope = ComponentPrevious.encode(manifest_bytes, signature_bytes)
	update_available.emit(latest_info)
	# A fresh signature/inventory proof can queue an opted-in idle transfer.
	# Discovery itself never starts a component download or restart.
	if not _sidebar_update_busy:
		_arm_windows_component_auto_download()
	return {"ok": true, "available": true, "info": latest_info}

func _scan_windows_component_inventory(recipe: Dictionary) -> Dictionary:
	return await ComponentPreflight.new().scan(get_tree(), recipe)

# Called only from the already signature-verified stable feed. Preserve the
# newest version in the sidebar even without a matching small package. A
# manual offer is a link to the fixed repository/tag, never an executable
# transfer authorization or a URL supplied by the feed.
func _component_refusal(version: String, reason: String, manual: bool) -> Dictionary:
	checking = false
	var page := _manual_release_page(version)
	if page.is_empty() or _compare_versions(version, current_version) <= 0:
		_set_selected_update({})
		return _fail("Некорректная версия обновления.", manual)
	_set_selected_update({"version": version, "manual_windows_release": true})
	_windows_auto_apply_pending = false
	_log("component update not available; explicit direct GitHub download only: " + reason)
	update_available.emit(latest_info)
	return {"ok": true, "available": true, "download_allowed": false, "reason": reason, "version": version, "release_page": page}

func _manual_release_page(version: String) -> String:
	if preload("res://update/windows_component_plan.gd")._version(version).is_empty():
		return ""
	return "https://github.com/Treninem/AI/releases/tag/v" + version

func _open_manual_release_page(page: String) -> int:
	# User initiated only; this does not execute setup or fetch code.
	return OS.shell_open(page)

func _valid_component_cache_key(key: String) -> bool:
	if not key.begins_with(COMPONENT_CACHE_PREFIX) or key.length() != COMPONENT_CACHE_PREFIX.length() + 64:
		return false
	for c in key.substr(COMPONENT_CACHE_PREFIX.length()):
		if not "0123456789abcdef".contains(c):
			return false
	return true

func _uses_windows_update_button() -> bool:
	return OS.get_name() == "Windows"


func _update_identity(info: Dictionary) -> String:
	if info.get("manual_windows_release") == true:
		var version := str(info.get("version", ""))
		return "manual-release:" + version if _component_profile() and not _manual_release_page(version).is_empty() else ""
	if info.has("windows_managed_identity"):
		var managed_id := str(info.get("windows_managed_identity", ""))
		return managed_id if _managed_claimed() and _valid_managed_identity(managed_id) else ""
	var component_key := str(info.get("windows_component_key", ""))
	if not component_key.is_empty():
		return component_key if _component_profile() and _valid_component_cache_key(component_key) else ""
	var asset: Dictionary = info.get("selected_asset", {})
	var version := str(info.get("version", ""))
	var expected := str(asset.get("sha256", "")).to_lower()
	if version.is_empty() or expected.length() != 64:
		return ""
	return version + ":" + expected


func _set_selected_update(info: Dictionary) -> void:
	var previous := _update_identity(latest_info)
	var next := _update_identity(info)
	latest_info = info
	_component_signed_envelope = PackedByteArray()
	if previous != next:
		_windows_auto_apply_pending = false
		_component_auto_download_pending = false
		downloaded_path = ""
		_downloaded_identity = ""
		update_offer_changed.emit()


func has_sidebar_update_offer() -> bool:
	if _managed_claimed() and (_managed_feed == null or not _managed_feed.is_current(_managed_lease)
			or latest_info.get("windows_managed_identity") != _managed_lease):
		return false
	return not _update_identity(latest_info).is_empty() and _compare_versions(str(latest_info.get("version", "")), current_version) > 0


func is_sidebar_update_busy() -> bool:
	return _sidebar_update_busy


# Only an actual transfer/handoff or an armed, still-applicable auto-install
# takes priority over autonomous mutations. A normal feed poll or an old
# downloaded path is not a restart request.
func mutation_update_has_priority() -> bool:
	if downloading or _sidebar_update_busy or _apply_call_active:
		return true
	# A component auto-offer is only a pending request, not permission to
	# interrupt an active owner/development action. It takes the fence at idle.
	return (not _component_profile() and _windows_auto_apply_pending and bool(settings.get("auto_apply", true))
		and _has_matching_download() and str(settings.get("last_windows_auto_attempt", "")) != _downloaded_identity)


# Presentation only: progress never participates in download authorization or integrity.
# received is the verified earlier parts plus currently accepted/stored bytes;
# it can legitimately decrease if a corrupt part is discarded or Range is ignored.
func get_sidebar_update_progress() -> Dictionary:
	return _sidebar_progress.duplicate()


func _set_sidebar_progress(stage: String, received := 0, total := 0) -> void:
	if not _sidebar_update_busy:
		return
	var bounded_total := maxi(0, total)
	var snapshot := {"stage": stage, "received": clampi(received, 0, bounded_total), "total": bounded_total}
	if snapshot != _sidebar_progress:
		_sidebar_progress = snapshot
		sidebar_update_progress_changed.emit(snapshot.duplicate())


func _has_matching_download() -> bool:
	return (has_sidebar_update_offer() and not downloaded_path.is_empty()
		and _downloaded_identity == _update_identity(latest_info) and FileAccess.file_exists(downloaded_path))


func install_sidebar_update() -> Dictionary:
	if not _uses_windows_update_button() or not has_sidebar_update_offer():
		return _fail("Нет нового проверенного обновления Windows", true)
	if checking or downloading or _sidebar_update_busy:
		return _fail("Проверка или загрузка обновления уже выполняется", true)
	_sidebar_update_busy = true
	_set_sidebar_progress("checking")
	sidebar_update_busy_changed.emit(true)
	if _managed_claimed():
		var managed_result := await _install_managed_sidebar()
		_sidebar_update_busy = false
		sidebar_update_busy_changed.emit(false)
		return managed_result
	if _component_profile():
		# Refresh inside the click lock so a stale offer cannot start a transfer.
		var refresh := await _check_latest_and_clear_stale(true)
		if not bool(refresh.get("ok", false)) or not has_sidebar_update_offer():
			_sidebar_update_busy = false
			sidebar_update_busy_changed.emit(false)
			if not bool(refresh.get("ok", false)):
				return refresh
			return _fail("Нет нового проверенного обновления Windows", true)
	if latest_info.get("manual_windows_release") == true:
		var page := _manual_release_page(str(latest_info.get("version", "")))
		var opened := not page.is_empty() and _open_manual_release_page(page) == OK
		_sidebar_update_busy = false
		sidebar_update_busy_changed.emit(false)
		return {"ok": true, "manual_required": true, "release_page": page} if opened else _fail("Не удалось открыть страницу ручного обновления.", true)
	var result := {"ok": true}
	if not _has_matching_download():
		result = await download_update(true, false)
	if result.get("ok", false):
		if await _wait_manual_restart_boundary():
			result = apply_downloaded_update(true)
		else:
			result = _fail("Безопасный перезапуск пока невозможен. Проверенный пакет сохранён; завершите текущие действия и повторите обновление.", true)
	# On success the Windows helper owns restart; keep the button disabled.
	if not bool(result.get("applying", false)):
		_sidebar_update_busy = false
		sidebar_update_busy_changed.emit(false)
	return result


func download_update(manual := true, allow_auto_apply := true) -> Dictionary:
	if latest_info.get("manual_windows_release") == true:
		return {"ok": false, "manual_required": true, "error": "Требуется ручной установщик с GitHub."}
	if _managed_claimed() or latest_info.has("windows_managed_identity"):
		return _fail("Загрузка нового формата доступна только через кнопку обновления.", manual)
	if downloading:
		return {"ok": false, "error": "download already running"}
	if not has_sidebar_update_offer():
		return {"ok": false, "error": "no newer update selected"}
	var component_key := str(latest_info.get("windows_component_key", ""))
	var component := not component_key.is_empty()
	if component != _component_profile() or (component and not _valid_component_cache_key(component_key)):
		return _fail("Загрузка полного пакета в этом режиме не выполняется.", manual)
	var identity := _update_identity(latest_info)
	var asset: Dictionary = latest_info.get("selected_asset", _platform_asset(latest_info))
	if asset.is_empty(): return {"ok": false, "error": "no platform asset"}
	var url := str(asset.get("url", ""))
	var expected := str(asset.get("sha256", "")).to_lower()
	var ext := "apk" if OS.get_name() == "Android" else "zip"
	var version := str(latest_info.get("version", "update"))
	var relative := "%s/AuroraFox-%s.%s" % [UPDATES_DIR, version, ext]
	if component:
		relative = COMPONENT_DIR.path_join(component_key).path_join("overlay.zip")
	var absolute := ProjectSettings.globalize_path(relative)
	var mkdir := DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	if component and mkdir != OK:
		return _fail("Не удалось подготовить папку маленького обновления.", manual)
	downloading = true
	_set_sidebar_progress("downloading", 0, int(asset.get("size", 0)))
	if manual:
		download_started.emit(latest_info)
	_log("download started url=%s manual=%s size=%d" % [url, manual, int(asset.get("size", 0))])
	var parts = asset.get("parts", [])
	var transfer: Dictionary
	if component:
		if not parts is Array or parts.is_empty():
			downloading = false
			return _fail("Подписанное описание маленького обновления не содержит частей.", manual)
		if _verified_file(absolute, int(asset.get("size", 0)), expected):
			transfer = {"ok": true, "reused_overlay": true}
		else:
			transfer = await _download_chunked_asset(asset, version, absolute, component_key)
	elif parts is Array and not parts.is_empty():
		transfer = await _download_chunked_asset(asset, version, absolute)
	else:
		transfer = await _download_legacy_asset(url, int(asset.get("size", 0)), absolute)
	downloading = false
	if not bool(transfer.get("ok", false)):
		return _fail(str(transfer.get("error", "Не удалось загрузить обновление")), manual)
	if identity != _update_identity(latest_info):
		return _fail("Выбранное обновление изменилось во время скачивания.", manual)
	_set_sidebar_progress("verifying")
	var actual := _sha256_file(absolute)
	if actual.is_empty() or actual != expected or (component and not _verified_file(absolute, int(asset.get("size", 0)), expected)):
		DirAccess.remove_absolute(absolute)
		return _fail("SHA-256 обновления не совпал. Собранный пакет удалён; проверенные части сохранены для повторной сборки.", manual)
	downloaded_path = absolute
	_downloaded_identity = identity
	_log("download verified version=%s sha256=%s resumed_parts=%d" % [version, actual, int(transfer.get("resumed_parts", 0))])
	if not component:
		update_ready.emit(latest_info, downloaded_path)
	var response := {"ok": true, "path": downloaded_path, "sha256": actual, "verified": true, "resumed_parts": int(transfer.get("resumed_parts", 0))}
	if allow_auto_apply and not component and bool(settings.get("auto_apply", true)):
		if _uses_windows_update_button():
			_arm_windows_auto_apply()
		elif not OS.has_feature("editor"):
			_log("verified update is configured for automatic apply")
			response["apply"] = apply_downloaded_update(manual)
	return response

func _component_auto_download_allowed() -> bool:
	return (supports_component_auto_updates() and bool(settings.get("auto_check", true))
		and bool(settings.get("component_auto_download", false)) and has_sidebar_update_offer()
		and not latest_info.get("manual_windows_release", false) and not _component_signed_envelope.is_empty())

func _arm_windows_component_auto_download() -> void:
	_component_auto_download_pending = _component_auto_download_allowed() and not _has_matching_download()
	if supports_component_auto_updates() and _has_matching_download():
		_arm_windows_auto_apply()
	_windows_auto_apply_poll = 0.0

func _try_windows_component_auto_download() -> void:
	if not _component_auto_download_pending:
		return
	if not _component_auto_download_allowed() or _has_matching_download():
		_component_auto_download_pending = false
		return
	if checking or downloading or _sidebar_update_busy or not _windows_auto_apply_allowed_now():
		return
	# Strict idle admission before acquiring the real transfer fence. While
	# a user action starts during transfer, retain bytes but never restart.
	_component_auto_download_pending = false
	_sidebar_update_busy = true
	_set_sidebar_progress("checking")
	sidebar_update_busy_changed.emit(true)
	var result := await download_update(false, false)
	_sidebar_update_busy = false
	sidebar_update_busy_changed.emit(false)
	if bool(result.get("ok", false)):
		_arm_windows_auto_apply()

func _automatic_apply_enabled() -> bool:
	if _component_profile():
		return supports_component_auto_updates() and bool(settings.get("auto_check", true)) and bool(settings.get("component_auto_apply", false)) and not _component_signed_envelope.is_empty()
	return bool(settings.get("auto_apply", true))

func _arm_windows_auto_apply() -> void:
	_windows_auto_apply_pending = (_uses_windows_update_button() and _automatic_apply_enabled()
		and _has_matching_download() and str(settings.get("last_windows_auto_attempt", "")) != _downloaded_identity)
	_windows_auto_apply_poll = 0.0

func _owner_restart_allowed_now() -> bool:
	if not is_inside_tree():
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.has_method("can_auto_apply_update") and bool(scene.call("can_auto_apply_update"))

func _manual_boundary_timeout_msec() -> int:
	return 180000

func _wait_manual_restart_boundary() -> bool:
	# The button owns the transfer/restart fence before reaching this point.
	# Wait cooperatively for Main's strict gate; never clear another job's
	# busy flag or restart while drafts, commits or tool work remain active.
	var identity := _downloaded_identity
	var deadline := Time.get_ticks_msec() + _manual_boundary_timeout_msec()
	var notified := false
	while is_inside_tree() and _sidebar_update_busy and _has_matching_download() and identity == _downloaded_identity:
		if _owner_restart_allowed_now():
			return true
		if Time.get_ticks_msec() >= deadline:
			return false
		if not notified:
			notified = true
			_set_sidebar_progress("waiting")
			var scene := get_tree().current_scene
			if scene != null and scene.has_method("_set_status"):
				scene.call("_set_status", "Обновление проверено. Ожидаю завершения текущих действий перед перезапуском.", false, false)
		await get_tree().create_timer(0.10).timeout
	return false

func _owner_quiet_restart_allowed_now() -> bool:
	if not is_inside_tree():
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.has_method("can_quiet_auto_apply_update") and bool(scene.call("can_quiet_auto_apply_update"))

func _windows_auto_apply_allowed_now() -> bool:
	return not OS.has_feature("editor") and _owner_quiet_restart_allowed_now()

func _try_windows_auto_apply() -> void:
	if not _windows_auto_apply_pending:
		return
	if not _automatic_apply_enabled() or not _has_matching_download() or str(settings.get("last_windows_auto_attempt", "")) == _downloaded_identity:
		_windows_auto_apply_pending = false
		return
	if checking or downloading or _sidebar_update_busy or not _windows_auto_apply_allowed_now():
		return
	_windows_auto_apply_pending = false
	_sidebar_update_busy = true
	sidebar_update_busy_changed.emit(true)
	# A broken candidate can roll back and restart this same version. Never
	# auto-loop the same package; the user can still retry it from the button.
	var previous_attempt := str(settings.get("last_windows_auto_attempt", ""))
	settings["last_windows_auto_attempt"] = _downloaded_identity
	if not _save_settings():
		settings["last_windows_auto_attempt"] = previous_attempt
		_sidebar_update_busy = false
		sidebar_update_busy_changed.emit(false)
		_fail("Не удалось сохранить состояние автообновления; доступна ручная установка", false)
		return
	_log("Windows automatic update verified and idle; handing off")
	var result := apply_downloaded_update(false)
	if not bool(result.get("applying", false)):
		_sidebar_update_busy = false
		sidebar_update_busy_changed.emit(false)

func _download_legacy_asset(url: String, size_bytes: int, absolute: String) -> Dictionary:
	# Compatibility path for already published signed manifests. V1.5+ releases
	# publish verified parts and use _download_chunked_asset instead.
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)
	var req := HTTPRequest.new()
	# Large signed release packages can take longer than 30 minutes on slow links.
	# The signed manifest size sets a bounded transfer window; integrity is
	# still checked against the signed SHA-256 before the package is applied.
	var timeout_seconds := _package_timeout_seconds(size_bytes)
	req.timeout = timeout_seconds
	req.download_file = absolute
	add_child(req)
	var headers := PackedStringArray(["User-Agent: AuroraFox-Updater/%s" % current_version])
	_log("download transfer timeout_seconds=%.0f" % timeout_seconds)
	var err := req.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		req.queue_free()
		return {"ok": false, "error": "Не удалось начать загрузку обновления: %s" % error_string(err)}
	_sidebar_legacy_request = req
	_sidebar_legacy_total = size_bytes
	var result: Array = await req.request_completed
	_sidebar_legacy_request = null
	_sidebar_legacy_total = 0
	req.queue_free()
	var code := int(result[1])
	var transport := int(result[0])
	if transport != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
		DirAccess.remove_absolute(absolute)
		return {"ok": false, "error": "Ошибка загрузки обновления: %s" % _request_failure(transport, code)}
	return {"ok": true, "resumed_parts": 0}

func _download_chunked_asset(asset: Dictionary, version: String, absolute: String, component_key := "") -> Dictionary:
	var validation := _validate_part_plan(asset)
	if not bool(validation.get("ok", false)):
		return validation
	var parts: Array = asset.get("parts", [])
	var part_dir := ProjectSettings.globalize_path("%s/%s.parts" % [UPDATES_DIR, _safe_component(version)])
	if not component_key.is_empty():
		if not _valid_component_cache_key(component_key) or absolute != ProjectSettings.globalize_path(COMPONENT_DIR.path_join(component_key).path_join("overlay.zip")):
			return {"ok": false, "error": "Путь маленького обновления не соответствует выбранной версии."}
		part_dir = absolute.get_base_dir().path_join("parts")
	var mkdir := DirAccess.make_dir_recursive_absolute(part_dir)
	if not component_key.is_empty() and mkdir != OK:
		return {"ok": false, "error": "Не удалось подготовить папку частей обновления."}
	var resumed := 0
	var committed := 0
	var total := int(validation.get("size", 0))
	for index in range(parts.size()):
		var part: Dictionary = parts[index]
		var name := str(part.get("name", ""))
		var final_path := part_dir.path_join(name)
		var partial_path := final_path + ".partial"
		var expected_size := int(part.get("size", 0))
		var expected_sha := str(part.get("sha256", "")).to_lower()
		if _verified_file(final_path, expected_size, expected_sha):
			resumed += 1
			committed += expected_size
			_set_sidebar_progress("downloading", committed, total)
			_log("update part resumed index=%d/%d name=%s" % [index + 1, parts.size(), name])
			continue
		if FileAccess.file_exists(final_path):
			DirAccess.remove_absolute(final_path)
		var retry_delay := PART_RETRY_MIN_SECONDS
		while true:
			_log("update part transfer index=%d/%d name=%s bytes=%d" % [index + 1, parts.size(), name, expected_size])
			var on_bytes := func(accepted: int):
				_set_sidebar_progress("downloading", committed + accepted, total)
			var result := await _download_part_once(str(part.get("url", "")), expected_size, partial_path, on_bytes)
			if bool(result.get("ok", false)) and _verified_file(partial_path, expected_size, expected_sha):
				if FileAccess.file_exists(final_path):
					DirAccess.remove_absolute(final_path)
				var rename_error := DirAccess.rename_absolute(partial_path, final_path)
				if rename_error == OK:
					committed += expected_size
					_set_sidebar_progress("downloading", committed, total)
					_log("update part verified index=%d/%d name=%s sha256=%s" % [index + 1, parts.size(), name, expected_sha])
					break
				result = {"ok": false, "error": "не удалось зафиксировать проверенную часть: %s" % error_string(rename_error)}
			# Keep a short partial file for the next HTTP Range request. A complete
			# but hash-invalid part cannot be trusted and is restarted from zero.
			var retained := 0
			if FileAccess.file_exists(partial_path):
				var partial := FileAccess.open(partial_path, FileAccess.READ)
				var partial_size := int(partial.get_length()) if partial != null else -1
				if partial != null:
					partial.close()
				if partial_size < 0 or partial_size >= expected_size:
					DirAccess.remove_absolute(partial_path)
				else:
					retained = partial_size
			_set_sidebar_progress("retrying", committed + retained, total)
			_log("update part retry index=%d/%d delay=%.0f error=%s" % [index + 1, parts.size(), retry_delay, str(result.get("error", "ошибка проверки"))])
			await get_tree().create_timer(retry_delay).timeout
			retry_delay = minf(PART_RETRY_MAX_SECONDS, retry_delay * 2.0)
	_set_sidebar_progress("verifying")
	var assembled := _assemble_verified_parts(parts, part_dir, absolute)
	if not bool(assembled.get("ok", false)):
		return assembled
	return {"ok": true, "resumed_parts": resumed, "parts": parts.size()}

func _validate_part_plan(asset: Dictionary) -> Dictionary:
	var parts = asset.get("parts", [])
	if not parts is Array or parts.is_empty():
		return {"ok": false, "error": "Подписанный manifest не содержит частей обновления"}
	var total := 0
	var names := {}
	for raw in parts:
		if not raw is Dictionary:
			return {"ok": false, "error": "Некорректное описание части обновления"}
		var part: Dictionary = raw
		var name := str(part.get("name", ""))
		var url := str(part.get("url", ""))
		var sha := str(part.get("sha256", "")).to_lower()
		var size := int(part.get("size", 0))
		if name.is_empty() or name != name.get_file() or name.contains("..") or names.has(name):
			return {"ok": false, "error": "Небезопасное или повторяющееся имя части обновления"}
		if not url.begins_with("https://") or sha.length() != 64 or not sha.is_valid_hex_number() or size <= 0 or size > PART_MAX_BYTES:
			return {"ok": false, "error": "Некорректный URL, размер или SHA-256 части обновления"}
		names[name] = true
		total += size
	if total != int(asset.get("size", 0)):
		return {"ok": false, "error": "Суммарный размер частей не совпадает с подписанным размером пакета"}
	return {"ok": true, "parts": parts.size(), "size": total}

func _download_part_once(url: String, size_bytes: int, target: String, on_bytes := Callable()) -> Dictionary:
	var offset := 0
	if FileAccess.file_exists(target):
		var existing := FileAccess.open(target, FileAccess.READ)
		if existing != null:
			offset = int(existing.get_length())
			existing.close()
	if offset < 0 or offset >= size_bytes:
		DirAccess.remove_absolute(target)
		offset = 0
	var headers := PackedStringArray(["User-Agent: AuroraFox-Updater/%s" % current_version, "Accept-Encoding: identity"])
	if offset > 0:
		headers.append("Range: bytes=%d-" % offset)
	var current_url := url
	var parser := RegEx.create_from_string("^(https?)://([A-Za-z0-9.-]+)(?::([0-9]+))?(/[^#\\r\\n]*)?$")
	var timeout_ms := int(_part_timeout_seconds(size_bytes) * 1000)
	for _hop in range(6):
		var parsed := parser.search(current_url)
		if parsed == null or not _update_part_url_allowed(current_url):
			return {"ok": false, "error": "недопустимый URL загрузки части"}
		var scheme := parsed.get_string(1)
		var host := parsed.get_string(2)
		var port_text := parsed.get_string(3)
		var port := int(port_text) if not port_text.is_empty() else (443 if scheme == "https" else 80)
		var request_path := parsed.get_string(4)
		var client := HTTPClient.new()
		if port < 1 or port > 65535 or client.connect_to_host(host, port, TLSOptions.client() if scheme == "https" else null) != OK:
			return {"ok": false, "error": "не удалось открыть соединение для части"}
		var deadline := Time.get_ticks_msec() + timeout_ms
		while client.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
			if client.poll() != OK or Time.get_ticks_msec() >= deadline:
				client.close()
				return {"ok": false, "error": "ошибка соединения при загрузке части"}
			await get_tree().process_frame
		if client.get_status() != HTTPClient.STATUS_CONNECTED or client.request(HTTPClient.METHOD_GET, request_path if not request_path.is_empty() else "/", headers) != OK:
			client.close()
			return {"ok": false, "error": "запрос части не запущен"}
		deadline = Time.get_ticks_msec() + timeout_ms
		while client.get_status() == HTTPClient.STATUS_REQUESTING:
			if client.poll() != OK or Time.get_ticks_msec() >= deadline:
				client.close()
				return {"ok": false, "error": "не получены заголовки части"}
			if client.get_status() == HTTPClient.STATUS_REQUESTING:
				await get_tree().process_frame
		if not client.has_response():
			client.close()
			return {"ok": false, "error": "сервер не ответил на запрос части"}
		var code := client.get_response_code()
		var response_headers := client.get_response_headers()
		if code in [301, 302, 303, 307, 308]:
			var location := _header_value(response_headers, "location")
			client.close()
			if location.begins_with("//"):
				current_url = scheme + ":" + location
			elif location.begins_with("/"):
				current_url = scheme + "://" + host + (":" + port_text if not port_text.is_empty() else "") + location
			else:
				current_url = location
			continue
		if code not in [200, 206]:
			client.close()
			return {"ok": false, "error": _request_failure(HTTPRequest.RESULT_SUCCESS, code)}
		var append := offset > 0 and code == 206
		if code == 206:
			var content_range := _header_value(response_headers, "content-range").to_lower()
			if not append or content_range != "bytes %d-%d/%d" % [offset, size_bytes - 1, size_bytes]:
				client.close()
				return {"ok": false, "error": "сервер вернул неверный Content-Range для продолжения части"}
		var start := offset if append else 0
		var content_length := client.get_response_body_length()
		var encoding := _header_value(response_headers, "content-encoding").to_lower()
		if (content_length >= 0 and content_length != size_bytes - start) or encoding not in ["", "identity"]:
			client.close()
			return {"ok": false, "error": "сервер вернул неожиданный размер или кодировку части"}
		var file := FileAccess.open(target, FileAccess.READ_WRITE if append else FileAccess.WRITE)
		if file == null:
			client.close()
			return {"ok": false, "error": "не удалось сохранить байты части обновления"}
		if append:
			file.seek_end()
		var received := 0
		if on_bytes.is_valid():
			on_bytes.call(start)
		deadline = Time.get_ticks_msec() + timeout_ms
		while client.get_status() == HTTPClient.STATUS_BODY and Time.get_ticks_msec() < deadline:
			var progressed := false
			# Bound frame work and buffer size; persist already-read bytes even if
			# the socket closes before the promised Content-Length is delivered.
			for _read in range(16):
				if client.get_status() != HTTPClient.STATUS_BODY:
					break
				var chunk := client.read_response_body_chunk()
				if chunk.is_empty():
					break
				if received + chunk.size() > size_bytes - start or not file.store_buffer(chunk):
					file.close()
					client.close()
					return {"ok": false, "error": "не удалось безопасно сохранить часть обновления"}
				progressed = true
				received += chunk.size()
			if progressed:
				deadline = Time.get_ticks_msec() + timeout_ms
				if on_bytes.is_valid():
					on_bytes.call(start + received)
			if client.get_status() != HTTPClient.STATUS_BODY:
				break
			if client.poll() != OK:
				break
			await get_tree().process_frame
		file.close()
		client.close()
		if received != size_bytes - start:
			return {"ok": false, "error": "загрузка прервана; полученные байты сохранены для продолжения", "bytes": received}
		return {"ok": true, "resumed_from": start, "bytes": received}
	return {"ok": false, "error": "слишком много перенаправлений при загрузке части"}

func _update_part_url_allowed(url: String) -> bool:
	return url.begins_with("https://")

func _header_value(headers: PackedStringArray, wanted: String) -> String:
	var prefix := wanted.to_lower() + ":"
	for raw in headers:
		var line := str(raw)
		if line.to_lower().begins_with(prefix):
			return line.substr(line.find(":") + 1).strip_edges()
	return ""

func _part_timeout_seconds(size_bytes: int) -> float:
	# Timeout is per small part and detects lack of progress. There is no total
	# update deadline: failed parts retry after reconnection and verified parts stay.
	return clampf(float(maxi(0, size_bytes)) / 131072.0, PART_TIMEOUT_MIN_SECONDS, PART_TIMEOUT_MAX_SECONDS)

func _verified_file(path: String, expected_size: int, expected_sha: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var actual_size := file.get_length()
	file.close()
	return actual_size == expected_size and _sha256_file(path) == expected_sha

func _assemble_verified_parts(parts: Array, part_dir: String, absolute: String) -> Dictionary:
	var temporary := absolute + ".assembling"
	if FileAccess.file_exists(temporary):
		DirAccess.remove_absolute(temporary)
	var output := FileAccess.open(temporary, FileAccess.WRITE)
	if output == null:
		return {"ok": false, "error": "Не удалось создать собираемый пакет обновления"}
	for raw in parts:
		var part: Dictionary = raw
		var input := FileAccess.open(part_dir.path_join(str(part.get("name", ""))), FileAccess.READ)
		if input == null:
			output.close()
			DirAccess.remove_absolute(temporary)
			return {"ok": false, "error": "Проверенная часть обновления исчезла перед сборкой"}
		while input.get_position() < input.get_length():
			output.store_buffer(input.get_buffer(mini(4 * 1024 * 1024, input.get_length() - input.get_position())))
		input.close()
	output.close()
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)
	var rename_error := DirAccess.rename_absolute(temporary, absolute)
	if rename_error != OK:
		DirAccess.remove_absolute(temporary)
		return {"ok": false, "error": "Не удалось зафиксировать собранный пакет: %s" % error_string(rename_error)}
	return {"ok": true}

func _safe_component(value: String) -> String:
	var out := ""
	for character in value:
		var c := str(character)
		if c.is_valid_int() or c in [".", "-", "_"]:
			out += c
	return out if not out.is_empty() else "update"

func apply_downloaded_update(manual := true) -> Dictionary:
	# The older updater overlay can call apply directly, without the sidebar
	# click lock. Hold a synchronous admission fence through update_applying
	# callbacks and dispatch; a failed/unsupported apply releases it.
	if _apply_call_active:
		return {"ok": false, "error": "Установка обновления уже выполняется."}
	_apply_call_active = true
	var result := _apply_downloaded_update_impl(manual)
	_apply_call_active = false
	if OS.get_name() == "Windows" and bool(result.get("applying", false)) and not _sidebar_update_busy:
		# Legacy success has already requested process exit.
		_sidebar_update_busy = true
		sidebar_update_busy_changed.emit(true)
	return result

func _apply_downloaded_update_impl(manual: bool) -> Dictionary:
	# The click's initial idle check can go stale while downloading.
	if OS.get_name() == "Windows" and not OS.has_feature("editor") and not (_owner_restart_allowed_now() if manual else _owner_quiet_restart_allowed_now()):
		return _fail("Пакет сохранён. Завершите текущие действия и черновики, затем повторите установку.", manual)
	if _managed_claimed() or latest_info.has("windows_managed_identity"):
		return _fail("Установка нового формата требует отдельной проверки.", manual)
	# Overlay activation is a separate cycle; never use full directory replace.
	if _component_profile() or latest_info.has("windows_component_key"):
		if not (WINDOWS_COMPONENT_APPLY_ENABLED or OS.has_feature(WINDOWS_COMPONENT_CANDIDATE_FEATURE)) or not _component_profile() or not _has_matching_download():
			return _fail("Маленький пакет проверен, но его установка пока отключена.", manual)
		_set_sidebar_progress("applying")
		return _start_component_activation(manual)
	if not _has_matching_download():
		return _fail("Нет файла, соответствующего выбранному подписанному обновлению", manual)
	_set_sidebar_progress("applying")
	update_applying.emit(latest_info)
	if OS.get_name() == "Windows":
		return _apply_windows_update(manual)
	if OS.get_name() == "Android":
		return _apply_android_update(manual)
	return _fail("Автообновление пока поддерживает Windows и Android", manual)

func _start_component_activation(manual: bool) -> Dictionary:
	var nonce := Crypto.new().generate_random_bytes(32).hex_encode()
	var request := ComponentHandoff.make_request(latest_info, str(latest_info.get("windows_component_manifest", "")), nonce)
	if request.is_empty() or not _verified_file(downloaded_path, request["package_bytes"], request["package_sha256"]):
		return _fail("Маленький пакет не прошёл последнюю проверку перед установкой.", manual)
	var previous := ComponentPrevious.find_authentic_predecessor(OS.get_executable_path(), current_version, _verify_manifest_signature)
	if not previous.is_empty():
		request["previous"] = previous
	var authorization := ComponentPrevious.reconstruct_authorization(_component_signed_envelope, request["spec"]["target_version"], nonce, _verify_manifest_signature, current_version)
	var signed_asset: Dictionary = authorization.get("asset", {})
	if authorization.get("spec") != request["spec"] or signed_asset.get("sha256") != request["package_sha256"] or signed_asset.get("size") != request["package_bytes"]:
		return _fail("Подписанное описание маленького обновления больше не соответствует выбранному пакету.", manual)
	var started := ComponentHandoff.start(request, downloaded_path, _component_signed_envelope)
	if started.is_empty():
		return _fail("Не удалось запустить помощник маленького обновления.", manual)
	_sidebar_update_busy = true
	sidebar_update_busy_changed.emit(true)
	update_applying.emit(latest_info)
	_wait_component_owner_handoff.call_deferred(started, manual)
	return {"ok": true, "applying": true, "waiting_for_helper": true}

func _wait_component_owner_handoff(job: Dictionary, manual: bool) -> void:
	var deadline := Time.get_ticks_msec() + 180000
	var pid := int(job.get("pid", -1))
	var notified_busy := false
	var cancelling := false
	var requested := false
	while is_inside_tree() and pid > 0 and OS.is_process_running(pid):
		if not cancelling and Time.get_ticks_msec() >= deadline:
			cancelling = true
			ComponentHandoff.cancel(job)
			_log("component helper cooperative cancellation requested; waiting for exit")
		if not cancelling and ComponentHandoff.ready(job) and OS.is_process_running(pid):
			if (_owner_restart_allowed_now() if manual else _owner_quiet_restart_allowed_now()):
				if requested:
					if ComponentHandoff.acknowledged(job) and OS.is_process_running(pid):
						_log("windows component owner handed off after signed staging and scoped lease")
						get_tree().quit()
						return
				else:
					requested = ComponentHandoff.authorize_quit(job)
					if not requested:
						cancelling = true
						ComponentHandoff.cancel(job)
			# The helper cannot replace files until its owner quits. Keep the
			# existing bounded wait and do not discard work started meanwhile.
			if not (_owner_restart_allowed_now() if manual else _owner_quiet_restart_allowed_now()) and not notified_busy:
				notified_busy = true
				_log("component activation waits for owner to finish local work")
				var scene := get_tree().current_scene
				if scene != null and scene.has_method("_set_status"):
					scene.call("_set_status", "Установка готова. Завершите текущие действия для перезапуска.", false, true)
		await get_tree().create_timer(0.10).timeout
	# A helper never begins mutation until this application exits. Don't exit
	# if readiness was not confirmed, and don't permit repeated active requests.
	if pid > 0 and OS.is_process_running(pid):
		ComponentHandoff.cancel(job)
	_sidebar_update_busy = false
	sidebar_update_busy_changed.emit(false)
	_fail("Установка маленького обновления не началась. Текущая версия не заменялась.", manual)

var _settings_storage_warning := ""

func _set_user_update_option(key: String, value: Variant) -> bool:
	var previous = settings.get(key)
	settings[key] = value
	if _save_settings():
		return true
	settings[key] = previous
	_settings_storage_warning = "Не удалось сохранить настройку обновления. Изменение отменено."
	settings_changed.emit(get_settings())
	_fail(_settings_storage_warning, true)
	return false

func set_auto_check(value: bool) -> void:
	if _set_user_update_option("auto_check", value) and supports_component_auto_updates():
		_arm_windows_component_auto_download()
		_arm_windows_auto_apply()

func set_auto_download(value: bool) -> void:
	var key := "component_auto_download" if supports_component_auto_updates() else "auto_download"
	if _set_user_update_option(key, value) and supports_component_auto_updates():
		_arm_windows_component_auto_download()

func set_auto_apply(value: bool) -> void:
	var key := "component_auto_apply" if supports_component_auto_updates() else "auto_apply"
	if _set_user_update_option(key, value) and _uses_windows_update_button():
		_arm_windows_auto_apply()

func set_check_interval_minutes(value: int) -> void:
	var previous_minutes = settings.get("check_interval_minutes")
	var previous_hours = settings.get("check_interval_hours")
	settings["check_interval_minutes"] = clampi(value, MIN_CHECK_INTERVAL_MINUTES, MAX_CHECK_INTERVAL_MINUTES)
	# An older version can safely read a conservative hourly interval on rollback.
	settings["check_interval_hours"] = ceili(float(settings["check_interval_minutes"]) / 60.0)
	if _save_settings():
		return
	settings["check_interval_minutes"] = previous_minutes
	settings["check_interval_hours"] = previous_hours
	_settings_storage_warning = "Не удалось сохранить настройку обновления. Изменение отменено."
	settings_changed.emit(get_settings())
	_fail(_settings_storage_warning, true)

func set_check_interval_hours(value: int) -> void:
	set_check_interval_minutes(clampi(value, 1, 168) * 60)

func get_settings() -> Dictionary:
	var current := settings.duplicate(true)
	if supports_component_auto_updates():
		current["auto_download"] = bool(settings.get("component_auto_download", false))
		current["auto_apply"] = bool(settings.get("component_auto_apply", false))
	if not _settings_storage_warning.is_empty():
		current["_storage_warning"] = _settings_storage_warning
	return current

func _platform_asset(info: Dictionary) -> Dictionary:
	var assets = info.get("assets", {})
	if not assets is Dictionary: return {}
	if OS.get_name() == "Windows": return assets.get("windows", {})
	if OS.get_name() == "Android": return assets.get("android", {})
	return {}

func _package_timeout_seconds(size_bytes: int) -> float:
	# The previous fixed 1800-second timeout cut off the 1.99 GB Windows ZIP
	# on the owner PC twice, exactly at 30 minutes. Allow at least an hour and
	# budget down to 256 KiB/s, capped at three hours for a stalled transfer.
	return clampf(float(maxi(0, size_bytes)) / 262144.0, 3600.0, 10800.0)

func _fetch_manifest_signature() -> Dictionary:
	if not FileAccess.file_exists(PUBLIC_KEY_PATH):
		return {"ok": false, "error": "В этой сборке отсутствует публичный ключ обновлений TRENVOQ AI"}
	var response := await _fetch_release_asset("update.sig", MANIFEST_SIG_URL)
	if not bool(response.get("ok", false)):
		return {"ok": false, "error": "Подпись update.sig недоступна: %s" % str(response.get("error", "нет ответа"))}
	var signature: PackedByteArray = response.get("body", PackedByteArray())
	if signature.size() < ComponentPrevious.MIN_SIGNATURE or signature.size() > ComponentPrevious.MAX_SIGNATURE:
		return {"ok": false, "error": "Недопустимый размер файла update.sig"}
	return {"ok": true, "signature": signature}

func _fetch_release_asset(filename: String, direct_url: String) -> Dictionary:
	var asset_limit := ComponentPrevious.MAX_SIGNATURE if filename == "update.sig" else ComponentPrevious.MAX_MANIFEST
	var direct := await _request_bytes(direct_url, "application/octet-stream", asset_limit)
	if bool(direct.get("ok", false)) or int(direct.get("code", 0)) == 404:
		return direct
	# A failed redirect/TLS/DNS request to github.com can still leave the
	# official GitHub API reachable. Asset bytes remain untrusted until RSA
	# signature verification (and the package SHA-256 gate).
	var release := await _request_bytes(RELEASE_API_URL, "application/vnd.github+json")
	if not bool(release.get("ok", false)):
		return {"ok": false, "error": "%s; GitHub API: %s" % [str(direct.get("error", "нет ответа")), str(release.get("error", "нет ответа"))]}
	var release_bytes: PackedByteArray = release.get("body", PackedByteArray())
	var metadata = JSON.parse_string(release_bytes.get_string_from_utf8())
	if not metadata is Dictionary or bool(metadata.get("draft", true)) or bool(metadata.get("prerelease", true)):
		return {"ok": false, "error": "GitHub API не вернул опубликованный stable-релиз"}
	var assets = metadata.get("assets", [])
	if not assets is Array:
		return {"ok": false, "error": "GitHub API не вернул список файлов релиза"}
	for asset in assets:
		if asset is Dictionary and str(asset.get("name", "")) == filename:
			var api_url := str(asset.get("url", ""))
			if not api_url.begins_with(RELEASE_ASSET_API_PREFIX):
				return {"ok": false, "error": "GitHub API вернул неожиданный адрес файла"}
			_log("stable asset fallback via GitHub API name=%s tag=%s" % [filename, str(metadata.get("tag_name", ""))])
			var fallback := await _request_bytes(api_url, "application/octet-stream", asset_limit)
			if bool(fallback.get("ok", false)):
				return fallback
			return {"ok": false, "error": "%s; GitHub API asset: %s" % [str(direct.get("error", "нет ответа")), str(fallback.get("error", "нет ответа"))]}
	return {"ok": false, "error": "В stable-релизе отсутствует %s" % filename}

func _request_bytes(url: String, accept: String, max_bytes := ComponentPrevious.MAX_MANIFEST) -> Dictionary:
	for attempt in range(2):
		var req := HTTPRequest.new()
		req.timeout = 25.0
		req.body_size_limit = max_bytes
		add_child(req)
		var headers := PackedStringArray(["Accept: " + accept, "User-Agent: AuroraFox-Updater/%s" % current_version])
		var start_error := req.request(url, headers, HTTPClient.METHOD_GET)
		if start_error != OK:
			req.queue_free()
			return {"ok": false, "error": "запрос не запущен: %s" % error_string(start_error), "code": 0}
		var result: Array = await req.request_completed
		req.queue_free()
		var transport := int(result[0])
		var code := int(result[1])
		_log("update HTTP url=%s result=%d status=%d attempt=%d" % [url, transport, code, attempt + 1])
		if transport == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300:
			return {"ok": true, "body": result[3], "code": code}
		var detail := _request_failure(transport, code)
		if attempt == 0 and (transport != HTTPRequest.RESULT_SUCCESS or code >= 500):
			await get_tree().create_timer(1.0).timeout
			continue
		return {"ok": false, "error": detail, "code": code, "result": transport}
	return {"ok": false, "error": "повторный запрос не завершился", "code": 0}

func _request_failure(result: int, code: int) -> String:
	if result == HTTPRequest.RESULT_SUCCESS:
		if code == 0: return "сервер не прислал HTTP-ответ"
		return "HTTP %d" % code
	match result:
		HTTPRequest.RESULT_CANT_RESOLVE: return "не удалось определить адрес сервера (DNS), код Godot %d" % result
		HTTPRequest.RESULT_CANT_CONNECT: return "нет соединения с сервером, код Godot %d" % result
		HTTPRequest.RESULT_CONNECTION_ERROR: return "соединение прервано, код Godot %d" % result
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR: return "ошибка защищённого соединения TLS, код Godot %d" % result
		HTTPRequest.RESULT_TIMEOUT: return "истекло время ожидания сети, код Godot %d" % result
		HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED: return "слишком много перенаправлений, код Godot %d" % result
		_: return "сетевая ошибка Godot %d, HTTP %d" % [result, code]

func _verify_manifest_signature(payload: PackedByteArray, signature: PackedByteArray) -> bool:
	var key := CryptoKey.new()
	var key_error := key.load(PUBLIC_KEY_PATH, true)
	if key_error != OK or not key.is_public_only():
		_log("update public key failed to load: %s" % error_string(key_error))
		return false
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK: return false
	if ctx.update(payload) != OK: return false
	var digest := ctx.finish()
	return Crypto.new().verify(HashingContext.HASH_SHA256, digest, signature, key)

func _apply_windows_update(visible_errors := true) -> Dictionary:
	if _component_profile() or latest_info.has("windows_component_key"):
		return _fail("Полная замена папки запрещена для маленького пакета.", visible_errors)
	if OS.has_feature("editor"):
		return _fail("Установка обновления отключена при запуске из редактора Godot", visible_errors)
	var helper_res := "res://update/windows_updater.ps1"
	var helper_user := UPDATES_DIR + "/windows_updater.ps1"
	if not _copy_text_resource(helper_res, helper_user):
		return _fail("Не удалось подготовить Windows updater", visible_errors)
	var install_dir := OS.get_executable_path().get_base_dir()
	var exe_name := OS.get_executable_path().get_file()
	var health := ProjectSettings.globalize_path(UPDATES_DIR + "/health-%s.ok" % str(latest_info.get("version", "next")))
	if FileAccess.file_exists(health): DirAccess.remove_absolute(health)
	var expected := str(latest_info.get("selected_asset", {}).get("sha256", ""))
	var expected_version := str(latest_info.get("version", ""))
	var nonce := Crypto.new().generate_random_bytes(32).hex_encode()
	if expected_version.is_empty() or not _is_update_health_nonce(nonce):
		return _fail("Не удалось подготовить подтверждение запуска Windows", visible_errors)
	var args := PackedStringArray([
		"-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
		"-File", ProjectSettings.globalize_path(helper_user),
		"-Package", downloaded_path,
		"-InstallDir", install_dir,
		"-ParentPid", str(OS.get_process_id()),
		"-ExeName", exe_name,
		"-ExpectedSha256", expected,
		"-HealthFile", health,
		"-ExpectedVersion", expected_version,
		"-HealthNonce", nonce
	])
	var pid := OS.create_process("powershell.exe", args, false)
	if pid <= 0: return _fail("Не удалось запустить updater helper", visible_errors)
	_log("windows updater launched pid=%d" % pid)
	get_tree().quit()
	return {"ok": true, "applying": true, "automatic": not visible_errors}

func _apply_android_update(visible_errors := true) -> Dictionary:
	if not Engine.has_singleton("AuroraFoxRuntime"):
		return _fail("Android updater plugin отсутствует в этой сборке", visible_errors)
	var plugin := Engine.get_singleton("AuroraFoxRuntime")
	if not plugin.has_method("installUpdateApk"):
		return _fail("Android runtime не поддерживает установку обновления", visible_errors)
	var raw = plugin.call("installUpdateApk", downloaded_path)
	var parsed = JSON.parse_string(str(raw))
	if parsed is Dictionary:
		parsed["automatic"] = not visible_errors
		if bool(parsed.get("ok", false)):
			_log("android package installer opened")
			return parsed
		if bool(parsed.get("requires_permission", false)):
			_log("android unknown-app-source permission requested")
			return parsed
		return _fail(str(parsed.get("error", "Не удалось открыть установщик Android")), visible_errors)
	return _fail("Некорректный ответ Android updater", visible_errors)

func _compare_versions(a: String, b: String) -> int:
	var aa := _version_parts(a)
	var bb := _version_parts(b)
	var count := maxi(aa.size(), bb.size())
	for i in range(count):
		var av := int(aa[i]) if i < aa.size() else 0
		var bv := int(bb[i]) if i < bb.size() else 0
		if av > bv: return 1
		if av < bv: return -1
	return 0

func _version_parts(value: String) -> Array:
	var clean := value.strip_edges().trim_prefix("v")
	clean = clean.split("-", false)[0]
	var out: Array = []
	for part in clean.split(".", false):
		var digits := ""
		for c in part:
			if str(c).is_valid_int(): digits += str(c)
			else: break
		out.append(int(digits) if not digits.is_empty() else 0)
	return out

func _sha256_file(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return ""
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK: return ""
	while file.get_position() < file.get_length():
		ctx.update(file.get_buffer(mini(1024 * 1024, file.get_length() - file.get_position())))
	file.close()
	return ctx.finish().hex_encode().to_lower()

func _copy_text_resource(source: String, target: String) -> bool:
	var src := FileAccess.open(source, FileAccess.READ)
	if src == null: return false
	var text := src.get_as_text()
	src.close()
	var target_abs := ProjectSettings.globalize_path(target)
	DirAccess.make_dir_recursive_absolute(target_abs.get_base_dir())
	var dst := FileAccess.open(target, FileAccess.WRITE)
	if dst == null: return false
	dst.store_string(text)
	dst.close()
	return true

# Only the normal Windows main-scene startup coordinator calls this. The helper
# can safely keep its legacy marker format, but the autoload is no longer proof
# that the replacement application has loaded or restored its preferences.
func confirm_windows_update_after_startup(main: Node) -> void:
	if OS.get_name() != "Windows":
		return
	var args := OS.get_cmdline_user_args()
	var component_claim := ComponentReadiness.prepare(args, current_version, OS.get_executable_path())
	if not component_claim.is_empty():
		_log("bound component startup claim accepted")
		await _publish_update_health_when_ready(main, component_claim["receipt"], component_claim["nonce"])
		return
	if args.has("--trenvoq-component-ready"):
		_log("bound component startup claim rejected; no readiness proof emitted")
		return
	var canonical := ProjectSettings.globalize_path(UPDATES_DIR + "/health-%s.ok" % current_version)
	var receipt := _decode_windows_update_receipt_args(args, canonical)
	if receipt.is_empty():
		return
	await _publish_update_health_when_ready(main, canonical, str(receipt.get("nonce", "")))

func _windows_update_path_key(value: String) -> String:
	return value.replace("\\", "/").to_lower()

func _decode_windows_update_receipt_args(args: PackedStringArray, canonical: String) -> Dictionary:
	if canonical.is_empty() or args.size() < 2 or args[0] != "--aurora-update-health":
		return {}
	var expected := _windows_update_path_key(canonical)
	if args.size() == 6 and args[2] == "--aurora-update-version" and args[4] == "--aurora-update-nonce":
		if _windows_update_path_key(args[1]) != expected or args[3] != current_version or not _is_update_health_nonce(args[5]):
			return {}
		return {"nonce": args[5]}
	if args.size() == 2 and _windows_update_path_key(args[1]) == expected:
		return {"nonce": ""}
	# 1.5.0.3 used an unquoted Start-Process argument. Match only the exact
	# tokenization of the app-owned expected path; never join external input.
	var fixed_tokens := expected.replace("\t", " ").split(" ", false)
	if args.size() - 1 != fixed_tokens.size():
		return {}
	for i in range(fixed_tokens.size()):
		if _windows_update_path_key(args[i + 1]) != fixed_tokens[i]:
			return {}
	return {"nonce": ""}

func _is_update_health_nonce(nonce: String) -> bool:
	if nonce.length() != 64: return false
	for character in nonce:
		if not "0123456789abcdef".contains(character):
			return false
	return true

func _post_update_startup_ready(main: Node) -> bool:
	return _post_update_startup_blocker(main).is_empty()

func _post_update_startup_blocker(main: Node) -> String:
	if not is_inside_tree() or not is_instance_valid(main) or main != get_tree().current_scene:
		return "main_scene_not_current"
	if not main.is_node_ready():
		return "main_scene_not_ready"
	if main.get("installed_smoke_mode") != false or not (main.get("input") is TextEdit):
		return "normal_composer_not_ready"
	# A truly visible Windows startup must have laid out the exact controls
	# before we confirm a normal post-update restart. Headless checks are
	# diagnostics only, not a qualification of the user's Windows window.
	if OS.get_name() == "Windows" and DisplayServer.get_name() != "headless":
		if not (main is Control) or not preload("res://scripts/trenvoq_window_chrome_preview.gd").startup_controls_ready(main):
			return "window_controls_not_ready"
	var autonomy := main.get_node_or_null("AutonomySettings") as AutonomySettingsManager
	var guard := main.get_node_or_null("UpdateAutonomyGuard") as UpdateAutonomyGuard
	if autonomy == null or guard == null:
		return "autonomy_guard_not_present"
	if not autonomy.startup_preferences_applied:
		return "startup_preferences_not_applied"
	if autonomy.coordinator == null or autonomy.core_pipeline == null or autonomy.learning_curator == null:
		return "autonomy_services_not_bound"
	if guard.updater != self or guard.coordinator != autonomy.coordinator or guard.core_pipeline != autonomy.core_pipeline:
		return "autonomy_guard_not_bound"
	if autonomy.coordinator.autonomous_enabled:
		var timer: Timer = autonomy.coordinator._timer
		if timer == null or timer.is_stopped():
			return "autonomy_timer_not_running"
		if autonomy.coordinator._state_recovery_blocked:
			return "autonomy_recovery_blocked"
	return ""

func _publish_update_health_when_ready(main: Node, health: String, nonce := "") -> bool:
	if health.is_empty() or (not nonce.is_empty() and not _is_update_health_nonce(nonce)): return false
	var deadline := Time.get_ticks_msec() + (60000 if not nonce.is_empty() else 12000)
	var last_blocker := ""
	while true:
		var blocker := _post_update_startup_blocker(main)
		if blocker.is_empty():
			break
		if blocker != last_blocker:
			_log("post-update startup waiting: " + blocker)
			last_blocker = blocker
		if not is_inside_tree() or not is_instance_valid(main) or Time.get_ticks_msec() >= deadline:
			_log("post-update startup proof not published: " + blocker)
			return false
		await get_tree().process_frame
	if FileAccess.file_exists(health):
		_log("post-update startup proof already exists; refusing overwrite")
		return false
	var temporary := health + ".tmp-" + str(OS.get_process_id())
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		_log("post-update startup proof output unavailable: " + str(FileAccess.get_open_error()))
		return false
	var receipt := "ok|%s|%s|%d" % [current_version, nonce, OS.get_process_id()] if not nonce.is_empty() else "ok %s %s" % [current_version, Time.get_datetime_string_from_system()]
	var written := file.store_string(receipt)
	file.flush()
	written = written and file.get_error() == OK
	file.close()
	if not written or DirAccess.rename_absolute(temporary, health) != OK:
		DirAccess.remove_absolute(temporary)
		_log("post-update startup proof could not be written atomically")
		return false
	_log("post-update health marker written after main and autonomy startup")
	return true

func _ensure_dirs() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(UPDATES_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOG_PATH.get_base_dir()))

func _read_update_settings(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parser := JSON.new()
	var result := parser.parse(f.get_as_text())
	f.close()
	if result != OK or not parser.data is Dictionary:
		return {}
	var parsed: Dictionary = parser.data
	for key in ["auto_check", "auto_download", "auto_apply", "component_auto_download", "component_auto_apply"]:
		if parsed.has(key) and not parsed[key] is bool:
			return {}
	return parsed

func _load_settings() -> void:
	var temp := SETTINGS_PATH + ".tmp"
	var parsed := _read_update_settings(SETTINGS_PATH)
	if parsed.is_empty() and FileAccess.file_exists(temp):
		parsed = _read_update_settings(temp)
		if not parsed.is_empty():
			var target := ProjectSettings.globalize_path(SETTINGS_PATH)
			var safe_to_replace := not FileAccess.file_exists(SETTINGS_PATH) or DirAccess.copy_absolute(target,target+".corrupt-"+Crypto.new().generate_random_bytes(8).hex_encode())==OK
			if not safe_to_replace or DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),target)!=OK:
				parsed={}
	if parsed.is_empty():
		if FileAccess.file_exists(SETTINGS_PATH) or FileAccess.file_exists(temp):
			# Corruption must not silently opt the owner back into automatic
			# downloads or installations.
			settings["auto_check"]=false
			settings["auto_download"]=false
			settings["auto_apply"]=false
			settings["component_auto_download"]=false
			settings["component_auto_apply"]=false
			_settings_storage_warning="Настройки обновлений повреждены. Автоматические действия отключены."
			_log(_settings_storage_warning)
		return
	for key in DEFAULT_SETTINGS.keys():
		if parsed.has(key): settings[key] = parsed[key]
	settings["check_interval_minutes"] = _normalized_interval_minutes(parsed)
	settings["check_interval_hours"] = ceili(float(settings["check_interval_minutes"]) / 60.0)

func _save_settings() -> bool:
	var temp := SETTINGS_PATH + ".tmp"
	var f := FileAccess.open(temp, FileAccess.WRITE)
	var ok := false
	if f != null:
		ok = f.store_string(JSON.stringify(settings, "  "))
		f.flush()
		ok = ok and f.get_error() == OK
		f.close()
	if ok:
		if FileAccess.file_exists(SETTINGS_PATH) and _read_update_settings(SETTINGS_PATH).is_empty():
			var target := ProjectSettings.globalize_path(SETTINGS_PATH)
			ok = DirAccess.copy_absolute(target,target+".corrupt-"+Crypto.new().generate_random_bytes(8).hex_encode())==OK
		if ok:
			ok = DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(SETTINGS_PATH))==OK
	if ok:
		_settings_storage_warning = ""
		settings_changed.emit(get_settings())
	return ok

func _fail(message: String, visible: bool) -> Dictionary:
	_log("ERROR " + message)
	update_attempt_failed.emit(message, not visible)
	if visible: update_error.emit(message)
	return {"ok": false, "error": message, "background": not visible}

func _log(message: String) -> void:
	_ensure_dirs()
	var f := FileAccess.open(LOG_PATH, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if f == null: return
	f.seek_end()
	f.store_line("[%s] %s" % [Time.get_datetime_string_from_system(), message])
	f.close()
