extends SceneTree

class FakeUpdate extends Node:
	var checking := false
	var downloading := false
	var calls := 0
	var sidebar := false
	signal done(result: Dictionary)
	func is_sidebar_update_busy() -> bool: return sidebar
	func check_for_updates(_manual: bool) -> Dictionary:
		calls += 1
		checking = true
		var result: Dictionary = await done
		checking = false
		return result

var failures: Array[String] = []
func check(ok: bool, msg: String) -> void:
	if not ok:
		failures.append(msg)
		push_error(msg)

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(960,620)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	root.content_scale_size = Vector2i.ZERO
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings("updates")
	await process_frame
	check(settings.page_stack.get_current_tab_control().name == "SettingsPage_general", "legacy update alias")
	check(settings.popup.find_child("SettingsNav_updates", true, false) == null, "duplicate update nav")
	check(settings.update_interval.min_value == 1 and settings.update_interval.max_value == 10080, "update interval bounds")
	var fields := settings.popup.find_children("SettingsOwnerResource_*", "SpinBox", true, false)
	check(fields.size() == 210, "resource keys count")
	var old := OwnerResourcePolicy.limits()
	var visited := {}
	for item in fields:
		var field := item as SpinBox
		var key := str(field.get_meta(&"owner_resource_key"))
		visited[key] = true
		check(field.min_value == OwnerResourcePolicy.minimum(key), "minimum " + key)
		check(is_equal_approx(field.value, float(old[key])), "value " + key)
		check(not str(field.get_meta(&"settings_search_caption","")).is_empty(), "caption " + key)
		check(field.tooltip_text == str(field.get_meta(&"settings_search_caption","")), "localized resource tooltip " + key)
		check(str(field.get_meta(&"settings_search_terms","")).contains(key), "diagnostic search key preserved " + key)
	check(visited.size() == OwnerResourcePolicy.DEFAULTS.size(), "unique keys")
	var field := settings.popup.find_child("SettingsOwnerResource_sandbox_command_items", true, false) as SpinBox
	var apply := settings.popup.find_child("SettingsOwnerResourceApply", true, false) as Button
	field.value = float(old["sandbox_command_items"]) + 1
	apply.pressed.emit()
	var after := OwnerResourcePolicy.limits()
	for key in old:
		check(after[key] == (old[key]+1 if key=="sandbox_command_items" else old[key]), "roundtrip " + key)
	field.value = float(old["sandbox_command_items"])
	apply.pressed.emit()
	await process_frame
	var confirm := settings.popup.find_child("SettingsConfirmationCancel", true, false) as Button
	check(confirm != null, "reduction confirmation missing")
	if confirm == null: quit(1); return
	confirm.pressed.emit()
	await process_frame
	check(OwnerResourcePolicy.limits()["sandbox_command_items"] == after["sandbox_command_items"], "cancel modified storage")
	apply.pressed.emit()
	confirm = settings.popup.find_child("SettingsConfirmationAccept", true, false) as Button
	settings.popup.hide()
	confirm.pressed.emit()
	check(not apply.disabled and OwnerResourcePolicy.limits() == after, "close cancels resource ticket")
	settings.show_settings("developer")
	await process_frame
	apply.pressed.emit()
	confirm = settings.popup.find_child("SettingsConfirmationAccept", true, false) as Button
	field.value = float(old["sandbox_command_items"]) + 2
	confirm.pressed.emit()
	check(not apply.disabled and OwnerResourcePolicy.limits() == after, "stale field edit rejects write")
	field.value = float(old["sandbox_command_items"])
	apply.pressed.emit()
	await process_frame
	confirm = settings.popup.find_child("SettingsConfirmationAccept", true, false) as Button
	if confirm == null: quit(1); return
	confirm.pressed.emit()
	await process_frame
	check(OwnerResourcePolicy.limits() == old, "restore after confirm")
	var fake := FakeUpdate.new()
	root.add_child(fake)
	settings._check_updates_with(fake)
	check(fake.calls == 1 and settings._manual_update_check_pending and settings._update_check_button.disabled, "manual pending")
	settings._check_updates_with(fake)
	check(fake.calls == 1, "duplicate request")
	settings.popup.hide()
	fake.done.emit({"ok":false,"error":"синтетическая ошибка"})
	await process_frame
	check(not settings._manual_update_check_pending and settings.update_status.text.contains("синтетическая ошибка"), "hidden error completion")
	fake.sidebar = true
	settings._check_updates_with(fake)
	check(fake.calls == 1 and settings._update_check_button.disabled, "sidebar busy")
	fake.sidebar = false
	settings._check_updates_with(fake)
	fake.done.emit({"ok":true,"available":false,"version":"1.6.0.0"})
	await process_frame
	check(fake.calls == 2 and not settings._manual_update_check_pending and settings.update_status.text.contains(str(ProjectSettings.get_setting("application/config/version", ""))), "success")
	var ap := settings.popup.find_child("SettingsPage_account", true, false)
	check(ap != null, "account retained")
	var email := settings.popup.find_child("PersonalEmail", true, false) as LineEdit
	check(email != null and email.placeholder_text == "Электронная почта", "localized inactive account label only")
	check(settings.popup.find_child("SettingsNav_account", true, false).text.contains("В разработке"), "account marker")
	print("TRENVOQ_1601_SETTINGS_POLICY_UI ", "PASS" if failures.is_empty() else "FAIL", " failures=",failures)
	quit(0 if failures.is_empty() else 1)
