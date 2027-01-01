extends SceneTree
# Actual Main/button/guard/cooperative mutation wrappers. Synthetic signed test
# feed, inventory, transfer, and activation only: no network or native helper.
const Plan = preload("res://update/windows_component_plan.gd")
const Transport = preload("res://update/windows_component_download_candidate.gd")
class FixtureAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return false
	func runtime_info() -> Dictionary: return {"platform":"Linux","model_installed":false,"desktop":{"engine_installed":false,"running":false}}
	func warmup() -> Dictionary: return {"ok":false}
class FixtureImprover extends SelfImprover:
	signal release_fixture
	var body_calls := 0
	var crossed := false
	func _run_mutation_body(_goal: String, _count: int, epoch: int) -> Dictionary:
		body_calls += 1
		await release_fixture
		if not await _mutation_boundary(epoch, "fixture_verified_boundary"):
			return _stopped_result()
		crossed = true
		return {"ok":true}
class FixtureUpdater extends AuroraUpdateManager:
	var fixture_version := "90.0.0.0"
	var fixture_body := "Signed isolated lifecycle fixture update"
	var signature_ok := true
	var corrupt_transfer := false
	var downloads := 0
	var helper_launches := 0
	var automatic_launches := 0
	var crypto := Crypto.new()
	var key: CryptoKey
	var rows: Array
	func _uses_windows_update_button() -> bool: return true
	func _component_profile() -> bool: return true
	func supports_component_auto_updates() -> bool: return true
	func _windows_auto_apply_allowed_now() -> bool: return _owner_quiet_restart_allowed_now()
	func _save_settings() -> bool: return true
	func _scan_windows_component_inventory(_recipe: Dictionary) -> Dictionary:
		return {"component_capable": true,"reparse_free":true,"version":current_version,"files":rows}
	func _fetch_release_asset(name: String, _url: String) -> Dictionary:
		await get_tree().process_frame
		var next := rows.duplicate(true)
		next[0]["size"]=20
		next[0]["sha256"]="b".repeat(64)
		var url := Transport.ROOT_URL + fixture_version + "/" + Transport.FILE
		var hash := fixture_body.sha256_text()
		var value := {"version":fixture_version,"channel":"stable","windows_component_variants":[
			{"descriptor":{"schema":Plan.SCHEMA,"base_version":current_version,"target_version":fixture_version,
				"target_commit":"d".repeat(40),"base_inventory_sha256":Plan.inventory_sha256(rows),
				"target_inventory_sha256":Plan.inventory_sha256(next),"files":next,
				"overlay":{"size":fixture_body.to_utf8_buffer().size(),"sha256":hash}},
			"base_files":rows,"asset":{"url":url,"size":fixture_body.to_utf8_buffer().size(),"sha256":hash,
				"parts":[{"name":Transport.FILE+".chunk-000","url":url+".chunk-000","size":fixture_body.to_utf8_buffer().size(),"sha256":hash}]}}]}
		var bytes := JSON.stringify(value).to_utf8_buffer()
		if name == "update.json": return {"ok":true,"body":bytes}
		return {"ok":true,"body":crypto.sign(HashingContext.HASH_SHA256,_digest(bytes),key)}
	func _digest(bytes: PackedByteArray) -> PackedByteArray:
		var h:=HashingContext.new()
		h.start(HashingContext.HASH_SHA256)
		h.update(bytes)
		return h.finish()
	func _verify_manifest_signature(bytes: PackedByteArray, sig: PackedByteArray) -> bool:
		return signature_ok and crypto.verify(HashingContext.HASH_SHA256,_digest(bytes),sig,key)
	func _download_chunked_asset(_asset: Dictionary,_version: String, absolute: String,_component_key := "") -> Dictionary:
		downloads+=1
		await get_tree().process_frame
		var f:=FileAccess.open(absolute,FileAccess.WRITE)
		if f==null:return {"ok":false,"error":"fixture open refused"}
		f.store_string("corrupt" if corrupt_transfer else fixture_body)
		f.close()
		return {"ok":true}
	func _apply_downloaded_update_impl(manual: bool) -> Dictionary:
		# Explicit native dispatch seam after production signature/transfer and
		# boundary admission; no OS process, executable or restart.
		if not (_owner_restart_allowed_now() if manual else _owner_quiet_restart_allowed_now()) or not _has_matching_download() or _component_signed_envelope.is_empty():
			return {"ok":false,"error":"fixture refused unsafe dispatch"}
		helper_launches+=1
		if not manual:automatic_launches+=1
		return {"ok":true,"applying":false}
	func _manual_boundary_timeout_msec() -> int: return 500
var checks:=0
var bad:=0
var update: FixtureUpdater
var main: Control
var imp: FixtureImprover
var hot_result: Dictionary={}
var hot_done:=false
var core_done:=false
var core_crossed:=false
func ck(label:String,good:bool):
	checks+=1
	if not good:bad+=1;print("FAIL ",label)
func _initialize():run.call_deferred()
func launch_hot():
	hot_result=await imp.run_mutation_tournament("Fixture background development",3)
	hot_done=true
func cross_core_boundary(pipeline: CoreImprovementPipeline):
	core_crossed=await pipeline._mutation_boundary("qa_safe_core_boundary")
	pipeline.end_external_mutation()
	core_done=true
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview",true)
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	root.content_scale_size=Vector2i(1280,900)
	var original:=root.get_node("AuroraUpdate")
	original.set_process(false)
	original.set_script(FixtureUpdater)
	update=original as FixtureUpdater
	update.current_version="1.6.0.2"
	update.key=update.crypto.generate_rsa(2048)
	update.rows=[{"path":"AuroraFox.exe","size":10,"sha256":"a".repeat(64)}]
	update.settings["auto_check"]=false
	update.settings["auto_download"]=false
	update.settings["auto_apply"]=false
	var pref:=FileAccess.open(AutonomySettingsManager.SETTINGS_PATH,FileAccess.WRITE)
	pref.store_string('{"settings_schema_version":2,"master_enabled":true,"autonomous_cycles":false,"hot_improvements":true,"core_candidates":true,"autonomous_learning":true}')
	pref.close()
	var prefs_sha:=FileAccess.get_sha256(AutonomySettingsManager.SETTINGS_PATH)
	main=(load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	main.ai=FixtureAI.new()
	main.improver.free()
	imp=FixtureImprover.new()
	main.improver=imp
	root.add_child(main)
	current_scene=main
	await create_timer(0.75).timeout
	var manager:=main.get_node("AutonomySettings") as AutonomySettingsManager
	var coordinator:=main.get_node("AutonomousCoordinator") as AuroraAutonomousCoordinator
	var pipeline:=main.get_node("CoreImprovementPipeline") as CoreImprovementPipeline
	var button:=main.find_child("DesktopSidebarUpdateButton",true,false) as Button
	ck("actual Main ready",main.can_auto_apply_update() and manager.startup_preferences_applied)
	ck("actual update button exists",button!=null)
	ck("preferences effective",coordinator.autonomous_hot_improvements and pipeline.autonomous_core_candidates and manager.learning_curator.enabled)
	var discovered:=await update.check_for_updates(false)
	ck("signed synthetic component offered",discovered.get("available",false) and update.has_sidebar_update_offer() and update.downloads==0)
	var old_ticket:=coordinator.master_ticket()
	var owner_ticket:=coordinator._owner_master_generation
	var research_ticket:=coordinator._research_permission_generation
	launch_hot()
	await process_frame
	ck("actual hot running",imp.mutation_status().active and not main.can_auto_apply_update())
	button.pressed.emit()
	await process_frame
	await process_frame
	if OS.get_environment("TQ_UPDATE_EXPECT")=="baseline":
		ck("actual manual click rejected BEFORE priority",not update.is_sidebar_update_busy() and update.downloads==0 and update.helper_launches==0)
		ck("actual background still active",imp.mutation_status().active and coordinator.autonomous_hot_improvements)
		imp.release_fixture.emit()
		await process_frame
		print("V1602_BASELINE_REPRODUCED checks=",checks-bad,"/",checks)
		quit(0 if bad==0 else 1);return
	ck("manual acquired priority while background active",update.is_sidebar_update_busy() and update.mutation_update_has_priority() and update.helper_launches==0)
	ck("temporary hot/core admissions paused while admitted research can finish",not coordinator.autonomous_hot_improvements and not pipeline.autonomous_core_candidates and coordinator.admitted_research_allowed(owner_ticket,research_ticket) and manager.learning_curator.enabled)
	ck("preferences unchanged during pause",FileAccess.get_sha256(AutonomySettingsManager.SETTINGS_PATH)==prefs_sha and manager.settings.master_enabled)
	ck("cooperative generation fenced",coordinator.master_ticket()<0 and not coordinator.master_ticket_valid(old_ticket))
	var deferred:=await coordinator.run_autonomous_cycle()
	ck("new background cycles denied while update waits",deferred.get("stage")=="update_pending")
	var evolution:=main.get_node("EvolutionRuntime") as AuroraEvolutionRuntime
	var community:=await evolution.community_learning.sync_now()
	ck("community background denied while update waits",community.get("stage")=="update_pending")
	imp.release_fixture.emit()
	await create_timer(0.2).timeout
	ck("actual mutation safely unwound",hot_done and not imp.mutation_status().active and hot_result.get("stage")=="mutation_update_pending" and not imp.crossed and imp.mutation_status().mode=="running")
	ck("manual dispatched after boundary",update.helper_launches==1 and not update.is_sidebar_update_busy())
	ck("preferences restored on failed/no restart fixture",coordinator.autonomous_hot_improvements and pipeline.autonomous_core_candidates and manager.learning_curator.enabled and FileAccess.get_sha256(AutonomySettingsManager.SETTINGS_PATH)==prefs_sha)
	# Existing verified package remains available; user draft blocks dispatch
	# while the bounded manual wait expires and releases the temporary pause.
	main.input.text="unsent protected draft"
	button.pressed.emit()
	await create_timer(0.2).timeout
	ck("user draft prevents dispatch while waiting",main.input.text=="unsent protected draft" and update.helper_launches==1 and update.is_sidebar_update_busy())
	await create_timer(0.55).timeout
	ck("bounded wait releases lock no fake success",not update.is_sidebar_update_busy() and update.helper_launches==1 and update._has_matching_download() and main.input.text=="unsent protected draft")
	ck("resume settings after timeout",manager.settings.master_enabled and coordinator.autonomous_hot_improvements and manager.learning_curator.enabled and FileAccess.get_sha256(AutonomySettingsManager.SETTINGS_PATH)==prefs_sha)
	main.input.text=""
	button.pressed.emit()
	await create_timer(0.25).timeout
	ck("retry verified package once",update.helper_launches==2 and not update.is_sidebar_update_busy())
	ck("old background authorization never revives",coordinator.master_ticket()>=0 and not coordinator.master_ticket_valid(old_ticket))
	# Core pipeline real paused boundary must unwind on accepted update
	# without clearing the owner's chosen paused mode.
	ck("core mutation admitted after previous temporary pause",pipeline.begin_external_mutation("fixture core",func(_a,_b):return true))
	pipeline.pause_mutations()
	cross_core_boundary(pipeline)
	await process_frame
	ck("core actually waits at pause",pipeline.mutation_status().waiting_at_boundary and not core_done)
	button.pressed.emit()
	await create_timer(0.25).timeout
	ck("core pause interrupted cooperatively, mode preserved",core_done and not core_crossed and not pipeline._running and pipeline.mutation_status().mode=="paused")
	ck("core-safe dispatch once",update.helper_launches==3)
	pipeline.resume_mutations()
	# Preference changed by owner while waiting is not restored from stale
	# snapshot. The user busy flag must block dispatch until cleared.
	main.request_busy=true
	button.pressed.emit()
	await process_frame
	manager.set_hot_improvements(false)
	var explicit_sha:=FileAccess.get_sha256(AutonomySettingsManager.SETTINGS_PATH)
	ck("explicit user setting changed while update waits",not manager.settings.hot_improvements and update.is_sidebar_update_busy())
	main.request_busy=false
	await create_timer(0.25).timeout
	ck("new preference respected on resume",not coordinator.autonomous_hot_improvements and manager.learning_curator.enabled and FileAccess.get_sha256(AutonomySettingsManager.SETTINGS_PATH)==explicit_sha and update.helper_launches==4)
	# Automatic component transfer was previously manual only. The persisted
	# legacy true defaults do not constitute user opt-in to a new behavior.
	update.fixture_version="90.0.0.1"
	update.settings["auto_download"]=true
	update.settings["auto_apply"]=true
	update.settings["auto_check"]=true
	var old_downloads:=update.downloads
	var auto_feed:=await update.check_for_updates(false)
	ck("fresh component offer but no hidden default opt-in",auto_feed.get("available",false) and not update._component_auto_download_pending and update.downloads==old_downloads and not update.get_settings().auto_apply)
	update.set_auto_download(true)
	update.set_auto_apply(true)
	ck("explicit independent component choices",update.get_settings().auto_download and update.get_settings().auto_apply)
	main.input.text="draft before auto download"
	update._try_windows_component_auto_download()
	await process_frame
	ck("auto pending does not seize priority from user",update._component_auto_download_pending and update.downloads==old_downloads and not update.mutation_update_has_priority() and main.input.text=="draft before auto download")
	main.input.text=""
	main._last_desktop_activity_msec=Time.get_ticks_msec()
	update._try_windows_component_auto_download()
	await process_frame
	ck("recent real desktop activity blocks auto transfer",not main.can_quiet_auto_apply_update() and update.downloads==old_downloads)
	main._last_desktop_activity_msec=Time.get_ticks_msec()-31000
	ck("quiet owner gate becomes ready",main.can_quiet_auto_apply_update())
	await update._try_windows_component_auto_download()
	ck("auto package verified only at quiet idle",update.downloads==old_downloads+1 and update._has_matching_download() and update._windows_auto_apply_pending and not update.is_sidebar_update_busy())
	main.file_processing_busy=true
	update._try_windows_auto_apply()
	ck("auto never restarts active file work",update.helper_launches==4 and not update.mutation_update_has_priority())
	main.file_processing_busy=false
	update.set_auto_apply(false)
	update._try_windows_auto_apply()
	ck("disabling auto apply withdraws pending request",update.helper_launches==4 and not update._windows_auto_apply_pending)
	update.set_auto_apply(true)
	update._try_windows_auto_apply()
	update._try_windows_auto_apply()
	ck("auto dispatch once at quiet idle",update.helper_launches==5 and update.automatic_launches==1 and not update.is_sidebar_update_busy())
	update._arm_windows_auto_apply()
	update._try_windows_auto_apply()
	ck("same attempted identity cannot auto-loop",update.helper_launches==5)
	update.fixture_version="90.0.0.2"
	update.signature_ok=false
	var badsig:=await update.check_for_updates(false)
	update._try_windows_component_auto_download()
	ck("bad signature never creates auto job",not badsig.get("ok",true) and not update._component_auto_download_pending and not update.has_sidebar_update_offer() and update.helper_launches==5)
	update.signature_ok=true
	update.fixture_version="90.0.0.3"
	update.corrupt_transfer=true
	await update.check_for_updates(false)
	await update._try_windows_component_auto_download()
	ck("bad hash fails closed and clears busy",not update._has_matching_download() and not update.is_sidebar_update_busy() and update.helper_launches==5 and not update._windows_auto_apply_pending)
	print("V1603_AUTO_COMPONENT_GATES_COMPLETE")
	print("V1603_MANUAL_MAIN_LIFECYCLE_RESULT ",checks-bad,"/",checks)
	quit(0 if bad==0 else 1)
