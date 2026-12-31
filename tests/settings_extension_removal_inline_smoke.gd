extends SceneTree

var checks := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame

func add_extension(manager: RuntimeExtensionManager, suffix: String) -> Dictionary:
	var source := """extends RefCounted
func aurora_extension_manifest() -> Dictionary:
	return {"name":"Fixture %s","description":"Synthetic only","tools":[{"name":"aurora_ext_fixture_%s","description":"Test","schema":{},"method":"_answer"}]}
func _answer(_args: Dictionary) -> Dictionary:
	return {"ok":true}
""" % [suffix,suffix]
	var path := "user://generated/fixture_%s.gd" % suffix
	var f := FileAccess.open(path,FileAccess.WRITE)
	f.store_string(source)
	f.close()
	return manager.activate_staged(path,source.sha256_text())

func open_removal(center: SelfImprovementOverlay, name: String) -> Button:
	for card in center.extension_list.get_children():
		for label in card.find_children("*","Label",true,false):
			if label.text.begins_with(name):
				var remove := card.find_child("RemoveRuntimeExtension",true,false) as Button
				if is_instance_valid(remove) and remove.is_visible_in_tree() and card.visible:
					remove.pressed.emit()
					return center._extension_remove_card.find_child("ConfirmRuntimeExtensionRemoval",true,false) as Button
	return null

func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1050,620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var center := main.get_node("SelfImprovementCenter") as SelfImprovementOverlay
	var manager := main.get_node("RuntimeExtensions") as RuntimeExtensionManager
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://generated"))
	var a := add_extension(manager,"alpha")
	var b := add_extension(manager,"beta")
	if not a.get("ok",false) or not b.get("ok",false):
		print("SETUP_FAILED ",a," ",b)
		quit(91)
		return
	var manifest := FileAccess.get_file_as_string("user://runtime_extensions.json")
	settings.show_mutations()
	await settle()
	var requested := Vector2i(1050,620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	settings.popup.size = requested
	await settle()
	print("ACTUAL_SETTINGS_SIZE ",settings.popup.size," requested=",requested," root=",root.size)
	check(settings.popup.size==requested,"Exact settings test viewport")
	check(center._content.get_parent()==settings._improvement_host and settings.popup.visible and not center.popup.visible,"Same settings surface")
	var before_windows := root.find_children("*","Window",true,false)
	var confirm := open_removal(center,"Fixture alpha")
	if not is_instance_valid(confirm):
		print("NO_INLINE_CONFIRM")
		quit(92)
		return
	var card := center._extension_remove_card
	var cancel := card.find_child("CancelRuntimeExtensionRemoval",true,false) as Button
	var new_windows: Array = []
	for window in root.find_children("*","Window",true,false):
		if not before_windows.has(window): new_windows.append(str(window.name))
	print("WINDOW_DIFF ",new_windows)
	check(card.get_window()==settings.popup and new_windows.is_empty(),"No new window")
	check(cancel.has_focus() and not center.extension_list.visible,"Cancel focused, pending list hidden")
	await settle()
	var scroll: Node = card.get_parent()
	while scroll != null and not scroll is ScrollContainer:
		scroll = scroll.get_parent()
	var view := (scroll as ScrollContainer).get_global_rect()
	var controls_fit := view.encloses(cancel.get_global_rect()) and view.encloses(confirm.get_global_rect())
	print("GEOMETRY ",view," cancel=",cancel.get_global_rect()," confirm=",confirm.get_global_rect())
	check(controls_fit and cancel.text=="Отмена" and confirm.text=="Удалить","Both labeled controls inside scroll viewport")
	check(FileAccess.get_file_as_string("user://runtime_extensions.json")==manifest and FileAccess.file_exists(a.path),"No write before consent")
	center._confirm_remove_extension(b.id,"Fixture beta")
	check(center._extension_remove_id==a.id and center._extension_remove_card==card,"Second pending target refused")
	cancel.pressed.emit()
	confirm.pressed.emit()
	check(manager.entries.has(a.id) and manager.entries.has(b.id),"Cancel and delayed confirm no delete")
	await settle()
	check(center.extension_list.visible,"List restored")
	confirm=open_removal(center,"Fixture alpha")
	settings._close_settings()
	confirm.pressed.emit()
	check(settings.popup.visible and manager.entries.has(a.id),"Back cancels first, delayed callback denied")
	await settle()
	confirm=open_removal(center,"Fixture alpha")
	settings._improvement_fold.button_pressed=false
	confirm.pressed.emit()
	check(manager.entries.has(a.id) and center._extension_remove_id.is_empty(),"Collapse revokes")
	settings._improvement_fold.button_pressed=true
	await settle()
	confirm=open_removal(center,"Fixture alpha")
	settings._select_page("general")
	confirm.pressed.emit()
	check(manager.entries.has(a.id) and center._extension_remove_id.is_empty(),"Page change revokes")
	settings.show_mutations()
	await settle()
	confirm=open_removal(center,"Fixture alpha")
	settings.popup.hide()
	confirm.pressed.emit()
	check(manager.entries.has(a.id) and center._extension_remove_id.is_empty(),"Settings hide revokes")
	await settle()
	settings.show_mutations()
	await settle()
	confirm=open_removal(center,"Fixture alpha")
	manager.deactivate(a.id)
	confirm.pressed.emit()
	check(manager.entries.has(a.id) and FileAccess.file_exists(a.path) and center.status_label.text.contains("заново"),"Changed source state revalidation refuses")
	await settle()
	confirm=open_removal(center,"Fixture alpha")
	check(confirm!=null and not confirm.disabled,"Fresh confirmation after state change")
	confirm.pressed.emit()
	confirm.pressed.emit()
	check(not manager.entries.has(a.id) and not FileAccess.file_exists(a.path) and not manager.registry.tools.has("aurora_ext_fixture_alpha"),"Exact source deletion once")
	check(manager.entries.has(b.id) and FileAccess.file_exists(b.path) and manager.registry.tools.has("aurora_ext_fixture_beta"),"Other extension unaffected")
	await settle()
	center.show_center()
	await settle()
	check(center.popup.visible and center._content.get_parent()==center._standalone_scroll,"Standalone remains available")
	confirm=open_removal(center,"Fixture beta")
	check(confirm!=null and confirm.get_window()==center.popup,"Standalone confirmation inline")
	center.popup.hide()
	confirm.pressed.emit()
	check(manager.entries.has(b.id) and center._extension_remove_id.is_empty(),"Standalone close revokes")
	await settle()
	center.show_center()
	await settle()
	confirm=open_removal(center,"Fixture beta")
	settings.show_mutations()
	confirm.pressed.emit()
	check(manager.entries.has(b.id) and center._extension_remove_id.is_empty() and not center.popup.visible and center._content.get_parent()==settings._improvement_host,"Transition to existing Settings revokes and remounts")
	await settle()
	center.show_center()
	await settle()
	confirm=open_removal(center,"Fixture beta")
	confirm.pressed.emit()
	check(not manager.entries.has(b.id) and not FileAccess.file_exists(b.path),"Explicit standalone deletion")
	await settle()
	main.queue_free()
	await settle()
	print("EXTENSION_INLINE_REMOVAL_RESULT %d/%d" % [checks-failures,checks])
	quit(0 if failures==0 else 1)
