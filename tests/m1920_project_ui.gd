extends SceneTree
class FixtureIndex extends ProjectIndexClient:
	signal index_reply(data: Dictionary)
	signal clear_reply(data: Dictionary)
	signal status_reply(data: Dictionary)
	var index_calls := 0
	var clear_calls := 0
	var status_calls := 0
	func _ready() -> void: pass
	func index_project(_root: String, _max_files := 30000, _force := false) -> Dictionary:
		index_calls += 1
		return await index_reply
	func clear(_root := "") -> Dictionary:
		clear_calls += 1
		return await clear_reply
	func status(_root := "") -> Dictionary:
		status_calls += 1
		return await status_reply
class FixtureSettings extends AuroraSettingsOverlay:
	func _project_index_supported() -> bool: return true
var total := 0
var failed := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	total += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failed += 1
func settle() -> void:
	for i in range(3): await process_frame
func run() -> void:
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var old := main.get_node("SettingsOverlay")
	main.remove_child(old)
	old.free()
	var settings := FixtureSettings.new()
	settings.name="SettingsOverlay"
	main.add_child(settings)
	var bridge := main.get_node("ProjectIndexTools") as ProjectIndexToolBridge
	bridge.index.free()
	var fake := FixtureIndex.new()
	bridge.index=fake
	root.add_child(main)
	await settle()
	var a := ProjectSettings.globalize_path("user://fixture_a")
	var b := ProjectSettings.globalize_path("user://fixture_b")
	DirAccess.make_dir_recursive_absolute(a)
	DirAccess.make_dir_recursive_absolute(b)
	check(bridge.access.add_root(a) and bridge.access.add_root(b),"isolated roots added")
	settings.show_settings("files")
	await settle()
	if settings.project_select.item_count==0: quit(90);return
	settings.project_select.select(0)
	settings._refresh_index_status()
	await settle()
	var before := fake.status_calls
	settings._project_reindex.pressed.emit()
	await settle()
	check(fake.index_calls==1,"one index request")
	check(settings._project_reindex.disabled and settings._project_remove.disabled and settings._project_clear.disabled,"mutation actions disabled")
	check(settings.project_select.disabled,"selection locked during mutation")
	settings._project_reindex.pressed.emit()
	settings._clear_project_index(a)
	settings._refresh_index_status()
	await settle()
	check(fake.index_calls==1 and fake.clear_calls==0 and fake.status_calls==before,"duplicate and competing actions refused")
	fake.status_reply.emit({"ok":true,"files":99})
	await settle()
	check(settings.project_status.text.contains("Индексирую"),"old status cannot overwrite progress")
	fake.index_reply.emit({"ok":true,"total_files":3,"updated_files":1,"elapsed_ms":50,"partial":true,"failed_files":1})
	fake.clear_reply.emit({"ok":true})
	await settle()
	check(settings.project_status.text.contains("частич") or settings.project_status.text.contains("не полностью"),"partial index not ready")
	check(not settings._project_reindex.disabled and not settings._project_remove.disabled and not settings._project_clear.disabled and not settings.project_select.disabled,"controls restored after complete")
	settings._clear_project_index(a)
	await settle()
	check(fake.clear_calls==1,"one explicit clear")
	settings._remove_selected_project(a)
	await settle()
	check(bridge.access.is_trusted_root(a),"revoke not admitted while clearing")
	fake.clear_reply.emit({"ok":"true"})
	await settle()
	check(not settings.project_status.text.contains("Индекс очищен"),"malformed clear result not success")
	check(not settings._project_reindex.disabled,"controls restored on failure")
	main.queue_free()
	await settle()
	print("RESULT %d/%d" % [total-failed,total])
	quit(0 if failed==0 else 1)
