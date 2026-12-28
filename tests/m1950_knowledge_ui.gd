extends SceneTree
var main: Control
var kb: KnowledgeBaseOverlay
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
func write_file(path: String, content: String) -> void:
	var f := FileAccess.open(path,FileAccess.WRITE)
	f.store_string(content)
	f.close()
func buttons(node: Node, out: Array[Button]) -> void:
	if node is Button: out.append(node)
	for child in node.get_children(): buttons(child,out)
func source_buttons() -> Array[Button]:
	var out: Array[Button] = []
	buttons(kb.sources_box, out)
	return out
func has_source(path: String) -> bool:
	for source in ai.knowledge_sources():
		if str(source.source) == path: return true
	return false
func run() -> void:
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview",true)
	root.get_node("AuroraUpdate").set_auto_check(false)
	main=(load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	kb=main.get_node("KnowledgeBase")
	ai=main.get("ai")
	kb.show_knowledge_base()
	await settle()
	write_file("user://one.txt","Первый синтетический источник: жёлтый фонарь на дороге.")
	write_file("user://two.txt","Второй синтетический источник: фиолетовая машинка у дома.")
	write_file("user://three.txt","Третий синтетический источник: зелёный мост около реки.")
	await kb.call("_on_files_selected",PackedStringArray(["user://one.txt"]))
	await settle()
	check(has_source("user://one.txt"),"real first import")
	kb.call("_refresh")
	kb.call("_refresh")
	check(kb.sources_box.get_child_count()==1,"repeated refresh no duplicate visible rows")
	await settle()
	var b := source_buttons()
	check(b.size()==2 and b.all(func(x):return not x.disabled),"two available source actions")
	kb.call("_on_files_selected",PackedStringArray(["user://two.txt","user://three.txt"]))
	check(kb.import_busy and kb.cancel_import_button.visible and not kb.cancel_import_button.disabled,"import feedback active")
	check(source_buttons().all(func(x):return x.disabled) and kb.refresh_button.disabled,"row and refresh controls disabled during import")
	kb.call("_request_import_cancel")
	await settle()
	check(not has_source("user://two.txt") and not has_source("user://three.txt"),"cancel before dispatch prevents all new files")
	check(not kb.import_busy and not kb.cancel_import_button.visible and kb.progress_label.text.contains("Остановлено"),"cancel returns honest state")
	# Reset baseline side effects for subsequent independent checks.
	if has_source("user://two.txt"): ai.remove_knowledge_source("user://two.txt")
	if has_source("user://three.txt"): ai.remove_knowledge_source("user://three.txt")
	kb.call("_refresh")
	await settle()
	kb.call("_delete_source","user://one.txt")
	await settle()
	check(kb.get("_maintenance_confirmation").visible,"maintenance confirmation visible")
	kb.call("_on_files_selected",PackedStringArray(["user://two.txt"]))
	await settle()
	check(not has_source("user://two.txt"),"late picker cannot import while confirmation pending")
	kb.get("_maintenance_confirmation").canceled.emit()
	kb.get("_maintenance_confirmation").hide()
	if has_source("user://two.txt"): ai.remove_knowledge_source("user://two.txt")
	kb.popup.hide()
	await settle()
	kb.call("_on_files_selected",PackedStringArray(["user://three.txt"]))
	await settle()
	check(not has_source("user://three.txt"),"late picker after close ignored")
	if has_source("user://three.txt"): ai.remove_knowledge_source("user://three.txt")
	kb.show_knowledge_base()
	await settle()
	await kb.call("_on_files_selected",PackedStringArray(["user://two.txt"]))
	await settle()
	check(has_source("user://two.txt"),"normal import still works")
	var before := FileAccess.get_sha256("user://one.txt")
	kb.call("_delete_source","user://one.txt")
	kb.get("_maintenance_confirmation").confirmed.emit()
	kb.get("_maintenance_confirmation").hide()
	await settle()
	check(not has_source("user://one.txt") and has_source("user://two.txt") and FileAccess.get_sha256("user://one.txt")==before,"confirmed deletion scoped to database only")
	check(source_buttons().all(func(x):return not x.disabled) and not kb.refresh_button.disabled,"controls restored")
	print("M1950 checks=%d failures=%d" % [checks,failures])
	quit(0 if failures==0 else 1)
