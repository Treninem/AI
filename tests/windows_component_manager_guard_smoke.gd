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
	if res.get("download_allowed") != false or manager.has_sidebar_update_offer() or manager._windows_auto_apply_pending or manager.legacy_download_calls != 0:
		_fail("legacy manifest selected a full download in component profile", manager)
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
	manager.free()
	print("WINDOWS_COMPONENT_MANAGER_GUARD_OK")
	quit(0)

func _fail(label: String, manager: Node) -> void:
	printerr("WINDOWS_COMPONENT_MANAGER_GUARD_FAIL ", label)
	manager.free()
	quit(1)
