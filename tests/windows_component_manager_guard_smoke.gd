extends SceneTree

class CandidateManager extends "res://update/update_manager.gd":
	var legacy_apply_calls := 0
	var legacy_download_calls := 0
	func _component_profile() -> bool:
		return true
	func _apply_windows_update(_manual := true) -> Dictionary:
		legacy_apply_calls += 1
		return {"ok": false}
	func _download_legacy_asset(_url: String, _size: int, _path: String) -> Dictionary:
		legacy_download_calls += 1
		return {"ok": false}

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var manager := CandidateManager.new()
	manager.current_version = "1.5.0.4"
	manager._windows_auto_apply_pending = true
	var legacy := {"version": "1.5.0.5", "assets": {"windows": {"url": "https://example.org/full.zip", "sha256": "a".repeat(64)}}}
	var res := await manager._check_verified_windows_component(legacy, false)
	# A newer signed manifest without a qualified component recipe is a
	# fixed manual GitHub link, not authorization to download/apply a ZIP.
	if res.get("download_allowed") != false or not manager.has_sidebar_update_offer() or manager.latest_info.get("manual_windows_release") != true or res.get("release_page") != "https://github.com/Treninem/AI/releases/tag/v1.5.0.5" or manager._windows_auto_apply_pending or manager.legacy_download_calls != 0:
		_fail("legacy manifest did not remain a manual-only offer", manager)
		return
	var denied_download := await manager.download_update(false)
	var denied_apply := manager.apply_downloaded_update(false)
	if denied_download.get("ok", true) or denied_apply.get("ok", true) or manager.legacy_download_calls or manager.legacy_apply_calls or manager.mutation_update_has_priority():
		_fail("manual-only offer incorrectly authorized a transfer or apply", manager)
		return
	var asset := {"url": "https://example.org/overlay.zip", "sha256": "b".repeat(64), "size": 6}
	var key := "win-component-v1-" + "c".repeat(64)
	manager._set_selected_update({"version": "1.5.0.5", "selected_asset": asset, "windows_component_key": key})
	if not manager.has_sidebar_update_offer():
		_fail("candidate not accepted into scoped fixture", manager)
		return
	manager._arm_windows_auto_apply()
	var no_parts := await manager.download_update(false)
	var apply := manager.apply_downloaded_update(false)
	if no_parts.get("ok", true) or apply.get("ok", true) or manager.legacy_download_calls or manager.legacy_apply_calls or manager._windows_auto_apply_pending:
		_fail("overlay offered to a full-package path", manager)
		return
	if manager._valid_component_cache_key("win-component-v1-../outside") or manager._valid_component_cache_key("win-component-v1-" + "C".repeat(64)):
		_fail("untrusted cache key accepted", manager)
		return
	var bytes := "verified component payload".to_utf8_buffer()
	var digest := "verified component payload".sha256_text()
	var p1 := "AuroraFox-components.zip.chunk-000"
	var allowed_url := "https://github.com/Treninem/AI/releases/download/v1.5.0.5/" + p1
	var parts := [{"name": p1, "url": allowed_url, "sha256": digest, "size": bytes.size()}]
	var part_dir := ProjectSettings.globalize_path(manager.COMPONENT_DIR.path_join(key).path_join("parts"))
	DirAccess.make_dir_recursive_absolute(part_dir)
	var cached := FileAccess.open(part_dir.path_join(p1), FileAccess.WRITE)
	if cached == null:
		_fail("could not initialize signed chunk fixture", manager)
		return
	cached.store_buffer(bytes)
	cached.close()
	asset = {"url": allowed_url, "sha256": digest, "size": bytes.size(), "parts": parts}
	manager._set_selected_update({"version": "1.5.0.5", "selected_asset": asset, "windows_component_key": key})
	var completed := await manager.download_update(false)
	if not completed.get("ok", false) or not completed.get("verified", false) or completed.get("resumed_parts", 0) != 1 or FileAccess.get_file_as_bytes(completed.get("path", "")) != bytes or manager.legacy_download_calls or manager._windows_auto_apply_pending:
		_fail("component scoped cache was not verified and assembled", manager)
		return
	manager.free()
	print("WINDOWS_COMPONENT_MANAGER_GUARD_OK cached_parts=1 legacy_downloads=0")
	quit(0)

func _fail(label: String, manager: Node) -> void:
	printerr("WINDOWS_COMPONENT_MANAGER_GUARD_FAIL ", label)
	manager.free()
	quit(1)
