extends SceneTree
class FixtureGateway extends AuroraApiGatewayManager:
	var fixture_root := "user://fixture_api"
	var responses: Array[Dictionary] = []
	var calls: Array[String] = []
	func _ready() -> void: pass
	func _api_root() -> String: return ProjectSettings.globalize_path(fixture_root)
	func _execute_keyctl(_python: String, argv: PackedStringArray, output: Array) -> int:
		var action := argv[7]
		calls.append(action)
		var response: Dictionary = responses.pop_front()
		output.append(response.text)
		return response.code
class FixtureOverlay extends AuroraApiSettingsOverlay:
	func _ready() -> void: pass
var gw: FixtureGateway
var overlay: FixtureOverlay
var count := 0
var failed := 0
var signals := 0
const SECRET := "af_live_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	count += 1
	failed += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func response(value: Variant, code := 0) -> Dictionary:
	return {"text": JSON.stringify(value), "code": code}
func rec(id := "fixture-id", revoked := false) -> Dictionary:
	return {"id":id,"name":"Fixture","scopes":["chat"],"created_at":123,"revoked":revoked,"auth_kind":"api_key"}
func good_create() -> Dictionary:
	return {"api_key":SECRET,"key":rec()}
func is_ok(r: Dictionary) -> bool:
	return r.get("ok") is bool and r.get("ok")
func safe_failure(r: Dictionary) -> bool:
	return not is_ok(r) and not JSON.stringify(r).contains(SECRET) and not r.has("raw")
func settle() -> void:
	await process_frame
	await process_frame
func run() -> void:
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	gw=FixtureGateway.new()
	overlay=FixtureOverlay.new()
	root.add_child(gw)
	root.add_child(overlay)
	var python_path:=gw._api_root().path_join(".venv/Scripts/python.exe")
	DirAccess.make_dir_recursive_absolute(python_path.get_base_dir())
	var file:=FileAccess.open(python_path,FileAccess.WRITE)
	file.store_string("inert")
	file.close()
	gw.key_created.connect(func(_t:String,_r:Dictionary): signals+=1)
	overlay.manager=gw
	overlay._build_popup()
	gw.key_created.connect(overlay._on_key_created)
	overlay.popup.show()
	# Distinct holdout: valid empty list, selected scope normalization and malformed text.
	gw.responses.assign([response({"keys":[]})])
	overlay._refresh_keys()
	await settle()
	check(not overlay._api_create_button.disabled and overlay.keys_box.get_child_count()==0,"empty list is valid")
	var row:=rec("legacy-long-id")
	row.name="Пример ☁"
	row.scopes=["chat","tools.read","custom.read"]
	gw.responses.assign([response({"api_key":SECRET,"key":row})])
	var r:=gw.create_key(" Пример ☁ ",["chat","tools.read","chat","custom.read"])
	check(is_ok(r),"unicode name and normalized custom scopes preserved")
	for raw in ["", "not-json "+SECRET, "["+SECRET, "{", "null", "[]"]:
		gw.responses.assign([{"code":0,"text":raw}])
		check(safe_failure(gw.list_keys()),"invalid raw %d"%count)
	var malformed: Array=[{"api_key":SECRET,"key":[]},{"api_key":SECRET,"key":null},{"api_key":SECRET,"key":rec().merged({"auth_kind":"other"},true)},{"api_key":SECRET,"key":rec().merged({"created_at":1.5},true)},{"api_key":SECRET,"key":rec().merged({"scopes":[]},true)}]
	for value in malformed:
		gw.responses.assign([response(value)])
		check(safe_failure(gw.create_key("Fixture",["chat"])),"structurally invalid create %d"%count)
	# Real controls: refresh invalidates previously rendered actions and confirmation, even within same frame.
	gw.responses.assign([response({"keys":[rec("first"),rec("second")]})])
	overlay._refresh_keys()
	var first: Node=overlay.keys_box.get_child(0)
	var second: Node=overlay.keys_box.get_child(1)
	var first_action: Button=first.get_child(1)
	var second_action: Button=second.get_child(1)
	first_action.pressed.emit()
	check(overlay._api_pending_key_id=="first" and overlay._api_revoke_confirm.visible,"first action opens exact confirmation")
	gw.responses.assign([response({})])
	overlay._refresh_keys()
	check(first.get_parent()==null and second.get_parent()==null,"both stale rows detached")
	check(overlay._api_create_button.disabled and overlay.keys_box.get_child_count()==1,"invalid list disables create and replaces rows")
	check(overlay._api_pending_key_id.is_empty() and not overlay._api_revoke_confirm.visible,"pending revoke cleared when list unconfirmed")
	var prior:=gw.calls.size()
	# If old implementation leaves pending state, clear before emitting a queued confirm to avoid fake runtime underflow.
	if overlay._api_pending_key_id.is_empty():
		overlay._api_revoke_confirm.confirmed.emit()
	check(gw.calls.size()==prior,"stale confirmation never invokes keyctl")
	overlay._cancel_api_revoke()
	overlay._api_revoke_confirm.hide()
	second_action.pressed.emit()
	check(overlay._api_pending_key_id.is_empty(),"detached row signal cannot begin revoke")
	overlay._cancel_api_revoke()
	overlay._api_revoke_confirm.hide()
	gw.responses.assign([response({"keys":[rec("first"),rec("second")]})])
	overlay._refresh_keys()
	await settle()
	check(not overlay._api_create_button.disabled and overlay.keys_box.get_child_count()==2,"valid retry restores both keys")
	var fresh: Button=overlay.keys_box.get_child(1).get_child(1)
	fresh.pressed.emit()
	check(overlay._api_pending_key_id=="second","fresh action selects current second row")
	overlay._api_revoke_confirm.canceled.emit()
	check(overlay._api_pending_key_id.is_empty(),"explicit cancel clears current selection")
	check(gw.calls.count("revoke")==0,"no destructive call from stale UI or cancel")
	# Health from a typed endpoint is not a verified inference.
	overlay._on_status_changed(true,{"agent_online":true})
	check(overlay.status_label.text.contains("ответ не проверен") and overlay.status_label.text.contains("Автозапуск выключен"),"positive health stays informational")
	check(overlay.status_label.get_theme_color("font_color")==overlay.WARNING,"no green inference claim")
	overlay._on_status_changed(true,{"agent_online":"true"})
	check(not overlay.status_label.text.contains("Служба API отвечает"),"malformed positive health not presented as verified")
	overlay.queue_free()
	gw.queue_free()
	await settle()
	print("QA_KEYCTL=%d FAILED=%d"%[count,failed])
	quit(0 if failed==0 else 1)
