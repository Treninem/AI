class_name AutonomySettingsManager
extends Node

signal settings_changed(settings: Dictionary)

const SETTINGS_PATH := "user://autonomy_settings.json"
const SETTINGS_SCHEMA_VERSION := 2
const DEFAULT_SETTINGS := {
	"master_enabled": false,
	"autonomous_learning": false,
	"autonomous_cycles": false,
	"hot_improvements": false,
	"core_candidates": false,
	"auto_apply_dev_checkout": false
}

var settings: Dictionary = DEFAULT_SETTINGS.duplicate(true)
var coordinator: AuroraAutonomousCoordinator
var core_pipeline: CoreImprovementPipeline
var learning_curator: AuroraLearningCurator
var _binding := false
var startup_preferences_applied := false
# Runtime-only update fence: never overwrite the owner's persistent choices.
var _update_paused := false

func _ready() -> void:
	_load()
	call_deferred("_bootstrap")

func _bootstrap() -> void:
	if _binding:
		return
	_binding = true
	for _i in range(180):
		_bind_existing()
		if coordinator != null and core_pipeline != null and learning_curator != null:
			break
		await get_tree().process_frame
	_bind_existing()
	_apply()
	startup_preferences_applied = coordinator != null and core_pipeline != null and learning_curator != null
	_binding = false

func _bind_existing() -> void:
	var main := get_parent()
	if main == null:
		return
	var node := main.get_node_or_null("AutonomousCoordinator")
	if node is AuroraAutonomousCoordinator:
		coordinator = node
	node = main.get_node_or_null("CoreImprovementPipeline")
	if node is CoreImprovementPipeline:
		core_pipeline = node
	node = main.get_node_or_null("LearningCurator")
	if node is AuroraLearningCurator:
		learning_curator = node

func get_settings() -> Dictionary:
	return settings.duplicate(true)

func set_master_enabled(value: bool) -> void:
	settings["master_enabled"] = value
	_save_apply_emit()

func set_autonomous_learning(value: bool) -> void:
	settings["autonomous_learning"] = value
	_save_apply_emit()

func set_autonomous_cycles(value: bool) -> void:
	settings["autonomous_cycles"] = value
	_save_apply_emit()

func set_hot_improvements(value: bool) -> void:
	settings["hot_improvements"] = value
	_save_apply_emit()

func set_core_candidates(value: bool) -> void:
	settings["core_candidates"] = value
	_save_apply_emit()

func set_auto_apply_dev_checkout(value: bool) -> void:
	settings["auto_apply_dev_checkout"] = value
	_save_apply_emit()

func pause_all() -> void:
	set_master_enabled(false)

func resume_all() -> void:
	set_master_enabled(true)

func set_update_paused(value: bool) -> void:
	if _update_paused == value:
		return
	_update_paused = value
	_apply()

func status() -> Dictionary:
	_bind_existing()
	var result := get_settings()
	result["coordinator_bound"] = coordinator != null
	result["core_pipeline_bound"] = core_pipeline != null
	result["learning_curator_bound"] = learning_curator != null
	if coordinator != null:
		result["coordinator_running"] = bool(coordinator.get("_cycle_running"))
		result["cycle_interval_seconds"] = coordinator.cycle_interval_seconds
		result["autonomous_enabled_effective"] = coordinator.autonomous_enabled
		result["hot_improvements_effective"] = coordinator.autonomous_hot_improvements
	if core_pipeline != null:
		result["core_pipeline"] = core_pipeline.status()
	if learning_curator != null:
		result["learning"] = learning_curator.status()
	return result

func _apply() -> void:
	_bind_existing()
	var master := bool(settings.get("master_enabled", false))
	var effective_master := master and not _update_paused
	if coordinator != null:
		coordinator.set_master_authorized(master)
		coordinator.set_update_paused(_update_paused)
		coordinator.autonomous_enabled = effective_master and bool(settings.get("autonomous_cycles", false))
		coordinator.autonomous_hot_improvements = effective_master and bool(settings.get("hot_improvements", false))
		# Research collection remains part of autonomous cycles only when both the
		# master and learning preference permit it.
		coordinator.autonomous_research_enabled = master and bool(settings.get("autonomous_learning", false))
		var timer = coordinator.get("_timer")
		if timer is Timer:
			if coordinator.autonomous_enabled:
				if timer.is_stopped():
					timer.start()
			else:
				timer.stop()
	if core_pipeline != null:
		core_pipeline.autonomous_core_candidates = effective_master and bool(settings.get("core_candidates", false))
		core_pipeline.auto_apply_dev_checkout = effective_master and bool(settings.get("auto_apply_dev_checkout", false))
	if learning_curator != null:
		learning_curator.enabled = master and bool(settings.get("autonomous_learning", false))

func _save_apply_emit() -> void:
	_save()
	_apply()
	settings_changed.emit(get_settings())

func _load() -> void:
	settings = DEFAULT_SETTINGS.duplicate(true)
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary:
		return
	# Existing installations inherited unsafe opt-out defaults. Require one
	# explicit opt-in after this migration instead of silently restoring them.
	if int(parsed.get("settings_schema_version", 0)) < SETTINGS_SCHEMA_VERSION:
		settings = DEFAULT_SETTINGS.duplicate(true)
		_save()
		return
	for key in DEFAULT_SETTINGS.keys():
		if parsed.has(key):
			var saved = parsed[key]
			settings[key] = saved if saved is bool else DEFAULT_SETTINGS[key]

func _save() -> void:
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		return
	var data := settings.duplicate(true)
	data["settings_schema_version"] = SETTINGS_SCHEMA_VERSION
	data["updated_at"] = Time.get_datetime_string_from_system(true)
	file.store_string(JSON.stringify(data, "  "))
	file.close()
