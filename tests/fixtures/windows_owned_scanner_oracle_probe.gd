extends SceneTree
const Probe = preload("res://probe.gd")
func _initialize() -> void:
	var a := "a".repeat(64)
	var b := "b".repeat(64)
	var c := "c".repeat(64)
	var legacy: Array = [{"path":"AuroraFox.exe","state":"present","sha256":a,"size":42},
		{"path":"api/install_api.ps1","state":"missing"},{"path":"computer/install_computer.ps1","state":"missing"}]
	var managed: Array = legacy.duplicate(true)
	managed[1].merge({"state":"present","size":9,"sha256":b},true)
	managed[2].merge({"state":"present","size":11,"sha256":c},true)
	var target: Variant = JSON.parse_string(JSON.stringify({"windows_managed":{"managed_files":managed}}))
	var wrong: Array = managed.duplicate(true)
	wrong[2]["sha256"] = b
	var short_aux: Array = managed.duplicate(true)
	short_aux[1]["size"] = 8
	var malformed: Dictionary = target.duplicate(true)
	malformed["windows_managed"]["managed_files"][2]["path"] = "api/install_api.ps1"
	var ok := Probe._scanner_issue(legacy,a,42,false,null).is_empty() and Probe._scanner_issue(managed,a,42,true,target).is_empty()
	ok = ok and not Probe._scanner_issue(managed,a,42,false,null).is_empty()
	ok = ok and not Probe._scanner_issue(legacy,a,42,true,target).is_empty()
	ok = ok and not Probe._scanner_issue(wrong,a,42,true,target).is_empty()
	ok = ok and not Probe._scanner_issue(short_aux,a,42,true,target).is_empty()
	ok = ok and not Probe._scanner_issue(managed,a,42,true,malformed).is_empty()
	ok = ok and not Probe._scanner_issue(managed,b,42,true,target).is_empty()
	if ok:
		print("TRENVOQ_WINDOWS_FIXTURE_SCANNER_ORACLE_OK positive=2 negative=6")
	quit(0 if ok else 1)
