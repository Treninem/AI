extends SceneTree
const STORE=preload("res://scripts/chat_store.gd")
var failed := false
func check(ok: bool,label: String) -> void:
	if not ok:
		failed = true
		push_error(label)
func _initialize()->void: _run.call_deferred()
func _run()->void:
	if FileAccess.file_exists(STORE.SAVE_PATH):
		push_error("Fresh disposable profile required")
		quit(2)
		return
	var first:=STORE.new()
	var id:=first.create_chat()
	first.add_message("user","Исходное")
	first.save_all()
	var other:=STORE.new()
	other.load_all()
	first.add_message("user","НОВОЕ_ИЗ_ПЕРВОГО_ОКНА")
	first.save_all()
	other.add_message("user","НОВОЕ_ИЗ_ВТОРОГО_ОКНА")
	other.save_all()
	var current:=FileAccess.get_file_as_string(STORE.SAVE_PATH)
	var recovered := false
	var directory := ProjectSettings.globalize_path("user://")
	for name in DirAccess.get_files_at(directory):
		if name.begins_with("aurorafox_chats.json.conflict-") and name.ends_with(".json") and FileAccess.get_file_as_string(directory.path_join(name)).contains("НОВОЕ_ИЗ_ВТОРОГО_ОКНА"):
			recovered = true
	check(current.contains("НОВОЕ_ИЗ_ПЕРВОГО_ОКНА") and not current.contains("НОВОЕ_ИЗ_ВТОРОГО_ОКНА") and recovered and not other.storage_error.is_empty(),"Stale writer replaced committed history or lost local changes")
	print("BROAD_CONCURRENT first_preserved=true second_saved_separately=",recovered)
	var claim_dir:=ProjectSettings.globalize_path(STORE.SAVE_PATH+".writers").path_join("%d-fixture"%OS.get_process_id())
	DirAccess.make_dir_absolute(claim_dir)
	first.add_message("user","КОНФЛИКТ_ОДНОВРЕМЕННОЙ_ЗАПИСИ")
	first.save_all()
	check(FileAccess.get_file_as_string(STORE.SAVE_PATH)==current and not first.storage_error.is_empty(),"Simultaneous writer exclusion failed")
	DirAccess.remove_absolute(claim_dir)
	first.save_all()
	check(FileAccess.get_file_as_string(STORE.SAVE_PATH).contains("КОНФЛИКТ_ОДНОВРЕМЕННОЙ_ЗАПИСИ") and first.storage_error.is_empty(),"Healthy writer failed to resume")
	# Spawn only a disposable sleeping fixture to verify cross-process
	# liveness on each host. No other process is touched.
	var pid := -1
	if OS.get_name()=="Windows":
		pid=OS.create_process("powershell.exe",PackedStringArray(["-NoProfile","-NonInteractive","-Command","Start-Sleep -Seconds 15"]),false)
	elif OS.get_name()=="Linux":
		pid=OS.create_process("sleep",PackedStringArray(["15"]),false)
	if pid>0:
		var other_claim := ProjectSettings.globalize_path(STORE.SAVE_PATH+".writers").path_join("%d-fixture"%pid)
		check(DirAccess.make_dir_absolute(other_claim)==OK and first.call("_history_writer_running",pid),"Live independent writer PID not detected")
		var before_other := FileAccess.get_file_as_string(STORE.SAVE_PATH)
		first.add_message("user","ДОПОЛНИТЕЛЬНАЯ_ЗАПИСЬ")
		first.save_all()
		check(FileAccess.get_file_as_string(STORE.SAVE_PATH)==before_other and not first.storage_error.is_empty(),"Independent live writer did not block save")
		OS.kill(pid)
		DirAccess.remove_absolute(other_claim)
		first.save_all()
		check(first.storage_error.is_empty(),"Save did not resume after independent claim release")
	else:
		check(false,"Could not start independent disposable writer fixture")
	other.free()
	first.free()
	# Size and elapsed time only: synthetic history, no model or rendering.
	var big:=STORE.new()
	big.load_all()
	var active:=big.active_chat_id
	var msg := "Синтетический длинный текст для проверки записи, без модели. ".repeat(12)
	for i in range(10000):
		big.add_message("assistant","%05d "%i+msg,[],{},active)
	var t:=Time.get_ticks_msec()
	big.save_all()
	var elapsed:=Time.get_ticks_msec()-t
	var bytes:=FileAccess.get_file_as_bytes(STORE.SAVE_PATH).size()
	print("BROAD_BIG_HISTORY messages=",big.get_active_chat().messages.size()," save_ms=",elapsed," bytes=",bytes," error=",big.storage_error)
	check(big.storage_error.is_empty() and big.get_active_chat().messages.size()>=10000,"Large history fixture lost data")
	big.free()
	if not failed: print("TRENVOQ_STORAGE_CONCURRENCY_REGRESSION_OK")
	quit(1 if failed else 0)
