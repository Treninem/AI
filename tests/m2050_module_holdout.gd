extends SceneTree
const Operation = preload("res://scripts/trenvoq_module_setup_operation.gd")
var checks := 0
var failures := 0
func _initialize() -> void: _run.call_deferred()
func check(label: String, ok: bool) -> void:
	checks += 1
	if not ok: failures += 1
	print("CHECK ", label, " ", "PASS" if ok else "FAIL")
func run_pid(_args: PackedStringArray) -> int: return 12345
func still_running(_pid: int) -> bool: return true
func now_dead(_pid: int) -> bool: return false
func _run() -> void:
	var a = Operation.new()
	var b = Operation.new()
	a.begin_verify()
	check("unclaimed verify refused",a.phase == "idle" and not Operation.any_busy())
	a.finish(true,"not a test")
	check("unclaimed success refused",a.phase == "idle" and a.progress == 0)
	check("unclaimed install refused",not a.begin_install("user://m2050holdout","fixture.ps1",PackedStringArray(),run_pid))
	check("fresh reserve",a.claim())
	a.cancel()
	check("cancel before launch terminal",a.phase == "cancelled" and not Operation.any_busy() and a.pid == 0)
	check("cancelled reservation cannot launch",not a.begin_install("user://m2050holdout","fixture.ps1",PackedStringArray(),run_pid))
	check("next reservation",b.claim())
	check("invalid PID type fails cleanly",not b.begin_install("user://m2050holdout","fixture.ps1",PackedStringArray(),func(_args): return {"pid":12345}) and b.phase == "error" and not Operation.any_busy())
	check("missing installer failure releases",b.claim() and not b.begin_install("user://m2050holdout","",PackedStringArray(),run_pid) and b.phase == "error" and not Operation.any_busy())
	check("subsequent real reservation",a.claim() and a.begin_install("user://m2050holdout","fixture.ps1",PackedStringArray(),run_pid))
	a.begin_verify()
	check("verify cannot skip live install",a.phase == "install" and a.progress == 0)
	a.deadline = 0
	check("timeout holds active child",a.poll(still_running) == "" and a.cancel_requested and a.phase == "stopping" and FileAccess.file_exists(a.cancel_path) and not b.claim())
	check("one negative poll is not exit",a.poll(now_dead) == "" and a.pid > 0)
	check("positive poll resets settle",a.poll(still_running) == "" and a.dead_polls == 0)
	for i in 3: a.poll(now_dead)
	check("cancel settles without green",a.phase == "cancelled" and a.pid == 0 and not Operation.any_busy())
	check("new module now allowed",b.claim())
	b.begin_verify()
	b.finish(true,"fixture")
	check("valid probe green",b.phase == "ready" and b.progress == 100 and not Operation.any_busy())
	print("M2050_HOLDOUT checks=",checks," failed=",failures)
	quit(0 if failures == 0 else 1)
