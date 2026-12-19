extends Node
## Test-only adapter; never autoload this or connect real URLs here.
const Intake = preload("res://update/windows_managed_feed_intake.gd")
const BlobCache = preload("res://update/windows_managed_blob_cache.gd")

signal update_offer_changed
signal sidebar_update_busy_changed(busy: bool)
signal fixture_ready(result: Dictionary)

var latest_info: Dictionary = {}
var authoritative_reply: Callable
var verify_fixture: Callable
var read_fixture_proof: Callable
var fake_part_transfer: Callable
var fixture_storage_guard: Callable
var fixture_stage: Callable
var _intake := Intake.new()
var _cache := BlobCache.new()
var _busy := false
var _epoch := 0
var _completed: Dictionary = {}

static func fixture_build() -> bool:
	return OS.has_feature("trenvoq_managed_bridge_fixture") or (OS.has_feature("editor") and DisplayServer.get_name() == "headless")

func _fail(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}

func _wired() -> bool:
	return fixture_build() and authoritative_reply.is_valid() and verify_fixture.is_valid() and read_fixture_proof.is_valid() and fake_part_transfer.is_valid() and fixture_storage_guard.is_valid()

func has_sidebar_update_offer() -> bool:
	return fixture_build() and not latest_info.is_empty()

func is_sidebar_update_busy() -> bool:
	return _busy

func discover() -> Dictionary:
	if not _wired() or _busy:
		return _fail("fixture_not_available_or_busy")
	return await _refresh()

func _clear_offer() -> void:
	latest_info.clear()
	update_offer_changed.emit()

func _refresh() -> Dictionary:
	_epoch += 1
	var epoch := _epoch
	var check := _intake.begin_authoritative_check("stable")
	var reply: Variant = await authoritative_reply.call()
	# The older discovery result may complete after a click selected a new one.
	# In that case it cannot even clear the newer badge or change its result.
	if epoch != _epoch:
		return _fail("superseded")
	if not reply is Dictionary or not reply.get("version") is String or not reply.get("raw") is PackedByteArray or not reply.get("signature") is PackedByteArray or not _intake.confirm_authoritative_latest(check, reply["version"]):
		_intake.fail_authoritative_check(check)
		_clear_offer()
		return _fail("invalid_latest_reply")
	var proof: Variant = read_fixture_proof.call()
	if not proof is Dictionary:
		_intake.fail_authoritative_check(check)
		_clear_offer()
		return _fail("invalid_fixture_proof")
	var intake := _intake.accept_authoritative_response(check, reply["raw"], reply["signature"], verify_fixture, proof)
	if not intake.get("ok", false):
		_clear_offer()
		return _fail(str(intake.get("reason", "latest_refused")))
	# The test consumes one proposal per target authorization; no native install.
	var version: String = intake["plan"]["latest"]
	if _completed.has(version):
		_intake.invalidate()
		_clear_offer()
		return _fail("fixture_target_already_consumed")
	latest_info = {"version": version}
	update_offer_changed.emit()
	return intake

func install_sidebar_update() -> Dictionary:
	if not _wired() or _busy or not has_sidebar_update_offer():
		return _fail("no_current_fixture_offer_or_busy")
	_busy = true
	sidebar_update_busy_changed.emit(true)
	var result := await _click_locked()
	_busy = false
	sidebar_update_busy_changed.emit(false)
	return result

func _click_locked() -> Dictionary:
	var fresh := await _refresh()
	if not fresh.get("ok", false):
		return fresh
	var lease: String = fresh["lease"]
	var chosen: Dictionary = fresh["plan"]
	var payload := await _cache.obtain(chosen, lease, _intake.is_current, fake_part_transfer, fixture_storage_guard)
	if not payload.get("ok", false):
		return _fail(str(payload.get("reason", "fixture_download_failed")))
	var disk: Variant = read_fixture_proof.call()
	if not disk is Dictionary:
		_intake.invalidate()
		_clear_offer()
		return _fail("invalid_fixture_proof")
	var ready := _intake.reauthorize_for_stage(lease, disk, verify_fixture)
	if not ready.get("ok", false):
		_clear_offer()
		return _fail(str(ready.get("reason", "fixture_stage_refused")))
	var cached := _cache.verified_for_stage(ready["plan"], lease, _intake.is_current, fixture_storage_guard)
	if not cached.get("ok", false):
		return _fail(str(cached.get("reason", "fixture_cache_refused")))
	if fixture_stage.is_valid():
		var accepted: Variant = fixture_stage.call(ready["latest"], ready["raw"], ready["signature"], ready["plan"].duplicate(true), cached["paths"].duplicate())
		if not accepted is bool or not accepted:
			_intake.invalidate()
			_clear_offer()
			return _fail("fixture_stage_callback_refused")
	_completed[chosen["latest"]] = true
	_intake.invalidate()
	_clear_offer()
	var result := {"ok": true, "fixture_only": true, "latest": ready["latest"],
		"manifest_sha256": ready["manifest_sha256"], "downloaded_hashes": cached["paths"].keys()}
	fixture_ready.emit(result.duplicate(true))
	return result
