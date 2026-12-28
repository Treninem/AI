extends SceneTree
class FixtureGateway extends AuroraApiGatewayManager:
	var fixture_root: String
	var launches:=0
	var last_python:=""
	var last_argv:=PackedStringArray()
	func _ready()->void: pass
	func _api_root()->String: return fixture_root
	func _execute_keyctl(python:String, argv:PackedStringArray, output:Array)->int:
		launches+=1
		last_python=python
		last_argv=argv
		output.append('{"keys":[]}')
		return 0
var checks:=0
var failures:=0
const FILES:=["__init__.py","server.py","keyctl.py","start_api.ps1","install_api.ps1","requirements.txt"]
func _initialize()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	print(("PASS " if ok else "FAIL ")+label)
	if not ok: failures+=1
func touch(p:String)->void:
	DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	var f:=FileAccess.open(p,FileAccess.WRITE)
	f.store_string("fixture only")
	f.close()
func layout(p:String)->void:
	for name in FILES: touch(p.path_join(name))
func run()->void:
	var g:=FixtureGateway.new()
	root.add_child(g)
	var base:=ProjectSettings.globalize_path("user://fixture корень")
	var packaged:=base.path_join("installed app/api")
	var dev:=base.path_join("dev project/api")
	var absent:=base.path_join("no exe/api")
	var incomplete:=base.path_join("partial app/api")
	var stale:=base.path_join("obsolete app/api")
	layout(packaged)
	layout(dev)
	layout(incomplete)
	DirAccess.remove_absolute(incomplete.path_join("keyctl.py"))
	touch(stale.path_join("app.py"))
	check(g._resolve_api_root(packaged,dev,false)==packaged,"packaged exact server marker wins")
	check(g._resolve_api_root(packaged,dev,true)==packaged,"packaged wins even in editor")
	check(g._resolve_api_root(absent,dev,true)==dev,"editor source fallback")
	check(g._resolve_api_root(absent,dev,false).is_empty(),"export never falls back to source")
	check(g._resolve_api_root(incomplete,dev,false).is_empty(),"partial package refuses")
	check(g._resolve_api_root(incomplete,dev,true).is_empty(),"partial package does not mask with editor source")
	check(g._resolve_api_root(stale,dev,false).is_empty(),"obsolete app.py alone refuses")
	check(g._resolve_api_root(absent,stale,true).is_empty(),"incomplete source refuses")
	check(g._resolve_api_root("relative/api",dev,false).is_empty(),"relative package refuses")
	g.fixture_root=packaged
	var fake_python:=packaged.path_join(".venv/Scripts/python.exe")
	var start:=g.launches
	var result:=g.list_keys()
	check(not result.get("ok",false) and g.launches==start,"missing runtime no dispatch")
	touch(fake_python)
	result=g.list_keys()
	check(result.get("ok",false) and g.launches==start+1,"one exact keyctl dispatch")
	check(g.last_python==fake_python,"selected package interpreter")
	var argv:=g.last_argv
	check(argv.size()==8 and argv[0]=="-I" and argv[1]=="-X" and argv[2]=="utf8" and argv[3]=="-c","isolated explicit Python invocation")
	var parent:="NONE"
	if argv.size()>=7: parent=argv[5]
	check(parent==packaged.get_base_dir(),"exact app root passed separately")
	var args:=["create","Имя с пробелами и кавычкой \"","--scopes","chat"]
	var argv2:=g._keyctl_argv(packaged,Array(args,TYPE_STRING,"",null),g._api_user_root())
	check(argv2.size()>=args.size() and Array(argv2).slice(argv2.size()-args.size())==args,"arguments untouched as separate strings")
	# Preserve command for independent Python replay; fixture roots are normalized there.
	print("ARGV="+JSON.stringify(Array(argv2)))
	g.fixture_root=""
	g.launches=0
	result=g.list_keys()
	check(not result.get("ok",false) and g.launches==0,"empty root no dispatch")
	g.queue_free()
	await process_frame
	print("QA_LAYOUT=%d FAILED=%d"%[checks,failures])
	quit(0 if failures==0 else 1)
