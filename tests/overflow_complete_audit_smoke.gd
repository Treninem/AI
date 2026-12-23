extends SceneTree
const Selector=preload("res://scripts/knowledge_overflow_passage.gd")
const Budget=preload("res://scripts/local_prompt_context_budget.gd")
var failures:=0
func _check(ok:bool,label:String)->void:
	print("AUDIT_CASE ",label," ","PASS" if ok else "FAIL")
	if not ok:failures+=1
func _initialize()->void:call_deferred("_run")
func _reset(rows:Array)->void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://knowledge"))
	var f:=FileAccess.open(KnowledgeStore.DB_PATH,FileAccess.WRITE)
	for row in rows:f.store_line(row if row is String else JSON.stringify(row))
	f.close()
func _row(id:String,text:String,source:String,meta:Dictionary={"scope":"core_knowledge"})->Dictionary:
	return {"id":id,"kind":"fact","source":source,"text":text,"metadata":meta}
func _run()->void:
	var ai:=AIClient.new();var q:="Что такое медный узор?";var subject:="медный узор";var terms:=ai._knowledge_query(q)
	var messages:Array=[{"role":"system","content":"[AURORA_DIRECT_CHAT] Ты TRENVOQ AI. Ответь кратко на языке пользователя. В этом ответе нет инструментов."},{"role":"user","content":q}]
	var consistent:Array=[]
	for i in range(6):consistent.append(_row(str(i),"Начало учебной записки. Медный узор — условное обозначение синего знака. "+"Дальнейшие сведения относятся к учебной схеме. ".repeat(12+i),"медный узор источник %d"%i))
	var contradiction:=_row("c","Начало другой учебной записки. Медный узор — условное обозначение красного знака. Конец записки.","отдельная запись")
	_reset(consistent+[contradiction]);var audit:Dictionary={};var top:=ai.knowledge.search(terms,6,"",subject,audit)
	_check(top==ai.knowledge.search(terms,6) and top.size()==6 and audit.complete and audit.rows.size()==7 and Selector.select_complete_audit(audit.rows,q,"").is_empty() and ai._with_knowledge(messages)==messages,"late_conflict_and_ranking_parity")
	var consistent7:=consistent+[_row("7","Начало другой учебной записки. Медный узор — условное обозначение синего знака. Конец записки.","отдельная запись")]
	_reset(consistent7);top=ai.knowledge.search(terms,6,"",subject,audit);var staged:=ai._with_knowledge(messages)
	_check(audit.complete and audit.rows.size()==7 and Selector.select_complete_audit(audit.rows,q,"").size()==7 and staged.size()==3 and staged[0].content.contains("отдельная запись") and staged.slice(1)==messages,"consistent_duplicate_exact_provenance")
	var many:=consistent.duplicate()
	for i in range(11):many.append(_row("extra_%d"%i,"Начало заметки. Медный узор — условное обозначение синего знака. Конец записки.","дополнительный %d"%i))
	_reset(many);top=ai.knowledge.search(terms,6,"",subject,audit)
	_check(not audit.complete and audit.overflow and audit.rows.size()==16 and audit.bytes<=KnowledgeStore.OVERFLOW_AUDIT_BYTES_LIMIT and ai._with_knowledge(messages)==messages,"record_cap_fail_closed")
	_reset(consistent+[_row("huge","Медный узор "+"я".repeat(150000),"long")]);top=ai.knowledge.search(terms,6,"",subject,audit)
	_check(not audit.complete and audit.overflow and audit.bytes<=KnowledgeStore.OVERFLOW_AUDIT_BYTES_LIMIT and ai._with_knowledge(messages)==messages,"byte_cap_fail_closed")
	_reset(consistent+['{"text":"Медный узор — красный знак"']);top=ai.knowledge.search(terms,6,"",subject,audit)
	_check(not audit.complete and audit.unknown and ai._with_knowledge(messages)==messages,"malformed_matching_outer_json")
	_reset(consistent+[_row("extern",contradiction.text,"outside",{"scope":"core_knowledge","untrusted_external":true})]);top=ai.knowledge.search(terms,6,"",subject,audit)
	_check(audit.complete and Selector.select_complete_audit(audit.rows,q,"").is_empty() and ai._with_knowledge(messages)==messages,"untrusted_matching_fail_closed")
	var pack_meta:Dictionary={"scope":"core_knowledge","imported_by":"production_knowledge_pack","untrusted_external":true,"pack_manifest_sha256":"a".repeat(64),"shard_sha256":"b".repeat(64),"source_record_id":"fixture"}
	var nested:Dictionary={"schema":"aurorafox.knowledge-record.v1","verification_status":"source","id":"fixture","source":"synthetic","source_version":"1","license":"fixture","content":contradiction.text}
	var serialized:=JSON.stringify(nested).replace("Медный", "\\u041c\\u0435\\u0434\\u043d\\u044b\\u0439")
	_reset(consistent+[_row("nested",serialized,"escaped",pack_meta)]);top=ai.knowledge.search(terms,6,"",subject,audit)
	_check(audit.complete and audit.rows.size()==7 and Selector.select_complete_audit(audit.rows,q,"").is_empty() and ai._with_knowledge(messages)==messages,"inner_escaped_conflict")
	_reset(consistent+[_row("cut","{\"content\":\"\\u041cедный узор", "fragment",pack_meta)]);top=ai.knowledge.search(terms,6,"",subject,audit)
	_check(not audit.complete and audit.unknown and ai._with_knowledge(messages)==messages,"inner_malformed_escaped_fail_closed")
	# Explicit phrase ranking caps at 3; full same-scan audit sees fourth conflict.
	var quoted:="Что означает «медный узор»?";var quote_messages:=messages.duplicate(true);quote_messages[1].content=quoted
	_reset(consistent+[contradiction]);var quoted_hits:=ai.knowledge.search(ai._knowledge_query(quoted),6,subject,subject,audit)
	_check(quoted_hits.size()==3 and audit.rows.size()==7 and Selector.select_complete_audit(audit.rows,quoted,subject).is_empty() and ai._with_knowledge(quote_messages)==quote_messages,"quoted_top3_lower_conflict")
	# Full-fit path intentionally identical even if audit is unknown.
	var tiny:=_row("tiny","Начало. Медный узор — условное обозначение знака. Конец.","synthetic")
	_reset([tiny,'{"text":"Медный узор — красный знак"']);var full:=ai._with_knowledge(messages)
	_check(full.size()==3 and full[0].content.ends_with(ai.knowledge.context_for(terms)) and full.slice(1)==messages,"normal_fit_unchanged_even_audit_unknown")
	var work:=messages.duplicate(true);work[0].content="Work instructions."
	_check(ai._with_knowledge(work).size()==3 and ai._with_knowledge(work)[0].content.ends_with(ai.knowledge.context_for(terms)),"work_normal_path_unchanged")
	ai.free();print("OVERFLOW_COMPLETE_AUDIT ","PASS" if failures==0 else "FAIL"," failures=",failures);quit(0 if failures==0 else 1)
