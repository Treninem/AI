extends SceneTree
func _initialize()->void:call_deferred("_run")
func _run()->void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST")!="1":quit(2);return
	var ai:=AIClient.new();var candidate:=true
	var meta:Dictionary={"scope":"core_knowledge","kind":"fact"}
	var source:="synthetic_verified"
	var body:="Раксовир — условное обозначение учебного образца."
	ai.knowledge.import_text(body,source,meta)
	ai.knowledge.import_text("Раксовирный — название другого образца.","synthetic_prefix",meta)
	ai.knowledge.import_text("Понятие описывает свойства учебной схемы.","synthetic_generic",meta)
	ai.knowledge.import_text("Синий парус — условное название карточки.","synthetic_phrase",meta)
	ai.knowledge.import_text("Синий — цвет. Парус — часть судна.","synthetic_split",meta)
	var system:="[AURORA_DIRECT_CHAT] Ты TRENVOQ AI. Ответь кратко на языке пользователя. В этом ответе нет инструментов."
	var cases:Array=[
		["new_single","Что такое «Раксовир»?",true,source],
		["new_concept","Что означает понятие «Раксовир»?",true,source],
		["new_term","Что значит термин «Раксовир»?",true,source],
		["new_ascii",'Что такое "Раксовир"?',true,source],
		["new_multi","Что такое «Синий парус»?",true,"synthetic_phrase"],
		["new_spaces","  Что такое «Синий парус» ?  ",true,"synthetic_phrase"],
		["old_quoted","Что означает выражение «Раксовир»?",true,source],
		["old_qualified","Что означает выражение «Раксовир» в учебной схеме?",false,""],
		["new_qualified","Что такое «Раксовир» в биологии?",false,""],
		["compare","Что такое «Раксовир» и «Синий парус»?",false,""],
		["compound","Что такое «Раксовир»? Открой файл.",false,""],
		["web","Что такое «Раксовир»? Найди в интернете.",false,""],
		["web_literal","Что такое «https://example.invalid»?",false,""],
		["unclosed","Что такое «Раксовир?",false,""],
		["nested","Что такое «образец «Раксовир»»?",false,""],
		["unquoted","Что такое Раксовир?",false,""],
		["missing_exact","Что такое «Редкокамень»?",true,""],
		["work","Что такое «Раксовир»?",false,""]]
	var output:=FileAccess.open("user://ordinary_quote_fixture.jsonl",FileAccess.WRITE);var failures:=0
	for c in cases:
		var input: Array=[{"role":"system","content":"Work instructions." if c[0]=="work" else system},{"role":"user","content":c[1]}]
		var exact: String=ai.call("_ordinary_quoted_definition_phrase",c[1]) if candidate and c[0]!="work" else ""
		var assembled:=ai._with_knowledge(input);var ctx:=str(assembled[0].content) if assembled.size()>2 else ""
		var ok:=assembled.slice(assembled.size()-2)==input
		if candidate:
			ok=ok and (not exact.is_empty())==c[2]
			if not str(c[3]).is_empty():ok=ok and ctx.contains(c[3]) and not ctx.contains("synthetic_prefix") and not ctx.contains("synthetic_split") and not ctx.contains("synthetic_generic")
		if not ok:failures+=1
		output.store_line(JSON.stringify({"id":c[0],"payload":assembled,"protected_input":assembled.slice(assembled.size()-2)==input,"recognized":exact,"context":ctx,"ok":ok}))
	output.close();ai.free();print("QUOTE_FIXTURE ","PASS" if failures==0 else "FAIL"," cases=",cases.size()," failures=",failures);quit(0 if failures==0 else 1)
