extends SceneTree

var failures := 0
var checks := 0
func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var u := AuroraUpdateManager.new()
	var path := AuroraUpdateManager.SETTINGS_PATH
	# This test is intentionally run only under a disposable XDG user directory.
	if OS.get_environment("TRENVOQ_INTERVAL_ISOLATED") != "1":
		u.free()
		quit(99)
		return
	check(u._normalized_interval_minutes({}) == 60, "default minutes")
	check(u._normalized_interval_minutes({"check_interval_hours": 2}) == 120, "legacy hours")
	check(u._normalized_interval_minutes({"check_interval_hours": 168}) == 10080, "max legacy")
	check(u._normalized_interval_minutes({"check_interval_hours": 2, "check_interval_minutes": 3}) == 3, "minutes win")
	check(u._normalized_interval_minutes({"check_interval_hours": 2, "check_interval_minutes": "bad"}) == 120, "malformed minutes")
	check(u._normalized_interval_minutes({"check_interval_minutes": -10}) == 1, "min clamp")
	check(u._normalized_interval_minutes({"check_interval_minutes": 999999}) == 10080, "max clamp")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		u.free()
		quit(98)
		return
	f.store_string(JSON.stringify({"auto_check": false, "auto_download": false, "auto_apply": false, "check_interval_hours": 2, "last_check_unix": 1000.0}))
	f.close()
	u._load_settings()
	check(u._check_interval_seconds() == 7200, "legacy settings loaded")
	check(not u.settings.auto_check and not u.settings.auto_download and not u.settings.auto_apply, "legacy opt outs preserved")
	u.set_check_interval_minutes(3)
	check(u._check_interval_seconds() == 180, "3 minutes configured")
	check(int(u.settings.check_interval_hours) == 1, "legacy rollback interval")
	var r := AuroraUpdateManager.new()
	r._load_settings()
	check(r._check_interval_seconds() == 180, "minutes persisted across restart")
	check(not r.settings.auto_check and not r.settings.auto_download and not r.settings.auto_apply, "opt outs after restart")
	check(not r._automatic_check_due(1180.0), "opt out honored")
	r.settings.auto_check = true
	check(not r._automatic_check_due(1179.0), "not due at 179s")
	check(r._automatic_check_due(1180.0), "due at 180s")
	r.checking = true
	check(not r._automatic_check_due(1180.0), "checking blocks duplicate")
	r.checking = false
	r.downloading = true
	check(not r._automatic_check_due(1180.0), "download blocks duplicate")
	r.downloading = false
	r._sidebar_update_busy = true
	check(not r._automatic_check_due(1180.0), "sidebar blocks duplicate")
	r._sidebar_update_busy = false
	r._next_retry_unix = 1300.0
	check(not r._automatic_check_due(1299.0), "retry backoff")
	check(r._automatic_check_due(1300.0), "retry resumes")
	u.free()
	r.free()
	print("update interval checks: ", checks - failures, "/", checks)
	quit(0 if failures == 0 else 1)
