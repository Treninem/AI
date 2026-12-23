extends SceneTree

class CaptureAI extends AIClient:
	var seen: Array = []
	func chat_cancellable(messages: Array, _temperature: float, _check: Callable) -> Dictionary:
		seen = _with_knowledge(messages)
		return {"ok":true,"content":"Fixture"}
	func chat(messages: Array, _temperature: float = 0.2) -> Dictionary:
		seen = _with_knowledge(messages)
		return {"ok":true,"content":"Fixture"}

func _initialize() -> void: call_deferred("_run")

func _system_evidence(messages: Array) -> String:
	var out: Array[String] = []
	for item in messages:
		if item is Dictionary and str(item.get("role","")) == "system":
			out.append(str(item.get("content","")))
	return "\n".join(out)

func _run() -> void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST") != "1":
		quit(2); return
	var updater := root.get_node("AuroraUpdate") as AuroraUpdateManager
	updater.set_auto_check(false); updater.set_auto_download(false); updater.set_auto_apply(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	var probe := CaptureAI.new()
	main.ai = probe
	root.add_child(main);current_scene = main
	for i in range(8): await process_frame
	var chats := main.get("chats") as ChatStore
	var input := main.get("input") as TextEdit
	var agent := main.get("agent") as AgentCore
	var memory := main.get("memory") as MemoryStore
	var inert := ToolRegistry.new()
	agent.tools = inert
	var a := chats.create_chat("Synthetic A")
	chats.add_message("user","Сведения о кварцевом журнале относятся только к этой беседе.")
	chats.add_message("assistant","Fixture")
	var transient := MemoryStore.CHAT_TRANSIENT_MEMORY_KINDS
	for i in range(transient.size()):
		memory.remember(transient[i],"Кварцевый журнал, код кварцевого журнала — TRANSIENT_%02d." % i,"synthetic_task",0.9,0.9)
	memory.remember("learned_skill","Код кварцевого журнала: подтвердить единицы измерения (TRANSFERABLE_SKILL).","confirmed_synthetic_skill",0.5,0.8)
	memory.learn("Код кварцевого журнала: общая справка OWNER_PERSISTENT.","owner_authorized_synthetic_fixture",0.6,0.8,"knowledge")
	memory.reindex_semantic()
	var q := "Какой код кварцевого журнала?"
	var all := memory.retrieve(q, 100, true, true)
	var both := memory.retrieve_for_ordinary_chat(q,2)
	var legacy_text := JSON.stringify(all)
	var ordinary_text := JSON.stringify(both)
	var legacy_kept := true
	for i in range(transient.size()):
		legacy_kept = legacy_kept and legacy_text.contains("TRANSIENT_%02d" % i)
	var ordinary_clean := not ordinary_text.contains("TRANSIENT_") and ordinary_text.contains("TRANSFERABLE_SKILL") and ordinary_text.contains("OWNER_PERSISTENT")
	var semantic := memory._semantic_search(memory.vectorizer.embed(q),2,true,true,transient)
	var lexical := memory._lexical_search(q,2,true,true,transient)
	var both_rankings_clean := not JSON.stringify(semantic).contains("TRANSIENT_") and not JSON.stringify(lexical).contains("TRANSIENT_") and semantic.size()==2 and lexical.size()==2
	print("RANK_COUNTS semantic=",semantic.size()," lexical=",lexical.size()," semantic_transient=",JSON.stringify(semantic).contains("TRANSIENT_")," lexical_transient=",JSON.stringify(lexical).contains("TRANSIENT_"))
	var before := JSON.stringify(chats.get_chat(a).get("messages",[])).sha256_text()
	var b := chats.create_chat("Synthetic B")
	chats.add_message("user","В этой беседе кварцевый журнал называется Парус.")
	chats.add_message("assistant","Fixture")
	main.call("_set_empty_chat_mode",false);main.call("_render_active_chat")
	input.text = q
	await main.call("_submit_current")
	var evidence := _system_evidence(probe.seen)
	var current_history := evidence.contains("Парус")
	var prompt_clean := not evidence.contains("TRANSIENT_") and evidence.contains("TRANSFERABLE_SKILL") and evidence.contains("OWNER_PERSISTENT")
	var same := before == JSON.stringify(chats.get_chat(a).get("messages",[])).sha256_text()
	var ok := legacy_kept and ordinary_clean and both_rankings_clean and current_history and prompt_clean and same and a!=b
	print("CHAT_TRANSIENT_SCOPE_SMOKE ", "PASS" if ok else "FAIL", " legacy_kept=",legacy_kept," ordinary_rank_clean=",ordinary_clean," semantic_lexical_clean=",both_rankings_clean," current_history=",current_history," prompt_clean=",prompt_clean," other_history_unchanged=",same)
	main.queue_free();await process_frame;inert.free()
	quit(0 if ok else 1)
