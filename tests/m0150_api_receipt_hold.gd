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
	# Valid list row must disappear synchronously before deferred free after invalid refresh.
	gw.responses.assign([response({"keys":[rec()]})])
	overlay._refresh_keys()
	var old: Node=overlay.keys_box.get_child(0)
	gw.responses.assign([response({})])
	overlay._refresh_keys()
	check(old.get_parent()==null and overlay._api_create_button.disabled and overlay.keys_box.get_child_count()==1,"stale revoke row detached immediately")
	overlay.queue_free()
	gw.queue_free()
	await settle()
	print("QA_KEYCTL=%d FAILED=%d"%[count,failed])
	quit(0 if failed==0 else 1)
