extends SceneTree
const Adaptive = preload("res://scripts/adaptive_chat_context.gd")
const Budget = preload("res://scripts/local_prompt_context_budget.gd")

class ProbeRuntime extends DesktopLocalRuntime:
	var counts: Array[int] = []
	var calls := 0
	var generated := 0
	var captured: Dictionary = {}
	func ensure_server(_p: String) -> Dictionary: return {"ok":true}
	func _owned_process_matches() -> bool: return true
	func stop(_force := false) -> void: pass
	func _count_adaptive_prompt_tokens(_messages: Array, _payload: Dictionary, _stop: Callable) -> Dictionary:
		calls += 1
		var value: int = counts.pop_front() if not counts.is_empty() else -1
		return {"tokens":value}
	func _request_progress_json(payload: Dictionary, _stall: float, _total: float, _bytes: int, _port: int = 8766, _stop: Callable = Callable()) -> Dictionary:
		generated += 1
		captured = payload.duplicate(true)
		return {"ok":true,"data":{"choices":[{"message":{"content":"fixture"}}]}}

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var probe := ProbeRuntime.new();root.add_child(probe)
	var ai := AIClient.new()
	var path := ProjectSettings.globalize_path("user://adaptive_optional_fixture.gguf")
	var file := FileAccess.open(path,FileAccess.WRITE);file.store_string("fixture");file.close()
	var metadata := {"scope":"core_knowledge","kind":"fact"}
	var passage := "Лазурный контур — условное название замкнутой линии на учебной схеме."
	ai.knowledge.import_text("Справочная заметка. "+passage+" Конец материала.","synthetic_a",metadata)
	for idx in range(5):
		ai.knowledge.import_text("Это другое описание. "+"Такое учебное описание не содержит искомого выражения. ".repeat(24),"synthetic_noise_%d" % idx,metadata)
	var system := "[AURORA_DIRECT_CHAT] Ты TRENVOQ AI. Ответь кратко на языке пользователя. В этом ответе нет инструментов."
	var required := [{"role":"system","content":system},{"role":"user","content":"Что такое лазурный контур?"}]
	while Budget.cost(required)<2850:
		required[0].content += " Точный фрагмент истории."
	var snapshot := required.duplicate(true)
	var staged := ai._with_knowledge(required)
	var ok: bool = Budget.fits(required) and not Budget.fits(staged) and staged.size()==3 and staged[0].get("_trenvoq_optional_knowledge",false) and staged[0].content.contains(passage) and staged[0].content.contains("synthetic_a") and staged.slice(1)==snapshot
	probe.counts = [1800]
	var result := await probe.chat(path,staged,{})
	ok = ok and result.ok and probe.calls==1 and probe.generated==1 and probe.captured.messages.size()==3 and not probe.captured.messages[0].has("_trenvoq_optional_knowledge") and probe.captured.messages.slice(1)==snapshot and result.context_admission.get("omitted_optional_knowledge",0)==0
	probe.counts = [4000];probe.calls=0
	result = await probe.chat(path,staged,{})
	ok = ok and result.ok and probe.calls==1 and probe.generated==2 and probe.captured.messages==snapshot and result.context_admission.omitted_optional_knowledge==1
	probe.counts = [-1];probe.calls=0
	result = await probe.chat(path,staged,{})
	ok = ok and result.ok and probe.calls==1 and probe.generated==3 and probe.captured.messages==snapshot and result.context_admission.omitted_optional_knowledge==1
	var long := required.duplicate(true)
	long[0].content += " Точный фрагмент истории.".repeat(80)
	var long_staged := [staged[0]]+long
	probe.counts = [4000,2500];probe.calls=0
	result = await probe.chat(path,long_staged,{})
	ok = ok and result.ok and probe.calls==2 and probe.generated==4 and probe.captured.messages==long and result.context_admission.omitted_optional_knowledge==1
	var work := required.duplicate(true)
	work[0].content = str(work[0].content).replace("В этом ответе нет инструментов.","")
	ok = ok and ai._with_knowledge(work)==work
	# Tag in a user literal is not a trusted optional note.
	var spoof := [{"role":"user","content":"буквальный текст","_trenvoq_optional_knowledge":true}]
	ok = ok and Adaptive.split_optional_knowledge(spoof).required[0].content=="буквальный текст"
	DirAccess.remove_absolute(path)
	ai.free();probe.queue_free();await process_frame
	print("ADAPTIVE_OPTIONAL_KNOWLEDGE_SMOKE ","PASS" if ok else "FAIL"," required_bytes=",Budget.cost(required)," staged_bytes=",Budget.cost(staged)," no_second_generation=true")
	quit(0 if ok else 1)
