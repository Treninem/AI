extends SceneTree

class ControlledImprover extends SelfImprover:
	signal release_fixture
	var body_calls := 0
	var crossed := false
	func _run_mutation_body(_goal: String, _count: int, epoch: int) -> Dictionary:
		body_calls += 1
		await release_fixture
		if not await _mutation_boundary(epoch, "fixture_boundary"):
			return _stopped_result()
		crossed = true
		return {"ok": true}

var job := ControlledImprover.new()
var result: Dictionary
var completion_count := 0
var checks := 0

func _init() -> void:
	call_deferred("_run")

func require(condition: bool, label: String) -> void:
	if not condition:
		push_error("MUTATION_CONTROL_FAIL " + label)
		quit(1)
		assert(condition)
	checks += 1

func launch() -> void:
	result = await job.run_mutation_tournament("test", 5)

func _run() -> void:
	root.add_child(job)
	job.mutation_tournament_completed.connect(func(_r): completion_count += 1)
	require(job.mutation_admission_open(), "initial admission")
	launch()
	require(job.mutation_status().active, "active visible")
	require(job.mutation_status().goal == "test", "actual goal")
	require(not job.mutation_admission_open(), "overlap blocked")
	var duplicate := await job.run_mutation_tournament("duplicate")
	require(not duplicate.ok and job.body_calls == 1, "duplicate cannot start")
	job.pause_mutations()
	job.pause_mutations()
	job.release_fixture.emit()
	await process_frame
	require(job.mutation_status().waiting_at_boundary, "paused at safe boundary")
	require(not job.crossed and completion_count == 0, "pause retains active work")
	job.resume_mutations()
	await process_frame
	await process_frame
	require(job.crossed and result.ok, "resume finishes")
	require(completion_count == 1 and not job.mutation_status().active, "completion once")
	require(job.mutation_result_allowed(result), "fresh winner allowed")
	var old := result.duplicate(true)
	var different_session := ControlledImprover.new()
	require(not different_session.mutation_result_allowed(old), "prior session cannot replay winner")
	different_session.free()
	job.crossed = false
	launch()
	job.stop_mutations()
	job.stop_mutations()
	job.resume_mutations()
	require(job.mutation_status().mode == "stopped", "cannot resume unwinding stop")
	require(job.mutation_status().active and not job.mutation_admission_open(), "no premature flag clearing")
	require(not job.mutation_result_allowed(old), "old unactivated winner denied")
	job.release_fixture.emit()
	await process_frame
	require(not result.ok and result.stage == "mutation_stopped", "late result discarded")
	require(not job.crossed and completion_count == 2, "stopped before boundary")
	require(not job.mutation_status().active and not job.mutation_admission_open(), "stopped prevents automatic rerun")
	job.resume_mutations()
	require(job.mutation_admission_open() and not job.mutation_result_allowed(old), "restart invalidates old epoch")
	launch()
	job.pause_mutations()
	job.release_fixture.emit()
	await process_frame
	job.stop_mutations()
	await process_frame
	await process_frame
	require(not result.ok and not job.mutation_status().active, "stop wakes paused job")
	require(completion_count == 3, "one final outcome per job")
	job.resume_mutations()
	launch()
	job.release_fixture.emit()
	await process_frame
	require(result.ok and job.mutation_result_allowed(result), "fresh job after stop")
	require(completion_count == 4, "fresh job final signal")
	job.free()
	print("MUTATION_CONTROL_SMOKE_OK checks=", checks)
	quit()
