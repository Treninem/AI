extends SceneTree

const UPDATE = preload("res://update/update_manager.gd")
const SIZE := 256 * 1024
const CUT := 160 * 1024
const SECOND_CUT := 220 * 1024

class FixtureManager extends UPDATE:
	func _ready() -> void:
		pass

	func _update_part_url_allowed(url: String) -> bool:
		return url.begins_with("http://127.0.0.1:")

	func _part_timeout_seconds(_bytes: int) -> float:
		return 4.0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var manager := FixtureManager.new()
	root.add_child(manager)
	var url := "http://127.0.0.1:%s/part" % OS.get_environment("TRENVOQ_UPDATE_FIXTURE_PORT")
	var digest := OS.get_environment("TRENVOQ_UPDATE_FIXTURE_SHA256")
	var path := ProjectSettings.globalize_path("user://fixture.part")
	var received: Array[int] = []
	var on_bytes := func(bytes: int): received.append(bytes)
	var first := await manager._download_part_once(url, SIZE, path, on_bytes)
	var first_progress_ok: bool = not received.is_empty() and received.front() == 0 and received.back() == CUT
	received.clear()
	var first_size := FileAccess.get_file_as_bytes(path).size()
	var interrupted_range := await manager._download_part_once(url, SIZE, path, on_bytes)
	var second_progress_ok: bool = not received.is_empty() and received.front() == CUT and received.back() == SECOND_CUT
	received.clear()
	var second_size := FileAccess.get_file_as_bytes(path).size()
	var rejected := await manager._download_part_once(url, SIZE, path, on_bytes)
	var reject_progress_ok := received.is_empty()
	var unchanged_size := FileAccess.get_file_as_bytes(path).size()
	var finished := await manager._download_part_once(url, SIZE, path, on_bytes)
	var final_progress_ok: bool = not received.is_empty() and received.front() == SECOND_CUT and received.back() == SIZE
	var verified := manager._verified_file(path, SIZE, digest)
	var ok: bool = not first.ok and first_size == CUT and not interrupted_range.ok and second_size == SECOND_CUT
	ok = ok and first_progress_ok and second_progress_ok and reject_progress_ok and final_progress_ok
	ok = ok and not rejected.ok and unchanged_size == SECOND_CUT and finished.ok and finished.get("resumed_from", -1) == SECOND_CUT and verified
	for percent in range(1, 100):
		var sweep_url := "http://127.0.0.1:%s/sweep/%d" % [OS.get_environment("TRENVOQ_UPDATE_FIXTURE_PORT"), percent]
		var sweep_path := path + ".sweep"
		if FileAccess.file_exists(sweep_path):
			DirAccess.remove_absolute(sweep_path)
		var aborted := await manager._download_part_once(sweep_url, SIZE, sweep_path)
		var offset := FileAccess.get_file_as_bytes(sweep_path).size()
		var replay := await manager._download_part_once(sweep_url, SIZE, sweep_path)
		if aborted.ok or offset != floori(SIZE * percent / 100.0) or not replay.ok or replay.get("resumed_from", -1) != offset or not manager._verified_file(sweep_path, SIZE, digest):
			push_error("Resume sweep failed: percent=%d partial=%d result=%s" % [percent, offset, replay])
			ok = false
			break
	if ok:
		print("TRENVOQ_UPDATE_NETWORK_RESUME_OK offsets=%d,%d bytes=%d sha256=true invalid_range_rejected=true sweep=1..99" % [first_size, second_size, SIZE])
	else:
		push_error("Network resume failed: first=%s/%d retry=%s/%d reject=%s/%d finished=%s sha256=%s" % [first, first_size, interrupted_range, second_size, rejected, unchanged_size, finished, verified])
	manager.queue_free()
	await process_frame
	quit(0 if ok else 1)
