extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var store = load("res://scripts/knowledge_store.gd").new()
	var escaped_solidus := '{"text":"docs\\/api","source":"manual","kind":"knowledge"}'
	var decoded = JSON.parse_string(escaped_solidus)
	if not decoded is Dictionary or str(decoded.get("text", "")) != "docs/api":
		push_error("invalid escaped-solidus fixture")
		quit(1)
		return
	if store._raw_search_row_misses(escaped_solidus, "docs/api", PackedStringArray(["docs/api"])):
		push_error("raw prefilter dropped an escaped-solidus match")
		quit(1)
		return
	if not store._raw_search_row_misses('{"text":"unrelated"}', "docs/api", PackedStringArray(["docs/api"])):
		push_error("raw prefilter failed to skip an unrelated row")
		quit(1)
		return
	var root := ProjectSettings.globalize_path("user://knowledge")
	DirAccess.make_dir_recursive_absolute(root)
	if FileAccess.file_exists(KnowledgeStore.DB_PATH):
		push_error("run the fixture in a clean, isolated user profile")
		quit(1)
		return
	var fixture := FileAccess.open(KnowledgeStore.DB_PATH, FileAccess.WRITE)
	if fixture == null:
		push_error("cannot open isolated knowledge fixture")
		quit(1)
		return
	fixture.store_line(escaped_solidus)
	fixture.store_line('{"text":"\u041b\u0435\u0441","source":"unicode","kind":"fact"}')
	fixture.store_line('{"text":"ЛЕС","source":"unicode-literal","kind":"fact"}')
	fixture.store_line('{"text":"relevance only in source","source":"docs/api","kind":"fact"}')
	fixture.store_line('{"text":"unrelated","source":"noise","kind":"knowledge"}')
	fixture.close()
	var solidus: Array = store.search("DOCS/API", 2)
	var unicode: Array = store.search("лес", 2)
	var limited: Array = store.search("docs/api", 1)
	var absent: Array = store.search("notmatched", 1)
	if solidus.size() != 2 or solidus[0].get("source") != "manual" or solidus[1].get("source") != "docs/api" \
			or unicode.size() != 2 or limited.size() != 1 or limited[0].get("text") != "docs/api" \
			or not absent.is_empty():
		push_error("search prefilter changed ranking, provenance, escaping, or limits")
		quit(1)
		return
	print("AURORA_KNOWLEDGE_SEARCH_PREFILTER_OK")
	quit()
