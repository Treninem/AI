extends SceneTree

class InertAI extends AIClient:
	func _ready() -> void: pass
	func knowledge_stats() -> Dictionary: return {}
	var rows: Array = []
	func knowledge_sources() -> Array: return rows

class Fixture extends KnowledgeBaseOverlay:
	var inert := InertAI.new()
	var calls: Array[String] = []
	var complete := false
	var succeed := true
	func _main_ai() -> AIClient: return inert
	func _import_one(path: String, force_reindex := false) -> Dictionary:
		calls.append(path + (":update" if force_reindex else ":import"))
		while not complete:
			await get_tree().process_frame
		return {"ok":succeed,"error":"Сбой проверки"}
	func _exit_tree() -> void:
		inert.free()

var checks := 0
var failures := 0
var kb: Fixture
func _init() -> void: _run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1
func settle() -> void:
	for i in range(5): await process_frame
func buttons(node: Node) -> Array[Button]:
	var found: Array[Button] = []
	if node is Button:
		found.append(node)
	for child in node.get_children():
		found.append_array(buttons(child))
	return found
func action_state() -> Dictionary:
	var out := {"refresh": kb.refresh_button.disabled}
	for b in buttons(kb.sources_box):
		if b.text == "Обновить знания":
			out["update"] = b.disabled
		elif b.accessibility_name == "Удалить источник из базы знаний":
			out["delete"] = b.disabled
	return out
func _run() -> void:
	root.gui_embed_subwindows = true
	kb = Fixture.new()
	root.add_child(kb)
	kb.show_knowledge_base()
	await settle()
	# Real source cards and controls with harmless fixture paths.
	var f := FileAccess.open("user://fixture.txt", FileAccess.WRITE)
	f.store_string("fixture")
	f.close()
	kb.inert.rows = [{"source":"user://fixture.txt","chunks":1}]
	kb._refresh()
	await settle()
	check(action_state() == {"refresh":false,"update":false,"delete":false}, "idle actions available")
	kb.complete = false
	kb._import_paths(["other.txt"])
	await settle()
	check(action_state() == {"refresh":true,"update":true,"delete":true}, "busy actions visibly disabled")
	kb._refresh()
	await settle()
	check(action_state() == {"refresh":true,"update":true,"delete":true}, "rebuilt cards remain disabled while busy")
	kb.cancel_import_button.pressed.emit()
	kb.complete = true
	await settle()
	check(action_state() == {"refresh":false,"update":false,"delete":false}, "actions restored after completed stop")
	kb.inert.rows = [{"source":"user://missing.txt","chunks":1}]
	kb._refresh()
	await settle()
	check(action_state() == {"refresh":false,"update":true,"delete":false}, "missing source cannot update but can remove")
	kb.complete = true
	kb._import_paths(["other.txt"])
	await settle()
	check(action_state() == {"refresh":false,"update":true,"delete":false}, "missing source remains disabled after batch")
	check(kb.sources_box.get_child_count() == 1, "one current card after refreshes")
	print("KNOWLEDGE_CANCEL_CHECKS=",checks," FAIL=",failures)
	kb.queue_free()
	await settle()
	quit(0 if failures == 0 else 1)
