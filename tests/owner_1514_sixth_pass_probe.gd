extends SceneTree
const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")
class OfferFixture extends Node:
	signal update_offer_changed
	signal sidebar_update_busy_changed(busy: bool)
	var latest_info = {"version":"1.5.1.4"}
	var calls := 0
	var busy := false
	func has_sidebar_update_offer() -> bool: return true
	func is_sidebar_update_busy() -> bool: return busy
	func install_sidebar_update() -> Dictionary:
		calls+=1
		busy=true
		sidebar_update_busy_changed.emit(true)
		await get_tree().process_frame
		busy=false
		sidebar_update_busy_changed.emit(false)
		return {"ok":true,"cached":true,"applying":false}

var failed := false
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func _initialize() -> void: _run.call_deferred()
func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame

func _run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.gui_embed_subwindows=true
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	current_scene=main
	await _frames(30)
	var store = main.chats
	store.save_all()
	var path := ProjectSettings.globalize_path("user://aurorafox_chats.json.tmp")
	DirAccess.make_dir_absolute(path)
	store.save_all()
	check(not store.storage_error.is_empty() and not main.can_auto_apply_update() and not root.get_node("AuroraUpdate").call("_owner_restart_allowed_now"),"Storage error did not block restart")
	DirAccess.remove_absolute(path)
	store.save_all()
	main.pending_feedback_context={"message_id":"dummy-review"}
	main.feedback_dialog.show()
	await _frames()
	check(not main.feedback_review_busy and main.feedback_dialog.visible and not main.can_auto_apply_update(),"Pending review did not block restart")
	main.feedback_dialog.hide()
	main.pending_feedback_context={}
	main.call("_open_rename_chat",store.active_chat_id,str(store.get_active_chat().get("title","Новый чат")))
	await _frames()
	check(not main.can_auto_apply_update(),"Open rename dialog did not block restart")
	main.call("_cancel_chat_edit")
	await _frames()
	var updater := OfferFixture.new()
	root.add_child(updater)
	var button := Layout._make_update_button(main,updater,"FixtureUpdate",Vector2(32,32))
	main.add_child(button)
	await _frames()
	main.input.text="Черновик до обновления"
	button.pressed.emit()
	await _frames()
	check(updater.calls==0 and main.status.tooltip_text.contains("черновики") and main.input.text=="Черновик до обновления","Manual install click ignored draft")
	main.input.clear()
	button.pressed.emit()
	await _frames()
	check(updater.calls==1 and not updater.busy and main.status.tooltip_text.contains("установка ещё не началась"),"Completed cache retained downloading status")
	if not failed: print("TRENVOQ_SIXTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
