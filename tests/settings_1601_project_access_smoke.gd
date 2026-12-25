extends SceneTree
class FixtureStore extends ProjectAccessStore:
	var target := "user://project_access_fixture.json"
	var deny := false
	func _store_path() -> String: return target
	func _persist_roots(records: Array) -> Error:
		if deny: return ERR_CANT_CREATE
		return super._persist_roots(records)
func _initialize() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	var a := ProjectSettings.globalize_path("user://fixture_a")
	var b := ProjectSettings.globalize_path("user://fixture_b")
	var inaccessible := ProjectSettings.globalize_path("user://fixture_missing")
	DirAccess.make_dir_recursive_absolute(a)
	DirAccess.make_dir_recursive_absolute(b)
	var contents := FileAccess.open(a.path_join("retained.txt"), FileAccess.WRITE)
	contents.store_string("fixture"); contents.close()
	var store := FixtureStore.new()
	var f := FileAccess.open(store.target, FileAccess.WRITE)
	f.store_string(JSON.stringify([a, inaccessible])); f.close()
	store._load()
	assert(store.all_roots() == [a])
	assert(store.add_root(b))
	assert(JSON.parse_string(FileAccess.get_file_as_string(store.target)) == [a,inaccessible,b])
	store.deny = true
	assert(not store.remove_root(a) and store.is_trusted_root(a))
	assert(FileAccess.file_exists(a.path_join("retained.txt")))
	assert(JSON.parse_string(FileAccess.get_file_as_string(store.target)) == [a,inaccessible,b])
	store.deny = false
	assert(store.remove_root(a) and not store.is_trusted_root(a))
	assert(JSON.parse_string(FileAccess.get_file_as_string(store.target)) == [inaccessible,b])
	store._load()
	assert(store.all_roots() == [b])
	assert(FileAccess.get_file_as_string(a.path_join("retained.txt")) == "fixture")
	f = FileAccess.open(store.target, FileAccess.WRITE)
	f.store_string("invalid"); f.close()
	assert(not store.add_root(a) and not store.remove_root(b) and store.is_trusted_root(b))
	assert(FileAccess.get_file_as_string(store.target) == "invalid")
	store.free()
	print("TRENVOQ_1601_PROJECT_ACCESS_PASS")
	quit(0)
