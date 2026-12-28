extends SceneTree
class FixtureGateway extends AuroraApiGatewayManager:
	var fixture_root: String
	var argv: PackedStringArray
	var calls := 0
	func _ready() -> void: pass
	func _api_root() -> String: return fixture_root
	func _execute_keyctl(_python: String, args: PackedStringArray, output: Array) -> int:
		argv=args
		calls+=1
		output.append('{"keys":[]}')
		return 0
var checks:=0
var failures:=0
func _initialize()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	failures+=int(not ok)
	print(("PASS " if ok else "FAIL ")+label)
func run()->void:
	var g:=FixtureGateway.new()
	root.add_child(g)
	var fixture:=ProjectSettings.globalize_path("user://fixture")
	var profile:=fixture.path_join("profile with space Ю")
	var foreign:=fixture.path_join("foreign data")
	g.fixture_root=fixture.path_join("package/api")
	DirAccess.make_dir_recursive_absolute(profile)
	DirAccess.make_dir_recursive_absolute(foreign)
	var python:=g.fixture_root.path_join(".venv/Scripts/python.exe")
	DirAccess.make_dir_recursive_absolute(python.get_base_dir())
	var f:=FileAccess.open(python,FileAccess.WRITE)
	f.store_string("fixture only")
	f.close()
	OS.set_environment("USERPROFILE",profile)
	OS.set_environment("AURORAFOX_USER_DIR",foreign)
	var expected:=profile.path_join(".aurorafox")
	check(g.bootstrap_key_path()==expected.path_join("api/bootstrap_key.txt"),"bootstrap path matches launcher profile")
	var result:=g.list_keys()
	check(result.get("ok",false) and g.calls==1,"list exactly one execution")
	check(g.argv.size()==8 and g.argv[6]==expected and g.argv[7]=="list","explicit selected profile separate argv")
	check(OS.get_environment("AURORAFOX_USER_DIR")==foreign,"parent environment preserved")
	print("ARGV="+JSON.stringify(Array(g.argv)))
	var before:=g.calls
	for invalid in ["","relative/profile",fixture.path_join("missing")]:
		OS.set_environment("USERPROFILE",invalid)
		result=g.list_keys()
		check(not result.get("ok",false) and g.calls==before,"invalid profile no execution "+str(checks))
		check(g.bootstrap_key_path().is_empty(),"invalid profile no bootstrap "+str(checks))
	OS.set_environment("USERPROFILE",profile)
	result=g.list_keys()
	check(result.get("ok",false) and g.calls==before+1,"profile restored")
	check(g.argv.size()==8 and g.argv[6]==expected,"restored exact profile")
	g.queue_free()
	await process_frame
	print("QA_PROFILE=%d FAILED=%d"%[checks,failures])
	quit(0 if failures==0 else 1)
