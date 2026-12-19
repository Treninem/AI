extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _require(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
	return ok

func _context(ai: AIClient, text: String) -> String:
	var messages := ai._with_knowledge([{"role": "user", "content": text}])
	return str(messages[0].get("content", "")) if messages.size() > 1 else ""

func _check_context_dedupe(ai: AIClient) -> bool:
	var shared := "Лазурный мох растёт на северном склоне."
	var distinct := "Лазурный мох цветёт после дождя."
	for entry in [
		["dedupe-archive-a.jsonl", [{"id": "shared-fact", "kind": "fact", "text": shared}]],
		["dedupe-archive-b.jsonl", [
			{"id": "shared-fact", "kind": "fact", "text": shared},
			{"id": "b2", "kind": "fact", "text": distinct}
		]]
	]:
		var path := "user://%s" % entry[0]
		var file := FileAccess.open(path, FileAccess.WRITE)
		if not _require(file != null, "Could not create fixture"):
			return false
		for row in entry[1]:
			file.store_line(JSON.stringify(row))
		file.close()
		var result := ai.import_knowledge_file(ProjectSettings.globalize_path(path))
		if not _require(result.get("ok", false), "Fixture import failed"):
			return false
	var ctx := _context(ai, "Что известно про лазурный мох?")
	var ok := _require(ctx.count(shared) == 1, "Identical facts must reach the model once")
	ok = _require(ctx.count(distinct) == 1, "A distinct fact must not be hidden") and ok
	for section in ctx.split("\n\n---\n\n"):
		if section.contains(shared):
			ok = _require(section.contains("dedupe-archive-a.jsonl") and section.contains("dedupe-archive-b.jsonl"), "Both source labels must be retained for the shared fact") and ok
	return ok

func _run() -> void:
	var ai := AIClient.new()
	root.add_child(ai)
	var query := "Что означает выражение «через пень колоду» при оценке процесса?"
	var ok := _require(_context(ai, query).is_empty(), "Use a clean fixture")
	ai.import_knowledge_text("Через пень колоду: дело идёт неровно, с трудностями.", "reviewed-definition")
	ai.import_knowledge_text("Это выражение означает смену этапов при оценке процесса.", "unrelated-padding")
	ai.import_knowledge_text("Мирный: без войны.", "word-prefix")
	ai.import_knowledge_text("Мир: отсутствие войны.", "whole-word")
	var ctx := _context(ai, query)
	ok = _require(ctx.contains("reviewed-definition") and not ctx.contains("unrelated-padding"), "Known phrase should exclude unrelated matches") and ok
	ok = _require(_context(ai, "Что означает выражение «редкослово» при оценке процесса?").contains("unrelated-padding"), "No literal match must retain general search") and ok
	ok = _require(ai._quoted_definition_phrase("Что означает «через пень колоду» и «с ходу»?").is_empty(), "Do not narrow comparisons") and ok
	var whole := _context(ai, "Что значит \"мир\"?")
	ok = _require(whole.contains("whole-word") and not whole.contains("word-prefix"), "Partial words must not count as literal matches") and ok
	ok = _require(_context(ai, "Сколько будет 2 + 3?").is_empty(), "Arithmetic must keep its no-lookup route") and ok
	ok = _check_context_dedupe(ai) and ok
	ai.queue_free()
	await process_frame
	if ok:
		print("TRENVOQ_KNOWLEDGE_EXACT_DEFINITION_OK literal=true fallback=true boundaries=true arithmetic=true dedupe=true provenance=true")
	quit(0 if ok else 1)
