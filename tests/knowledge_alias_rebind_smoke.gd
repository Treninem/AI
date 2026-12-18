extends SceneTree

const OLD := "user://original-cobalt.jsonl"
const ALIAS := "user://copy-cobalt.jsonl"
const TARGET := "user://original-turquoise.jsonl"
const OLD_FACT := "fixturecobaltfirst4512"
const TARGET_FACT := "fixtureturquoisesecond1967"

func _initialize() -> void:
	call_deferred("_run")

func _write(path: String, fact: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_line(JSON.stringify({"kind":"fact","content":fact}))
	file.close()

func _run() -> void:
	if FileAccess.file_exists(KnowledgeStore.DB_PATH):
		printerr("TEST_REQUIRES_FRESH_PROFILE")
		quit(99)
		return
	var ai := AIClient.new()
	var registry := KnowledgeSourceRegistry.new()
	_write(OLD, OLD_FACT)
	_write(ALIAS, OLD_FACT)
	_write(TARGET, TARGET_FACT)
	var a := ai.learn_from_file(OLD)
	var b := ai.learn_from_file(ALIAS)
	var c := ai.learn_from_file(TARGET)
	var before := ai.knowledge_stats()
	var db_hash := FileAccess.get_sha256(KnowledgeStore.DB_PATH)
	var structured_hash := FileAccess.get_sha256(KnowledgeStore.STRUCTURED_PATH)
	_write(ALIAS, TARGET_FACT)
	var result := ai.learn_from_file(ALIAS)
	var after := ai.knowledge_stats()
	var t_hits := ai.search_knowledge(TARGET_FACT)
	var registry_a := registry.record_for_source(OLD)
	var registry_b := registry.record_for_source(ALIAS)
	var moved := bool(b.get("duplicate", false)) and bool(result.get("duplicate", false))
	moved = moved and bool(result.get("skipped", false)) and str(registry_b.get("source")) == TARGET
	moved = moved and not (ALIAS in registry_a.get("aliases", []))
	moved = moved and db_hash == FileAccess.get_sha256(KnowledgeStore.DB_PATH)
	moved = moved and structured_hash == FileAccess.get_sha256(KnowledgeStore.STRUCTURED_PATH)
	var repeat_result := ai.learn_from_file(ALIAS)
	var removed := ai.remove_knowledge_source(ALIAS)
	var after_remove_hits := ai.search_knowledge(TARGET_FACT)
	var old_hits := ai.search_knowledge(OLD_FACT)
	var ok := bool(a.get("ok",false)) and bool(c.get("ok",false)) and moved
	ok = ok and bool(repeat_result.get("skipped",false)) and bool(removed.get("alias_only",false))
	ok = ok and int(before.get("chunks",0)) == 2 and int(after.get("chunks",0)) == 2
	ok = ok and t_hits.size() == 1 and after_remove_hits.size() == 1 and old_hits.size() == 1
	print("ALIAS_REBIND_RESULT ", JSON.stringify({"ok":ok,"before":before.get("chunks"),
		"after":after.get("chunks"),"target_hits":t_hits.size(),"after_alias_removal_hits":after_remove_hits.size(),
		"old_hits":old_hits.size(),"duplicate":result.get("duplicate",false),
		"transaction":result.get("transaction"),"alias_target":registry_b.get("source"),
		"searchable_full_payload_kept":after_remove_hits.size()==1 and after_remove_hits[0].get("source")==TARGET}))
	ai.core_runtime.free()
	ai.free()
	quit(0 if ok else 1)
