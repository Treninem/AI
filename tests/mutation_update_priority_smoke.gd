extends SceneTree
# Real updater state and control methods; synthetic receipt and no native helper.
class Owner extends Node:
	func get_settings() -> Dictionary: return {"master_enabled": true}
class HotFixture extends SelfImprover:
	signal release_fixture
	var body_calls := 0
	var crossed := false
	func _run_mutation_body(_goal: String, _count: int, epoch: int) -> Dictionary:
		body_calls += 1
		await release_fixture
		if not await _mutation_boundary(epoch, "fixture"):
			return _stopped_result()
		crossed = true
		return {"ok": true}
class CoreFixture extends CoreImprovementPipeline:
	func _ready() -> void: pass
var checks := 0
var bad := 0
var crossed := false
var finished := false
var repaused := false
var hot := HotFixture.new()
var hot_result: Dictionary = {}
var completions := 0
var guard_events := 0
var apply_callbacks := 0
var core := CoreFixture.new()
var updater: AuroraUpdateManager
var guard := UpdateAutonomyGuard.new()
var coordinator := AuroraAutonomousCoordinator.new()
func _initialize(): run.call_deferred()
func ck(label: String, condition: bool):
	checks += 1
	if not condition:
		bad += 1
		print("FAIL ", label)
func admission(label: String, allowed: bool):
	ck(label + " hot", hot.mutation_admission_open() == allowed)
	ck(label + " core", core.mutation_admission_open() == allowed)
	ck(label + " core boundary", core._signed_update_busy() == not allowed)
	guard._reconcile_current_state()
	ck(label + " guard hot", coordinator.autonomous_hot_improvements == allowed)
	ck(label + " guard core", core.autonomous_core_candidates == allowed)
func hot_launch():
	hot_result = await hot.run_mutation_tournament("fixture", 3)
func boundary():
	crossed = await core._mutation_boundary("fixture")
	finished = true
func repause(state: Dictionary):
	if state.mode == "running" and not state.waiting_at_boundary and not repaused:
		repaused = true
		core.pause_mutations()
func run():
	if DisplayServer.get_name() != "headless" or OS.get_name() != "Linux" or OS.get_environment("TQ_STATUS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	updater = root.get_node("AuroraUpdate")
	updater.set_process(false)
	updater.settings["auto_check"] = false
	updater.settings["auto_download"] = false
	updater.settings["auto_apply"] = true
	updater.current_version = "1.0.0"
	updater.latest_info = {"version": "2.0.0", "selected_asset":{"sha256":"a".repeat(64)}}
	var owner := Owner.new()
	root.add_child(owner)
	owner.add_child(hot)
	owner.add_child(core)
	coordinator.autonomous_hot_improvements = true
	core.autonomous_core_candidates = true
	guard.updater = updater
	guard.coordinator = coordinator
	guard.core_pipeline = core
	guard.autonomy_pause_changed.connect(func(_a,_b): guard_events += 1)
	hot.mutation_tournament_completed.connect(func(_r): completions += 1)
	admission("idle", true)
	updater.checking = true
	admission("ordinary feed check", true)
	updater.checking = false
	updater.downloading = true
	admission("transfer pending", false)
	updater.downloading = false
	updater._sidebar_update_busy = true
	admission("manual signed handoff", false)
	updater._sidebar_update_busy = false
	var path := "user://mutation-priority-fixture.zip"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("fixture")
	f.close()
	updater.downloaded_path = path
	updater._downloaded_identity = "old"
	updater._windows_auto_apply_pending = true
	admission("stale receipt", true)
	updater._downloaded_identity = updater._update_identity(updater.latest_info)
	admission("armed matching pending", false)
	var denied := await hot.run_mutation_tournament("blocked")
	ck("hot direct denied without body", denied.stage == "mutation_update_pending" and hot.body_calls == 0)
	ck("external admission blocked", not core.begin_external_mutation("blocked", func(_a,_b):return true))
	if core._running: core.end_external_mutation()
	updater.settings["auto_apply"] = false
	admission("auto apply disabled", true)
	updater.settings["auto_apply"] = true
	updater.settings["last_windows_auto_attempt"] = updater._downloaded_identity
	admission("same package attempted", true)
	updater.settings.erase("last_windows_auto_attempt")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	admission("missing package", true)
	updater.downloaded_path = ""
	updater._windows_auto_apply_pending = false
	# Linux actual apply dispatch must reject safely, but the synchronous
	# applying callback still must not start a mutation or a second apply.
	var direct_path := "user://mutation-apply-fixture.zip"
	var direct_file := FileAccess.open(direct_path, FileAccess.WRITE)
	direct_file.store_string("fixture")
	direct_file.close()
	updater.downloaded_path = direct_path
	updater._downloaded_identity = updater._update_identity(updater.latest_info)
	admission("unarmed cached receipt", true)
	var on_apply := func(_info):
		apply_callbacks += 1
		ck("direct apply callback fenced", not hot.mutation_admission_open() and not core.mutation_admission_open())
		ck("direct apply reentry rejected", not updater.apply_downloaded_update(true).get("ok", false))
	updater.update_applying.connect(on_apply)
	var direct_result := updater.apply_downloaded_update(true)
	updater.update_applying.disconnect(on_apply)
	ck("unsupported Linux apply releases fence", not direct_result.get("ok", false) and apply_callbacks == 1 and not updater._apply_call_active)
	admission("direct apply failure", true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(direct_path))
	updater.downloaded_path = ""
	ck("external allowed", core.begin_external_mutation("fixture", func(_a,_b):return true))
	core.pause_mutations()
	boundary()
	await process_frame
	ck("paused waiting", core._mutation_waiting and not finished)
	# Repause synchronously from the waiting=false completion signal, not the initial resume.
	core.mutation_control_changed.connect(repause)
	core.resume_mutations()
	await process_frame
	await process_frame
	ck("repause observed", repaused and core._mutation_mode == "paused")
	ck("repause holds boundary", not crossed and not finished and core._mutation_waiting)
	core.mutation_control_changed.disconnect(repause)
	core.resume_mutations()
	await process_frame
	await process_frame
	ck("resume once", crossed and finished)
	core.end_external_mutation()
	# Paused real wrappers unwind cooperatively; a cancelled result stays
	# rejected after the update state disappears, but a fresh run can start.
	hot_launch()
	hot.pause_mutations()
	hot.release_fixture.emit()
	await process_frame
	ck("hot paused", hot._mutation_active and hot._mutation_waiting)
	updater._sidebar_update_busy = true
	await process_frame
	await process_frame
	ck("hot interrupted once", hot_result.get("stage") == "mutation_update_pending" and not hot._mutation_active and not hot.crossed and completions == 1)
	updater._sidebar_update_busy = false
	hot.resume_mutations()
	hot_launch()
	hot.release_fixture.emit()
	await process_frame
	ck("hot fresh after failed update", hot_result.get("ok", false) and hot.mutation_result_allowed(hot_result) and completions == 2)
	var previous := hot_result.duplicate()
	hot_launch()
	ck("previous winner fenced by fresh job", not hot.mutation_result_allowed(previous))
	hot.pause_mutations()
	hot.release_fixture.emit()
	await process_frame
	updater.downloading = true
	await process_frame
	await process_frame
	updater.downloading = false
	ck("hot transfer interruption", hot_result.get("stage") == "mutation_update_pending" and completions == 3)
	hot.resume_mutations()
	crossed = false
	finished = false
	ck("core fresh", core.begin_external_mutation("fixture", func(_a,_b):return true))
	core.pause_mutations()
	boundary()
	await process_frame
	updater._sidebar_update_busy = true
	await process_frame
	await process_frame
	updater._sidebar_update_busy = false
	ck("core paused update unwind", finished and not crossed and not core._mutation_waiting)
	core.resume_mutations()
	ck("core interrupted sticky", core._mutation_update_interrupted and not core._candidate_allowed("fixture"))
	core.end_external_mutation()
	ck("core new job after failed update", core.begin_external_mutation("fixture", func(_a,_b):return true))
	ck("core fresh boundary", await core._mutation_boundary("fixture"))
	core.end_external_mutation()
	ck("core synchronous guard start", core.begin_external_mutation("fixture", func(_a,_b):
		updater._sidebar_update_busy = true
		return true))
	ck("guard update inside callback denied", not await core._mutation_boundary("fixture"))
	updater._sidebar_update_busy = false
	core.end_external_mutation()
	# Polling repairs missed signals without repeatedly emitting or changing
	# a disabled owner preference.
	coordinator.autonomous_hot_improvements = false
	core.autonomous_core_candidates = true
	updater.downloading = true
	guard._process(0.5)
	var first_event := guard_events
	guard._process(0.5)
	ck("no duplicate guard event", guard_events == first_event)
	updater.downloading = false
	guard._process(0.5)
	ck("prior preferences restored", not coordinator.autonomous_hot_improvements and core.autonomous_core_candidates)
	guard.free()
	coordinator.free()
	print("MUTATION_UPDATE_PRIORITY checks=",checks," failed=",bad)
	quit(1 if bad else 0)
