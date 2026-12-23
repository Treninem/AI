extends SceneTree

# Synthetic profile only, no inference or runtime start. Keep V5 explicit
# statistics semantics exactly, test the cheap identity path independently.
class TrackingManager extends KnowledgeManager:
	var stats_calls := 0
	func stats() -> Dictionary:
		stats_calls += 1
		return super.stats()

class TrackingAI extends AIClient:
	var full_calls := 0
	var cheap_calls := 0
	var fixture_calls := 0
	var manager := TrackingManager.new()
	func _init() -> void:
		knowledge_manager = manager
	func runtime_info(include_knowledge := true) -> Dictionary:
		if include_knowledge: full_calls += 1
		else: cheap_calls += 1
		return super.runtime_info(include_knowledge)
	func warmup() -> Dictionary:
		return {"ok":false,"error":"Synthetic test: no model startup"}
	func is_available() -> bool:
		return false
	func chat_cancellable(_messages: Array, _temperature: float, _check: Callable) -> Dictionary:
		fixture_calls += 1
		core_runtime._last_model_path = "user://synthetic-metadata.gguf"
		return {"ok":true,"content":"Fixture response"}
	func chat(_messages: Array, _temperature: float = 0.2) -> Dictionary:
		fixture_calls += 1
		core_runtime._last_model_path = "user://synthetic-metadata.gguf"
		return {"ok":true,"content":"Fixture response"}

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST")!="1":
		quit(2)
		return
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false);updater.set_auto_download(false);updater.set_auto_apply(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	var ai := TrackingAI.new()
	main.ai=ai
	root.add_child(main)
	current_scene=main
	await create_timer(0.7).timeout
	var ok: bool = ai.full_calls==0 and ai.cheap_calls>=1 and ai.manager.stats_calls==0 and ai.fixture_calls==0
	var before_settings := ai.cheap_calls
	var settings := main.get_node("SettingsOverlay")
	await settings.call("_sync_core_status")
	ok=ok and ai.full_calls==0 and ai.cheap_calls==before_settings+1 and ai.manager.stats_calls==0 and not settings.core_status.text.is_empty()
	# Seed and read only synthetic knowledge. Explicit V5 API remains full.
	ok=ok and bool(ai.import_knowledge_text("Synthetic material.","synthetic_direct").get("ok",false))
	var before := ai.manager.stats_calls
	var direct := ai.knowledge_stats()
	var full := ai.runtime_info()
	ok=ok and ai.manager.stats_calls==before+2 and direct.get("chunks",-1)==1 and full.has("knowledge") and full.knowledge==direct
	before=ai.manager.stats_calls
	var cheap := ai.runtime_info(false)
	ok=ok and ai.manager.stats_calls==before and not cheap.has("knowledge") and cheap.get("knowledge_stats_status")=="not_requested"
	ok=ok and not full.has("knowledge_stats_status")
	for key in ["runtime","model_path","last_model_path","platform","model_installed"]:
		ok=ok and full.get(key)==cheap.get(key)
	ai.full_calls=0
	ai.cheap_calls=0
	ai.manager.stats_calls=0
	var chats := main.get("chats") as ChatStore
	var id := chats.create_chat("Synthetic")
	main.call("_set_empty_chat_mode",false)
	main.call("_render_active_chat")
	main.input.text="Расскажи о синтетическом примере."
	await main.call("_submit_current")
	var messages: Array = chats.get_chat(id).get("messages",[])
	var answer: Dictionary = messages[-1] if messages.size()==2 else {}
	ok=ok and ai.full_calls==0 and ai.cheap_calls>=1 and ai.manager.stats_calls==0 and ai.fixture_calls==1 and answer.get("content","")=="Fixture response" and answer.metadata.runtime=="AuroraFox Core" and answer.metadata.active_model=="synthetic-metadata.gguf"
	print("V5_METADATA_HOTPATH_SMOKE ","PASS" if ok else "FAIL"," model_inference=false stats_calls_after_response=",ai.manager.stats_calls," cheap_calls=",ai.cheap_calls," fixture_calls=",ai.fixture_calls)
	main.queue_free()
	await process_frame
	quit(0 if ok else 1)
