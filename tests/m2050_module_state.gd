extends SceneTree

const Operation = preload("res://scripts/trenvoq_module_setup_operation.gd")
var checks := 0
var failures := 0
var launches := 0
var alive := true
func _initialize() -> void: _run.call_deferred()
func check(label: String, ok: bool) -> void:
	checks += 1
	if not ok: failures += 1
	print("CHECK ", label, " ", "PASS" if ok else "FAIL")
func launch(_args: PackedStringArray) -> int:
	launches += 1
	return 12345 + launches
func running(_pid: int) -> bool: return alive
func write_state(op: RefCounted, stage: String, progress: int) -> void:
	var f := FileAccess.open(op.attempt, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"stage":stage,"progress":progress,"message":"fixture"}))
		f.close()
func settle(op: RefCounted) -> String:
	alive = false
	var result := ""
	for i in 3: result = op.poll(running)
	return result
func _run() -> void:
	var first = Operation.new()
	var second = Operation.new()
	check("claim accepted",first.claim())
	check("claim reserves immediately", first.busy() and Operation.any_busy())
	check("duplicate claim refused",not first.claim())
	check("other module refused before launch",not second.claim())
	check("launch once",first.begin_install("user://m2050", "fixture.ps1", PackedStringArray(),launch) and launches == 1)
	var old_attempt: String = first.attempt
	var old_pid: int = first.pid
	check("duplicate launch refused",not first.begin_install("user://m2050", "fixture.ps1", PackedStringArray(),launch) and launches == 1 and first.pid == old_pid and first.attempt == old_attempt)
	check("other module refused while installing",not second.claim())
	write_state(first,"ready",100)
	check("ready while alive is not verified",first.poll(running) == "" and first.progress < 100 and first.busy())
	check("terminal call cannot abandon child",(func(): first.finish(true,"fixture"); return first.pid > 0 and first.busy()).call())
	check("dead child initiates verify",settle(first) == "verify" and first.progress == 90)
	check("other module refused while verifying",not second.claim())
	first.cancel()
	check("cancel during verify keeps admission", first.busy() and not second.claim())
	first.finish(true,"fixture")
	check("cancelled probe not green",first.phase == "cancelled" and first.progress < 100 and not Operation.any_busy())
	check("subsequent reservation fresh",first.claim() and first.progress == 0 and first.attempt.is_empty() and first.cancel_path.is_empty())
	first.begin_verify()
	first.finish(true,"fixture")
	check("verified 100 only",first.phase == "ready" and first.progress == 100 and not Operation.any_busy())
	first.finish(false,"late fixture")
	check("late terminal ignored",first.phase == "ready" and first.progress == 100)
	check("other module can now claim",second.claim())
	second.begin_verify()
	second.finish(false,"fixture")
	check("verification error not green",second.phase == "error" and second.progress < 100 and not Operation.any_busy())
	print("M2050 checks=",checks," failed=",failures)
	quit(0 if failures == 0 else 1)
