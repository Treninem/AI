extends SceneTree

class InertAI extends AIClient:
	func _ready() -> void: pass
	func knowledge_stats() -> Dictionary: return {}
	func knowledge_sources() -> Array: return []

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
func _run() -> void:
	root.gui_embed_subwindows = true
	kb = Fixture.new()
	root.add_child(kb)
	kb.show_knowledge_base()
	await settle()
	# Cancellation after the visible progress update but before dispatch.
	kb.complete = true
	kb._import_paths(["first.txt","second.txt"])
	check(kb.import_busy and kb.cancel_import_button.visible, "batch shows stop")
	kb.cancel_import_button.pressed.emit()
	await settle()
	check(kb.calls.is_empty(), "batch cancelled before first dispatch")
	check(not kb.import_busy and not kb.cancel_import_button.visible, "batch cancel releases controls")
	check(kb.progress_label.text.contains("0/2") and kb.progress_label.text.contains("Остановлено"), "batch cancel counts only dispatched files")
	# The running file may complete; next file must not start.
	kb.calls.clear()
	kb.complete = false
	kb._import_paths(["first.txt","second.txt"])
	await settle()
	check(kb.calls == ["first.txt:import"], "first file starts once")
	kb.cancel_import_button.pressed.emit()
	kb.complete = true
	await settle()
	check(kb.calls == ["first.txt:import"], "stop skips next file")
	check(kb.progress_label.text.contains("1/2") and kb.progress_label.text.contains("Остановлено"), "completed current file truthfully counted")
	# Ordinary reindex uses a real synthetic file because merged later guard rejects missing source.
	var file := FileAccess.open("user://first.txt", FileAccess.WRITE)
	file.store_string("fixture")
	file.close()
	# Ordinary reindex must not dispatch when user cancels during first yield.
	kb.calls.clear()
	kb._reindex("user://first.txt")
	check(kb.import_busy and kb.cancel_import_button.visible, "update shows stop")
	kb.cancel_import_button.pressed.emit()
	await settle()
	check(kb.calls.is_empty(), "update cancelled before dispatch")
	check(kb.progress_label.text.contains("Отменено") and not kb.progress_label.text.contains("завершена"), "update cancel has truthful result")
	check(not kb.import_busy, "update cancel releases controls")
	# Already-dispatched reindex finishes safely; do not pretend cancellation undid it.
	kb.calls.clear()
	kb.complete = false
	kb._reindex("user://first.txt")
	await settle()
	check(kb.calls == ["user://first.txt:update"], "update dispatches once")
	kb.cancel_import_button.pressed.emit()
	kb.complete = true
	await settle()
	check(kb.progress_label.text.contains("завершена") and not kb.progress_label.text.contains("Отменено"), "running update completes without false rollback")
	# Failed reindex and subsequent ordinary successful retry.
	kb.calls.clear()
	kb.succeed = false
	await kb._reindex("user://first.txt")
	check(kb.progress_label.text.contains("Ошибка") and not kb.import_busy, "failed update releases controls")
	kb.succeed = true
	await kb._reindex("user://first.txt")
	check(kb.progress_label.text.contains("завершена") and kb.calls.size() == 2, "retry succeeds once")
	print("KNOWLEDGE_CANCEL_CHECKS=",checks," FAIL=",failures)
	kb.queue_free()
	await settle()
	quit(0 if failures == 0 else 1)
