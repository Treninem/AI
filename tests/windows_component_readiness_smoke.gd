extends SceneTree
const Readiness = preload("res://update/windows_component_readiness.gd")

func _initialize() -> void:
	var exe := "C:/Users/Test User/AppData/Local/Programs/TRENVOQ AI/AuroraFox.exe"
	var nonce := "a".repeat(64)
	var ver := "1.5.0.5"
	var args := PackedStringArray(["--trenvoq-component-ready", ver, nonce])
	var claim := Readiness.claim_path(args, ver, exe)
	var d := {"manifest": "b".repeat(64), "base": "1.5.0.4", "target": ver, "nonce": nonce,
		"old": "2:" + "c".repeat(64), "new": "3:" + "d".repeat(64), "live": exe.replace("/", "\\"),
		"stage": "C:\\Users\\Test User\\AppData\\Local\\Programs\\.trenvoq-staging-xxx\\AuroraFox.exe"}
	var prefix := "C:/Users/Test User/AppData/Local/Programs/.tq-upd-"
	var ok := not claim.is_empty() and str(claim.get("receipt", "")).begins_with(prefix)
	ok = ok and str(claim.get("receipt", "")).ends_with("/r-" + nonce.substr(0, 32) + ".ok")
	ok = ok and Readiness.matches_record(claim, JSON.stringify(d))
	ok = ok and not Readiness.matches_record(claim, JSON.stringify(d.merged({"nonce": "2".repeat(64)}, true)))
	ok = ok and not Readiness.matches_record(claim, JSON.stringify(d.merged({"live": "D:/wrong/AuroraFox.exe"}, true)))
	ok = ok and not Readiness.matches_record(claim, JSON.stringify(d.merged({"target": "1.5.0.6"}, true)))
	ok = ok and Readiness.claim_path(args, "1.5.0.4", exe).is_empty()
	ok = ok and Readiness.claim_path(args + PackedStringArray(["C:/unrelated.txt"]), ver, exe).is_empty()
	var second := Readiness.claim_path(args + PackedStringArray(["generation-0001"]), ver, exe)
	ok = ok and str(second.get("receipt", "")).ends_with("/generation-0001/r-" + nonce.substr(0, 32) + ".ok")
	ok = ok and Readiness.claim_path(args + PackedStringArray(["generation-0009"]), ver, exe).is_empty()
	ok = ok and Readiness.claim_path(args, ver, "C:/wrong.exe").is_empty()
	if ok:
		print("WINDOWS_COMPONENT_READINESS_CLAIM_OK")
	else:
		printerr("WINDOWS_COMPONENT_READINESS_CLAIM_FAIL")
	quit(0 if ok else 1)
