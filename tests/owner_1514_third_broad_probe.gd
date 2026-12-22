extends SceneTree
class FaultUpdater extends AuroraUpdateManager:
	func _save_settings() -> bool:
		return false
var failed := false
func check_result(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _initialize()->void: _run.call_deferred()
func _frames(n:int=8)->void:
	for i in range(n):await process_frame
func _run()->void:
	root.gui_embed_subwindows=true
	var updater=root.get_node("AuroraUpdate")
	updater.set_auto_check(false)
	# Changing the synthetic switch must not trigger a live network check
	# when the native Windows fixture is running.
	updater.settings["last_check_unix"]=Time.get_unix_time_from_system()
	root.size=Vector2i(560,460)
	root.content_scale_size=root.size
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main=load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	var settings=main.get_node("SettingsOverlay")
	settings.show_settings("updates")
	await _frames()
	var check:CheckButton
	for node in settings.popup.find_children("*","CheckButton",true,false):
		if node.text=="Автоматически проверять обновления":
			check=node
			break
	if check == null:
		push_error("Missing update checkbox fixture")
		quit(2)
		return
	var overlay = main.get_node("UpdateOverlay")
	# Build the same desktop overlay for portable render probes. No network request.
	if overlay.popup==null:
		overlay.call("_build_ui")
		overlay.call("_sync_settings",updater.get_settings())
	overlay.auto_check_box.button_pressed=true
	await _frames()
	check_result(updater.get_settings().auto_check and check.button_pressed,"Update checkbox showed stale setting")
	settings.popup.hide()
	await _frames()
	overlay.call("_on_update_available",{"version":"1.5.1.4","notes":"Длинный список исправлений. ".repeat(220)})
	overlay.show_updates()
	await _frames()
	var popup:PopupPanel=overlay.popup
	var apply:Button=overlay.apply_button
	var root_bounds:=Rect2(Vector2.ZERO,Vector2(root.size))
	var local_bounds:=Rect2(Vector2.ZERO,Vector2(popup.size))
	var scroll:=popup.find_child("UpdateDetailsScroll",true,false) as ScrollContainer
	check_result(local_bounds.encloses(apply.get_global_rect()) and root_bounds.encloses(Rect2(popup.position,popup.size)) and scroll!=null and scroll.get_v_scroll_bar().visible,"Long update notes hid install action")
	var path:=OS.get_environment("TRENVOQ_1514_UPDATE_POPUP_CAPTURE")
	if not path.is_empty() and DisplayServer.get_name()!="headless":
		await create_timer(0.20).timeout
		await RenderingServer.frame_post_draw
		check_result(root.get_texture().get_image().save_png(path)==OK,"Update popup screenshot unavailable")

	overlay.popup.hide()
	updater.set_auto_check(false)
	var fault:=FaultUpdater.new()
	var previous:=bool(fault.settings.get("auto_apply",true))
	fault.set_auto_apply(not previous)
	check_result(fault.settings.auto_apply==previous and not fault.get_settings().get("_storage_warning","").is_empty(),"Failed preference writes changed runtime state silently")
	fault.free()
	var file:=FileAccess.open(AuroraUpdateManager.SETTINGS_PATH,FileAccess.WRITE)
	file.store_string("повреждённый конфиг")
	file.close()
	var reload:=AuroraUpdateManager.new()
	reload.call("_load_settings")
	check_result(not reload.settings.auto_apply and not reload.settings.auto_download and not reload.settings.auto_check and not reload.get_settings().get("_storage_warning","").is_empty(),"Corrupt settings opted in to automatic actions")
	reload.free()
	if not failed: print("TRENVOQ_THIRD_BROAD_REGRESSION_OK")
	quit(1 if failed else 0)
