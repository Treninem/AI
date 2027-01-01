class_name UpdateAutonomyGuard
extends Node

signal autonomy_pause_changed(paused: bool, reason: String)

var updater: AuroraUpdateManager
var coordinator: AuroraAutonomousCoordinator
var core_pipeline: CoreImprovementPipeline
var autonomy_settings: AutonomySettingsManager
var community_learning: AuroraCommunityLearningBridge

var _saved_hot_improvements := true
var _saved_core_candidates := true
var _paused_hot := false
var _paused_core := false
var _reason := ""
var _priority_poll := 0.0

func _ready() -> void:
	call_deferred("_bootstrap")

func _process(delta: float) -> void:
	# Several updater transitions (auto-arm, cached offer, failed handoff)
	# do not have a dedicated signal. Reconcile only the actual priority.
	_priority_poll += delta
	if _priority_poll >= 0.5:
		_priority_poll = 0.0
		_reconcile_current_state()

func _bootstrap() -> void:
	for _i in range(180):
		_bind_existing()
		if updater != null and coordinator != null and core_pipeline != null:
			break
		await get_tree().process_frame
	_bind_existing()
	_connect_signals()
	_reconcile_current_state()

func _bind_existing() -> void:
	updater = get_node_or_null("/root/AuroraUpdate") as AuroraUpdateManager
	var main := get_parent()
	if main == null:
		return
	var coordinator_node := main.get_node_or_null("AutonomousCoordinator")
	if coordinator_node is AuroraAutonomousCoordinator:
		coordinator = coordinator_node
	var pipeline_node := main.get_node_or_null("CoreImprovementPipeline")
	if pipeline_node is CoreImprovementPipeline:
		core_pipeline = pipeline_node
	autonomy_settings = main.get_node_or_null("AutonomySettings") as AutonomySettingsManager
	var evolution := main.get_node_or_null("EvolutionRuntime") as AuroraEvolutionRuntime
	if evolution != null:
		community_learning = evolution.community_learning

func _connect_signals() -> void:
	if updater == null:
		return
	if not updater.sidebar_update_busy_changed.is_connected(_on_sidebar_update_busy_changed): updater.sidebar_update_busy_changed.connect(_on_sidebar_update_busy_changed)
	if not updater.update_available.is_connected(_on_update_available): updater.update_available.connect(_on_update_available)
	if not updater.no_update.is_connected(_on_no_update): updater.no_update.connect(_on_no_update)
	if not updater.download_started.is_connected(_on_download_started): updater.download_started.connect(_on_download_started)
	if not updater.update_ready.is_connected(_on_update_ready): updater.update_ready.connect(_on_update_ready)
	if not updater.update_applying.is_connected(_on_update_applying): updater.update_applying.connect(_on_update_applying)
	if not updater.update_attempt_failed.is_connected(_on_update_attempt_failed): updater.update_attempt_failed.connect(_on_update_attempt_failed)

func _reconcile_current_state() -> void:
	if updater == null:
		return
	if updater.mutation_update_has_priority():
		if (coordinator != null and not _paused_hot) or (core_pipeline != null and not _paused_core):
			_pause(true, true, "signed update transfer or installation pending")
	elif _paused_hot or _paused_core or _reason.is_empty():
		_resume_all("no pending signed update")

func _on_sidebar_update_busy_changed(_busy: bool) -> void:
	# Synchronous fence: the click must suspend background work before
	# refreshing or downloading, not after user closes a busy dialog.
	_reconcile_current_state()

func _on_update_available(_info: Dictionary) -> void:
	_reconcile_current_state.call_deferred()

func _on_no_update(_version: String) -> void:
	_reconcile_current_state.call_deferred()

func _on_download_started(_info: Dictionary) -> void:
	_reconcile_current_state()

func _on_update_ready(_info: Dictionary, _path: String) -> void:
	# The updater arms auto-install just after publishing update_ready.
	_reconcile_current_state.call_deferred()

func _on_update_applying(_info: Dictionary) -> void:
	_reconcile_current_state()

func _on_update_attempt_failed(_message: String, _background: bool) -> void:
	# Retain the old failure recovery for an unbound diagnostic fixture.
	if updater == null:
		_resume_all("update unavailable; continue current local version")
	else:
		_reconcile_current_state.call_deferred()

func _pause(pause_hot: bool, pause_core: bool, reason: String) -> void:
	if coordinator != null and pause_hot:
		if not _paused_hot:
			_saved_hot_improvements = coordinator.autonomous_hot_improvements
		coordinator.autonomous_hot_improvements = false
		_paused_hot = true
	elif coordinator != null and _paused_hot and not pause_hot:
		coordinator.autonomous_hot_improvements = _saved_hot_improvements
		_paused_hot = false
	if core_pipeline != null and pause_core:
		if not _paused_core:
			_saved_core_candidates = core_pipeline.autonomous_core_candidates
		core_pipeline.autonomous_core_candidates = false
		_paused_core = true
	elif core_pipeline != null and _paused_core and not pause_core:
		core_pipeline.autonomous_core_candidates = _saved_core_candidates
		_paused_core = false
	if autonomy_settings != null:
		autonomy_settings.set_update_paused(pause_hot or pause_core)
	if community_learning != null:
		community_learning.set_update_paused(pause_hot or pause_core)
	_reason = reason
	autonomy_pause_changed.emit(_paused_hot or _paused_core, reason)

func _resume_all(reason: String) -> void:
	if autonomy_settings != null:
		# Recompute the *current* owner choices (including adjustments made
		# during the wait), not a stale snapshot that can re-enable a stop.
		autonomy_settings.set_update_paused(false)
	else:
		if coordinator != null and _paused_hot:
			coordinator.autonomous_hot_improvements = _saved_hot_improvements
		if core_pipeline != null and _paused_core:
			core_pipeline.autonomous_core_candidates = _saved_core_candidates
	if community_learning != null:
		community_learning.set_update_paused(false)
	_paused_hot = false
	_paused_core = false
	_reason = reason
	autonomy_pause_changed.emit(false, reason)

func status() -> Dictionary:
	return {
		"paused_hot_improvements": _paused_hot,
		"paused_core_candidates": _paused_core,
		"reason": _reason,
		"updater_bound": updater != null,
		"coordinator_bound": coordinator != null,
		"core_pipeline_bound": core_pipeline != null,
		"update_settings": updater.get_settings() if updater != null else {}
	}
