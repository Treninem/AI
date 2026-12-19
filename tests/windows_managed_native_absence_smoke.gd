extends SceneTree
const Manager = preload("res://update/update_manager.gd")
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")

class TestLegacyManager extends Manager:
	var events: Array[String] = []
	var last_result := {}
	func _ready() -> void:
		current_version = "1.5.0.4"
	func _component_profile() -> bool:
		# Exercise the legacy Windows flow in this disposable fixture.
		return true
	func _uses_windows_update_button() -> bool:
		return true
	func _perform_latest_check(_manual: bool) -> Dictionary:
		events.append("legacy_refresh")
		return {"ok": true, "available": true}
	func download_update(_manual := true, _allow_auto_apply := true) -> Dictionary:
		events.append("legacy_download")
		return {"ok": true}
	func apply_downloaded_update(_manual := true) -> Dictionary:
		events.append("legacy_apply")
		return {"ok": true, "applying": true}
	func install_sidebar_update() -> Dictionary:
		last_result = await super.install_sidebar_update()
		return last_result

class MainStub extends Control:
	func _set_status(_status: String, _temporary := false, _warning := false) -> void:
		pass

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var main := MainStub.new()
	root.add_child(main)
	var u := TestLegacyManager.new()
	root.add_child(u)
	if ClassDB.class_exists(Manager.MANAGED_NATIVE_CLASS) or Engine.has_singleton(Manager.MANAGED_NATIVE_CLASS) \
			or u._managed_claimed() or u._managed_native() != null:
		printerr("unexpected native capability in test export")
		quit(1)
		return
	u._set_selected_update({"version": "1.5.0.5", "windows_managed_identity": "a".repeat(64)})
	if u.has_sidebar_update_offer() or not u._authorize_managed_sidebar().is_empty():
		printerr("managed authorization available without native service")
		quit(1)
		return
	u._set_selected_update({"version": "1.5.0.5", "windows_component_key": "win-component-v1-" + "a".repeat(64)})
	var button := Layout._make_update_button(main, u, "DesktopSidebarUpdateButton", Vector2(36, 36))
	main.add_child(button)
	if not button.visible or button.disabled:
		printerr("legacy fixture offer not usable")
		quit(1)
		return
	button.pressed.emit()
	if not u.last_result.get("ok", false) or u.events != ["legacy_refresh", "legacy_download", "legacy_apply"]:
		printerr("legacy click did not preserve dispatch: ", u.events)
		quit(1)
		return
	print("WINDOWS_MANAGED_NATIVE_ABSENCE_SIDEBAR_OK legacy_refresh_download_apply=true managed_authorization=false")
	quit(0)
