extends SceneTree

class FixtureGateway extends AuroraApiGatewayManager:
	var revoked: Array[String] = []
	var created := 0
	var refreshes := 0
	var rows := [{"id":"first","name":"Первая","scopes":["chat"]},{"id":"second","name":"Вторая","scopes":["chat"]}]
	var list_ok := true
	func _ready() -> void: pass
	func refresh_status() -> void: refreshes += 1
	func list_keys() -> Dictionary:
		return {"ok":list_ok,"data":{"keys":rows.duplicate(true)}}
	func create_key(_name: String, _scopes: Array[String] = []) -> Dictionary:
		created += 1
		key_created.emit("synthetic-secret", {})
		return {"ok":true}
	func revoke_key(key_id: String) -> Dictionary:
		revoked.append(key_id)
		return {"ok":true}
	func set_port(value: int) -> void: port = value

var checks := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame
func open_api(settings: AuroraSettingsOverlay) -> void:
	settings.show_settings("tools")
	await settle()
	for btn in settings.popup.find_children("*","Button",true,false):
		if str(btn.get_meta("settings_action_label", btn.text)) == "Открыть API и интеграции":
			btn.pressed.emit()
			break
	await settle()
func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.size = Vector2i(1050, 620) if OS.get_environment("TQ_NARROW") == "1" else Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var original := main.get_node("ApiGatewayManager")
	main.remove_child(original)
	original.free()
	var gw := FixtureGateway.new()
	gw.name = "ApiGatewayManager"
	main.add_child(gw)
	root.add_child(main)
	await create_timer(0.6).timeout
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	var api := main.get_node("ApiSettings") as AuroraApiSettingsOverlay
	await open_api(settings)
	var host := settings.popup.find_child("SettingsInlineSurface",true,false) as Control
	var back := settings.popup.find_child("SettingsDoneButton",true,false) as Button
	check(host != null and host.visible and settings.popup.visible and not api.popup.visible, "Actual API entry opens in same settings")
	check(api._page_margin.get_parent()==host and not api._page_close.visible and back.accessibility_name.contains("Назад"), "One live control tree and one Back")
	check(gw.refreshes==0 and api.status_label.text.contains("Автозапуск выключен") and api.status_label.get_theme_color("font_color")==api.MUTED, "OFF and untested neutral, no launch")
	var scroll := host.find_child("ApiSettingsContentScroll",true,false) as ScrollContainer
	var fit := scroll.size.x > 0 and scroll.size.y > 0 and not scroll.get_h_scroll_bar().visible
	var readable := true
	for control in [api._api_create_button,api._api_copy_button,api._api_reveal_button]:
		readable = readable and not control.clip_text and control.size.x >= control.get_theme_font("font").get_string_size(control.text, HORIZONTAL_ALIGNMENT_LEFT, -1, control.get_theme_font_size("font_size")).x
	check(fit and readable, "Content scroll and key action geometry")
	for c in [api._api_create_button,api._api_copy_button,api._api_reveal_button]:
		check(c.text.is_empty() and c.icon != null and c.icon.resource_path.contains("settings_actions/") and c.size.x>=44 and c.size.y>=44 and c.tooltip_text.begins_with(c.accessibility_name), "Premium API action " + c.accessibility_name)
	var refresh := host.find_child("ApiStatusRefresh",true,false) as Button
	refresh.pressed.emit()
	await settle()
	check(gw.refreshes==1, "Explicit passive health request")
	api._on_status_changed(true,{"agent_online":true})
	check(api.status_label.text.contains("ответ не проверен"), "Health is not inference")
	api.port_box.value=8771
	check(gw.port==8771 and api.url_label.text.contains("8771"), "Port applied while active")
	api._api_create_button.pressed.emit()
	check(gw.created==1 and api.token_output.secret and not api.token_output.text.is_empty(), "Create displays masked synthetic token")
	api._api_reveal_button.pressed.emit()
	check(not api.token_output.secret, "Reveal only by explicit click")
	check(api._api_reveal_button.text.is_empty() and api._api_reveal_button.icon.resource_path.ends_with("/hide.png") and api._api_reveal_button.tooltip_text.begins_with("Скрыть"), "Reveal updates glyph and tooltip")
	api.keys_box.get_child(0).get_child(1).pressed.emit()
	var yes := settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	check(yes!=null and not host.visible and not api._api_revoke_confirm.visible and api.token_output.text.is_empty(), "Inline revoke and secret cleared")
	api._api_revoke_confirm.confirmed.emit()
	api._api_revoke_confirm.canceled.emit()
	api._api_create_button.pressed.emit()
	api.port_box.value=8772
	check(gw.revoked.is_empty() and gw.created==1 and gw.port==8771, "Hidden controls and legacy signals ineffective")
	back.pressed.emit()
	yes.pressed.emit()
	check(host.visible and gw.revoked.is_empty(), "Back cancels and stale confirmation cannot revoke")
	api.keys_box.get_child(1).get_child(1).pressed.emit()
	yes=settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	api._refresh_keys()
	yes.pressed.emit()
	check(gw.revoked.is_empty(), "Refreshed key list invalidates pending operation")
	api.keys_box.get_child(1).get_child(1).pressed.emit()
	yes=settings.popup.find_child("SettingsConfirmationAccept",true,false) as Button
	yes.pressed.emit()
	check(gw.revoked==["second"] and host.visible, "Confirmed current row only")
	api._api_create_button.pressed.emit()
	back.pressed.emit()
	check(api.token_output.text.is_empty() and api.token_output.secret and api._api_copy_button.disabled and api._api_reveal_button.disabled, "Return clears secret")
	refresh.pressed.emit()
	api._api_create_button.pressed.emit()
	await settle()
	check(gw.created==2 and gw.refreshes==1 and api._page_margin.get_parent()==api.popup, "Hidden controls inactive, standalone tree restored")
	await open_api(settings)
	check(api._surface_visible() and api._page_margin.get_parent()!=api.popup, "Reopen one live page")
	gw.list_ok=false
	api._refresh_keys()
	check(api._api_create_button.disabled and api.keys_box.get_child_count()==1, "Unconfirmed key list disables creation")
	back.pressed.emit()
	api.show_api_settings()
	await settle()
	check(api.popup.visible and api._page_close.visible and api._surface_visible(), "Standalone preserved")
	api._close_popup()
	check(not api.popup.visible, "Standalone closes")
	main.queue_free()
	await settle()
	print("QA_API_INLINE=%d FAILED=%d"%[checks,failures])
	quit(0 if failures==0 else 1)
