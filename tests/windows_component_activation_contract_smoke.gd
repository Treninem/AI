extends SceneTree
const P := preload("res://update/windows_component_plan.gd")
const C := preload("res://update/windows_component_activation_contract.gd")
var checks := 0

func must(value: bool, label: String) -> void:
	checks += 1
	if not value:
		printerr("ACTIVATION_CONTRACT_FAIL ", label)
		quit(37)
		assert(value, label)

func row(p: String, n: int, letter: String) -> Dictionary:
	return {"path": p, "size": n, "sha256": letter.repeat(64)}

func signed(old: Array, target: Array) -> Dictionary:
	return {
		"schema": P.SCHEMA, "base_version": "1.5.0.4", "target_version": "1.5.0.5",
		"target_commit": "a".repeat(40),
		"base_inventory_sha256": P.inventory_sha256(old),
		"target_inventory_sha256": P.inventory_sha256(target),
		"files": target, "overlay": {"size": 228, "sha256": "1".repeat(64)},
	}

func proof(old: Array) -> Dictionary:
	return {"component_capable": true, "reparse_free": true, "version": "1.5.0.4", "files": old}

func stage(target: Array) -> Dictionary:
	return {"ok": true, "phase": "VerifyStaging", "files": target}

func _initialize() -> void:
	var exe := "AuroraFox.exe"
	var model := "core_runtime/engine/core.gguf"
	var added := "ui/new.svg"
	var removed := "ui/old.svg"
	var install_meta := "unins000.dat"
	var settings := "profile/user_settings.json"
	var original := row(exe, 3, "b")
	var replacement := row(exe, 7, "c")
	var core := row(model, 1280000000, "d")
	var obsolete := row(removed, 2, "f")
	var fresh := row(added, 1, "e")
	var old: Array = [original, core, obsolete]
	var new: Array = [replacement, core, fresh]
	var allowed: Array = [exe, added, removed]
	var result := C.prepare(signed(old, new), proof(old), stage(new), allowed, "1.5.0.5")
	must(result.get("ok") and result["operations"].size() == 3, "only signed app files activate")
	must(result["operations"].map(func(x): return x["path"]) == allowed, "no model, uninstaller or local profile in moves")
	must(result["untouched_outside_operations"], "preserve unmanaged files in place")
	must(not C.prepare(signed(old, new), proof(old), stage([replacement, fresh]), allowed, "1.5.0.5")["ok"], "incomplete stage")
	must(not C.prepare(signed(old, new), proof(old), stage(new + [row("extra.dll", 4, "a")]), allowed, "1.5.0.5")["ok"], "staging proof with extras")
	must(not C.prepare(signed(old, new), proof(old), stage(new), [exe, added], "1.5.0.5")["ok"], "deleted path not in app permit")
	for protected in [install_meta, "unins000.exe", settings, model]:
		var modified := new.duplicate()
		if protected == model:
			modified[1] = row(model, 1280000000, "a")
		else:
			modified.append(row(protected, 1, "a"))
		must(not C.prepare(signed(old, modified), proof(old), stage(modified), allowed + [protected], "1.5.0.5")["ok"], "protected path " + protected)
	var collision := new + [row("ui/old.svg/inner.dll", 4, "a")]
	must(not C.prepare(signed(old, collision), proof(old), stage(collision), allowed + ["ui/old.svg/inner.dll"], "1.5.0.5")["ok"], "cross-version file directory transition")
	var elsewhere := [replacement, core, row("UI/new.svg", 1, "e")]
	must(not C.prepare(signed(old, elsewhere), proof(old), stage(elsewhere), [exe, "UI/new.svg", removed], "1.5.0.5")["ok"], "cross-version directory case alias")
	var unchanged := {exe: {"live": original.sha256, "backup": ""}, added: {"live": "", "backup": ""}, removed: {"live": obsolete.sha256, "backup": ""}}
	var recovery := C.rollback(result, unchanged)
	must(recovery["ok"] and recovery["moves"].is_empty(), "before first mutation")
	var after := {exe: {"live": replacement.sha256, "backup": original.sha256}, added: {"live": fresh.sha256, "backup": ""}, removed: {"live": "", "backup": obsolete.sha256}}
	recovery = C.rollback(result, after)
	must(recovery["ok"] and recovery["moves"].size() == 4, "restore replaced and removed; quarantine added")
	must(recovery["moves"].map(func(x): return x["op"]) == ["restore_old_no_clobber", "quarantine_new_no_clobber", "quarantine_new_no_clobber", "restore_old_no_clobber"], "reverse transaction order")
	must(recovery["moves"].map(func(x): return x["path"]) == [removed, added, exe, exe], "explicit paths only")
	after[exe]["live"] = ""
	must(C.rollback(result, after)["moves"].size() == 3, "interrupted between backup and promotion")
	after[exe] = {"live": "0".repeat(64), "backup": original.sha256}
	must(not C.rollback(result, after)["ok"] and not C.rollback(result, after).has("moves"), "unknown live file never overwritten or partially recovered")
	after[exe] = {"live": replacement.sha256, "backup": ""}
	must(not C.rollback(result, after)["ok"], "lost backup freezes")
	after[exe] = {"live": null, "backup": original.sha256}
	must(not C.rollback(result, after)["ok"], "uncertainty is not absence")
	after.erase(added)
	must(not C.rollback(result, after)["ok"], "incomplete observation blocks every move")
	print("WINDOWS_COMPONENT_ACTIVATION_CONTRACT_OK checks=%d managed_operations=3 unmanaged_preserved=true unknown_freezes=true" % checks)
	quit(0)
