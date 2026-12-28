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
	var valid := response({"keys":[rec(),rec("other",true)]})
	var list_bad: Array = [
		{}, {"keys":"broken"}, {"keys":[null]}, {"keys":[{}]},
		{"keys":[rec(),rec()]}, {"keys":[rec().merged({"revoked":"false"},true)]},
		{"keys":[rec().merged({"scopes":["chat",1]},true)]},
		{"keys":[rec().merged({"token_hash":SECRET},true)]},
		{"keys":[rec()],"api_key":SECRET}, {"keys":[rec().merged({"created_at":-1},true)]}
	]
	for i in range(list_bad.size()):
		gw.responses.assign([response(list_bad[i])])
		check(safe_failure(gw.list_keys()),"list malformed %d"%i)
	gw.responses.assign([valid])
	var value:=gw.list_keys()
	check(is_ok(value) and value.get("data",{}).get("keys",[]).size()==2,"list valid incl legacy id")
	check(not value.has("raw"),"list no raw")
	var create_bad: Array = [
		{}, {"api_key":123,"key":rec()}, {"api_key":"", "key":rec()},
		{"api_key":SECRET,"key":rec().merged({"revoked":true},true)},
		{"api_key":SECRET,"key":rec().merged({"scopes":["*"]},true)},
		{"api_key":SECRET,"key":rec().merged({"name":"Other"},true)},
		{"api_key":SECRET,"key":rec(),"raw":SECRET},
		{"api_key":"not-a-token","key":rec()}
	]
	for i in range(create_bad.size()):
		var seen := signals
		gw.responses.assign([response(create_bad[i])])
		var r:=gw.create_key("Fixture",["chat"])
		check(safe_failure(r) and signals==seen,"create malformed %d"%i)
	gw.responses.assign([response(good_create())])
	var before := signals
	value=gw.create_key("Fixture",["chat"])
	check(is_ok(value) and signals==before+1 and not value.has("raw"),"create valid exactly one signal no raw")
	for item in [{"revoked":false,"key_id":"fixture-id"},{"revoked":true,"key_id":"other"},{"revoked":"true","key_id":"fixture-id"},{"revoked":true,"key_id":"fixture-id","api_key":SECRET},{}]:
		gw.responses.assign([response(item)])
		check(safe_failure(gw.revoke_key("fixture-id")),"revoke malformed "+str(count))
	gw.responses.assign([response({"revoked":true,"key_id":"fixture-id"})])
	check(is_ok(gw.revoke_key("fixture-id")),"revoke valid")
	for action in ["list","create","revoke"]:
		gw.responses.assign([{"code":2,"text":SECRET}])
		var r: Dictionary
		match action:
			"list": r=gw.list_keys()
			"create": r=gw.create_key("Fixture",["chat"])
			"revoke": r=gw.revoke_key("fixture-id")
		check(safe_failure(r),"stderr redacted "+action)
	# Exercise actual overlay with safe malformed envelope (no direct type crash on baseline).
	gw.responses.assign([response({})])
	overlay._refresh_keys()
	await settle()
	check(overlay._api_create_button.disabled,"malformed list disables creation")
	gw.responses.assign([valid])
	overlay._refresh_keys()
	await settle()
	check(not overlay._api_create_button.disabled and overlay.keys_box.get_child_count()==2,"valid list enables create and renders two rows")
	overlay.key_name.text="Fixture"
	# UI always sends default scopes (not one chat scope).
	var default_rec:=rec()
	default_rec.scopes=["chat","conversations.read","feedback","files","memory.read","memory.write","models.read","tools.read"]
	gw.responses.assign([response({"api_key":SECRET,"key":default_rec}),valid])
	overlay._api_create_button.pressed.emit()
	await settle()
	check(overlay.token_output.text==SECRET and overlay.token_output.secret and not overlay._api_copy_button.disabled,"UI successful create masks token")
	gw.responses.assign([response({"api_key":SECRET,"key":default_rec.merged({"revoked":true},true)}),valid])
	overlay._api_create_button.pressed.emit()
	await settle()
	check(overlay.token_output.text.is_empty() and overlay._api_copy_button.disabled and overlay.status_label.text.contains("Не удалось"),"UI invalid create clears token")
	overlay._api_pending_key_id="fixture-id"
	gw.responses.assign([response({"revoked":false,"key_id":"fixture-id"}),valid])
	overlay._confirm_api_revoke()
	check(overlay.status_label.text.contains("Не удалось"),"UI false revoke not success")
	overlay._api_pending_key_id="fixture-id"
	gw.responses.assign([response({"revoked":true,"key_id":"fixture-id"}),valid])
	overlay._confirm_api_revoke()
	check(overlay.status_label.text=="Ключ отозван.","UI confirmed revoke success")
	overlay._close_popup()
	check(overlay.token_output.text.is_empty() and overlay._api_copy_button.disabled,"UI close clears token")
	overlay.queue_free()
	gw.queue_free()
	await settle()
	print("QA_KEYCTL=%d FAILED=%d"%[count,failed])
	quit(0 if failed==0 else 1)
