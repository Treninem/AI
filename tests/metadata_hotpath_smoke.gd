extends SceneTree

class TrackingAI extends AIClient:
	var full_calls := 0
	var cheap_calls := 0
	func runtime_info(include_knowledge := true) -> Dictionary:
		if include_knowledge: full_calls += 1
		else: cheap_calls += 1
		return super.runtime_info(include_knowledge)
	func chat_cancellable(_messages: Array, _temperature: float, _check: Callable) -> Dictionary:
		core_runtime._last_model_path = "user://synthetic-metadata.gguf"
		return {"ok":true,"content":"Fixture response"}
	func chat(_messages: Array, _temperature: float = 0.2) -> Dictionary:
		core_runtime._last_model_path = "user://synthetic-metadata.gguf"
		return {"ok":true,"content":"Fixture response"}

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST")!="1":quit(2);return
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false);updater.set_auto_download(false);updater.set_auto_apply(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free();var ai := TrackingAI.new();main.ai=ai
	root.add_child(main);current_scene=main
	await create_timer(0.7).timeout
	var ok: bool = ai.full_calls==0 and ai.cheap_calls>=1
	var before_settings := ai.cheap_calls
	var settings := main.get_node("SettingsOverlay")
	await settings.call("_sync_core_status")
	ok=ok and ai.full_calls==0 and ai.cheap_calls==before_settings+1 and not settings.core_status.text.is_empty()
	# Exact managed writes and remove: explicit stats always read fresh counts.
	var empty := ai.knowledge_stats()
	ok=ok and empty.knowledge_stats_status=="fresh" and empty.chunks==0 and empty.structured_records==0
	ok=ok and bool(ai.import_knowledge_text("Synthetic material.","synthetic_direct").get("ok",false))
	var after := ai.knowledge_stats()
	ok=ok and after.knowledge_stats_status=="fresh" and after.chunks==1
	var f := FileAccess.open("user://synthetic_record.jsonl",FileAccess.WRITE)
	f.store_line(JSON.stringify({"fact":"Synthetic structured material."}));f.close()
	ok=ok and bool(ai.learn_from_file("user://synthetic_record.jsonl").get("ok",false))
	var both := ai.knowledge_stats()
	ok=ok and both.knowledge_stats_status=="fresh" and both.chunks>=2 and both.structured_records==1
	ok=ok and bool(ai.remove_knowledge_source("user://synthetic_record.jsonl").get("ok",false))
	var removed := ai.knowledge_stats()
	ok=ok and removed.knowledge_stats_status=="fresh" and removed.chunks==1 and removed.structured_records==0
	var full := ai.runtime_info()
	var cheap := ai.runtime_info(false)
	for key in ["runtime","model_path","last_model_path","platform","model_installed"]:
		ok=ok and full.get(key)==cheap.get(key)
	ok=ok and full.has("knowledge") and not cheap.has("knowledge") and cheap.knowledge_stats_status=="not_requested"
	# Ordinary actual composer (mock inference only) commits expected identity
	# metadata without calling full statistics.
	ai.full_calls=0;ai.cheap_calls=0
	var chats := main.get("chats") as ChatStore
	var id := chats.create_chat("Synthetic")
	main.call("_set_empty_chat_mode",false);main.call("_render_active_chat")
	main.input.text="Расскажи о синтетическом примере."
	await main.call("_submit_current")
	var messages: Array = chats.get_chat(id).get("messages",[])
	var answer: Dictionary = messages[-1] if messages.size()==2 else {}
	ok=ok and ai.full_calls==0 and ai.cheap_calls>=1 and answer.get("content","")=="Fixture response" and answer.metadata.runtime=="AuroraFox Core" and answer.metadata.active_model=="synthetic-metadata.gguf"
	# Corrupt only synthetic source registry and ensure explicit metrics
	# don't display fabricated zeros; knowledge overlay shows unavailable.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://knowledge"))
	var bad := FileAccess.open(KnowledgeSourceRegistry.REGISTRY_PATH,FileAccess.WRITE)
	bad.store_string("{bad synthetic fixture");bad.close()
	var unavailable := ai.knowledge_stats()
	ok=ok and unavailable.knowledge_stats_status=="unavailable" and unavailable.chunks==-1 and unavailable.source_aliases==-1
	var overlay := main.get_node("KnowledgeBase") as KnowledgeBaseOverlay
	overlay.call("_refresh")
	ok=ok and overlay.stats_label.text.contains("Не удалось обновить точные сведения") and not overlay.stats_label.text.contains("Источников: 0")
	# Restore synthetic registry then create an unreadable canonical path
	# (directory collision) in this disposable profile only.
	var empty_registry := FileAccess.open(KnowledgeSourceRegistry.REGISTRY_PATH,FileAccess.WRITE)
	empty_registry.store_string(JSON.stringify({"version":1,"sources":[]}));empty_registry.close()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(KnowledgeStore.STRUCTURED_PATH))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(KnowledgeStore.STRUCTURED_PATH))
	var bad_db := ai.knowledge_stats()
	ok=ok and bad_db.knowledge_stats_status=="unavailable" and bad_db.structured_records==-1 and bad_db.registry.get("status","")=="unavailable"
	print("METADATA_HOTPATH_SMOKE ","PASS" if ok else "FAIL"," full_calls_after_response=",ai.full_calls," cheap_calls=",ai.cheap_calls," unavailable_visible=",overlay.stats_label.text.contains("Не удалось обновить"))
	main.queue_free();await process_frame;quit(0 if ok else 1)
