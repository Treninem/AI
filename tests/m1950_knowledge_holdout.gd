extends SceneTree
class DelayedOverlay extends KnowledgeBaseOverlay:
	var calls: Array[String] = []
	var gate := false
	var bad := false
	func _import_one(path: String, force_reindex := false) -> Dictionary:
		calls.append(path)
		while gate: await get_tree().process_frame
		if bad: return {"ok":"false","error":"Тестовый ошибочный ответ"}
		return await super._import_one(path,force_reindex)

var kb: DelayedOverlay
var ai: AIClient
var failures := 0
var checks := 0
func _init() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1
func settle() -> void:
	for i in range(10): await process_frame
func write_file(path: String, text: String) -> void:
	var f := FileAccess.open(path,FileAccess.WRITE)
	f.store_string(text)
	f.close()
func has_source(path: String) -> bool:
	for source in ai.knowledge_sources():
		if str(source.source) == path: return true
	return false
func get_reindex(path: String) -> Button:
	for node in kb.sources_box.find_children("*","Button",true,false):
		if str(node.get_meta("knowledge_reindex_path","")) == path: return node
	return null
func run() -> void:
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview",true)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	main.get_node("KnowledgeBase").set_script(DelayedOverlay)
	root.add_child(main)
	await create_timer(0.6).timeout
	kb=main.get_node("KnowledgeBase")
	ai=main.get("ai")
	kb.show_knowledge_base()
	await settle()
	write_file("user://a.txt","Синтетическое содержимое: янтарная сова и берег.")
	write_file("user://b.txt","Другой синтетический текст: две лодки у причала.")
	write_file("user://c.txt","Третий файл: красная ягода на белом снегу.")
	kb.gate=true
	kb.call("_on_files_selected",PackedStringArray(["user://a.txt","user://b.txt"]))
	await settle()
	check(kb.calls==["user://a.txt"] and kb.import_busy,"one current file is actually in progress")
	kb.popup.hide()
	kb.show_knowledge_base()
	await settle()
	check(kb.import_busy and kb.refresh_button.disabled and kb.cancel_import_button.visible,"close reopen preserves pending operation")
	kb.call("_on_files_selected",PackedStringArray(["user://c.txt"]))
	kb.call("_compact")
	await settle()
	check(kb.calls==["user://a.txt"] and not kb.get("_maintenance_confirmation").visible,"no parallel import or compaction")
	kb.call("_request_import_cancel")
	kb.gate=false
	await settle()
	check(has_source("user://a.txt") and not has_source("user://b.txt") and not has_source("user://c.txt"),"cancel finishes current file only")
	check(kb.progress_label.text.contains("1/2") and kb.progress_label.text.contains("Остановлено"),"processed count honest")
	var calls_before := kb.calls.size()
	kb.call("_reindex","user://a.txt")
	kb.call("_request_import_cancel")
	await settle()
	check(kb.calls.size()==calls_before and kb.progress_label.text.contains("до начала"),"cancel reindex before dispatch")
	kb.bad=true
	await kb.call("_on_files_selected",PackedStringArray(["user://b.txt"]))
	await settle()
	check(kb.progress_label.text.contains("успешно 0") and kb.progress_label.text.contains("Ошибки"),"nonboolean result cannot show success")
	kb.bad=false
	await kb.call("_on_files_selected",PackedStringArray(["user://b.txt"]))
	await settle()
	check(has_source("user://b.txt"),"normal import resumed")
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://a.txt"))
	kb.call("_refresh")
	await settle()
	var a_btn := get_reindex("user://a.txt")
	var b_btn := get_reindex("user://b.txt")
	check(a_btn!=null and a_btn.disabled and b_btn!=null and not b_btn.disabled,"missing source reindex unavailable only")
	calls_before=kb.calls.size()
	kb.call("_reindex","user://a.txt")
	await settle()
	check(kb.calls.size()==calls_before,"unavailable source not dispatched")
	kb.gate=true
	kb.call("_reindex","user://b.txt")
	await settle()
	check(kb.import_busy and get_reindex("user://b.txt").disabled,"reindex disables source actions")
	kb.gate=false
	await settle()
	check(not kb.import_busy and get_reindex("user://a.txt").disabled and not get_reindex("user://b.txt").disabled,"missing source stays disabled after operation")
	print("M1950 HOLDOUT checks=%d failures=%d" % [checks,failures])
	quit(0 if failures==0 else 1)
