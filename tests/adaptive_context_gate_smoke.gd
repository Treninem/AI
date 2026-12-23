extends SceneTree
const Adaptive = preload("res://scripts/adaptive_chat_context.gd")
const Budget = preload("res://scripts/local_prompt_context_budget.gd")

class ProbeRuntime extends DesktopLocalRuntime:
	var calls: Array[String] = []
	var generated := 0
	var count := 1600
	var failed := false
	var owned := true
	var captured: Dictionary = {}
	func ensure_server(_p: String) -> Dictionary: return {"ok":true}
	func _owned_process_matches() -> bool: return owned
	func stop(_force := false) -> void: pass # Mock never owns a real process.
	func _request_json_bounded(path: String, _method: HTTPClient.Method, payload: Dictionary, _timeout: float, limit: int) -> Dictionary:
		calls.append(path)
		if failed or limit!=1024*1024: return {"ok":false}
		if path=="/apply-template":
			if not payload.get("add_generation_prompt",false): return {"ok":false}
			return {"ok":true,"data":{"prompt":"fixture template"}}
		if path=="/tokenize":
			if not payload.get("parse_special",false) or payload.get("add_special",true): return {"ok":false}
			var tokens: Array = [];tokens.resize(count);tokens.fill(1)
			return {"ok":true,"data":{"tokens":tokens}}
		return {"ok":false}
	func _request_progress_json(payload: Dictionary, _stall: float, _total: float, _bytes: int, _port: int = 8766, _stop: Callable = Callable()) -> Dictionary:
		generated += 1
		captured = payload.duplicate(true)
		return {"ok":true,"data":{"choices":[{"message":{"content":"fixture"}}]}}

class ProbeCore extends AuroraCoreRuntime:
	var calls := 0
	func _chat_local(_messages: Array, _temperature: float, _stop_check: Callable = Callable()) -> Dictionary:
		calls += 1
		return {"ok":true,"content":"fixture"}

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var probe := ProbeRuntime.new();root.add_child(probe)
	var core := ProbeCore.new();root.add_child(core)
	var path := ProjectSettings.globalize_path("user://adaptive_context_fixture.gguf")
	var file := FileAccess.open(path,FileAccess.WRITE);file.store_string("fixture");file.close()
	var system := "[AURORA_DIRECT_CHAT] Ты TRENVOQ AI. Ответь кратко на языке пользователя. В этом ответе нет инструментов."
	var long: Array = [{"role":"system","content":system},{"role":"user","content":"Проверка длинного русского сообщения. "+ "точная цитата ".repeat(180)}]
	var snapshot := long.duplicate(true)
	var short := [{"role":"system","content":system},{"role":"user","content":"Короткий вопрос"}]
	var ok: bool = not Budget.fits(long) and Adaptive.can_defer(long)
	var result := await probe.chat(path,short,{})
	ok = ok and result.ok and probe.generated==1 and probe.calls.is_empty()
	result = await probe.chat(path,long,{})
	ok = ok and result.ok and result.context_admission.input_tokens==1600 and probe.generated==2 and probe.calls==["/apply-template","/tokenize"] and probe.captured.messages==snapshot and long==snapshot and probe.captured.max_tokens==OwnerResourcePolicy.value("terse_max_tokens")
	probe.calls.clear();probe.count=4000
	result = await probe.chat(path,long,{})
	ok = ok and not result.ok and result.failure_scope=="request_context_budget" and probe.generated==2 and probe.calls.size()==2
	probe.calls.clear();probe.failed=true
	result = await probe.chat(path,long,{})
	ok = ok and not result.ok and result.failure_scope=="request_context_budget" and probe.generated==2 and probe.calls.size()==1
	probe.failed=false;probe.count=0;probe.calls.clear()
	result = await probe.chat(path,long,{})
	ok = ok and not result.ok and result.failure_scope=="request_context_budget" and probe.generated==2 and probe.calls.size()==2
	probe.owned=false;probe.calls.clear()
	result = await probe.chat(path,long,{})
	ok = ok and not result.ok and result.failure_scope=="request_context_budget" and probe.generated==2 and probe.calls.is_empty()
	probe.owned=true;probe.count=2000;probe.calls.clear()
	result = await probe.chat(path,long,{"max_tokens":-1})
	ok = ok and result.ok and probe.captured.max_tokens==4096-64-2000 and probe.generated==3
	var work := long.duplicate(true);work[0].content="[AURORA_DIRECT_CHAT] Ты TRENVOQ AI. Ответь кратко на языке пользователя."
	var spoof := [{"role":"user","content":system+" "+str(long[1].content)}]
	result = await core.chat_local_only(work)
	ok = ok and not result.ok and core.calls==0
	result = await core.chat_local_only(spoof)
	ok = ok and not result.ok and core.calls==0
	result = await core.chat_local_only(long)
	ok = ok and result.ok and core.calls==1
	# Physical context reserve and pure bounded packing; no actual model.
	var req := [{"role":"system","content":"mandatory rules"},{"role":"user","content":"exact task \"цитата\""}]
	var optional: Array = [{"role":"system","content":"Recent exact chat record A"},{"role":"system","content":"Exact source excerpt B"},{"role":"system","content":"Optional record C"},{"role":"system","content":"Optional record D"}]
	var count_calls := {"n":0}
	var counter := func(m: Array):
		count_calls.n+=1
		return 1000+(m.size()-2)*900
	var packed := Adaptive.pack_complete_records(req,optional,counter,768)
	ok = ok and packed.ok and packed.count_calls<=3 and count_calls.n==packed.count_calls and packed.selected_optional==2 and packed.omitted_optional==2 and not packed.notice.is_empty() and packed.messages[0]==req[0] and packed.messages.back()==req.back() and packed.messages[1]==optional[0] and packed.messages[2]==optional[1]
	var too_large := Adaptive.pack_complete_records(req,optional,func(_m:Array):return 4000,768)
	ok = ok and not too_large.ok and too_large.count_calls<=3 and too_large.messages==req
	DirAccess.remove_absolute(path)
	probe.queue_free();core.queue_free();await process_frame
	print("ADAPTIVE_CONTEXT_GATE_SMOKE ","PASS" if ok else "FAIL"," model_mock_calls=3 count_calls_bounded=true work_unchanged=true")
	quit(0 if ok else 1)
