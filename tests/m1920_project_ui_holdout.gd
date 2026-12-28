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
	var c := ProjectSettings.globalize_path("user://fixture_c")
	DirAccess.make_dir_recursive_absolute(c)
	settings._project_reindex.pressed.emit()
	await settle()
	check(settings._project_add.disabled,"add button locked")
	var old_count := settings.project_select.item_count
	settings._refresh_project_list()
	settings._on_project_selected(c)
	await settle()
	check(settings.project_select.item_count==old_count and not bridge.access.is_trusted_root(c),"refresh and delayed picker blocked")
	fake.index_reply.emit({"ok":true,"partial":false,"total_files":3})
	await settle()
	check(settings.project_status.text=="Индекс готов: 3 файлов.","complete result accurate")
	check(not settings._project_add.disabled,"add restored")
	for bogus in [null,"4",-1,1.2,1.0e40]:
		settings._project_reindex.pressed.emit()
		await settle()
		fake.index_reply.emit({"ok":true,"partial":false,"total_files":bogus})
		await settle()
		check(settings.project_status.text.contains("Не удалось подтвердить"),"invalid count refused")
	settings._clear_project_index(a)
	await settle()
	check(settings.project_status.text.contains("Очищаю"),"clear progress visible")
	fake.clear_reply.emit({"ok":true})
	await settle()
	check(settings.project_status.text.contains("Индекс очищен"),"clear success rendered")
	settings._refresh_index_status()
	await settle()
	fake.status_reply.emit({"ok":true,"files":"99"})
	await settle()
	check(settings.project_status.text.contains("Не удалось"),"malformed status refused")
	main.queue_free()
	await settle()
	print("RESULT %d/%d" % [total-failed,total])
	quit(0 if failed==0 else 1)
