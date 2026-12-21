extends Node

const Entry = preload("res://startup/windows_generation_startup_admission.gd")
const InertPreflight = preload("res://startup/windows_generation_inert_preflight.gd")
const MainScene := "res://main.tscn"

func _ready() -> void:
	_start.call_deferred()

func _start() -> void:
	var tree := get_tree()
	if not Entry.allows_product_services():
		# Inert receipt only; this does not change the HOLD decision.
		if OS.has_feature("windows") and not OS.has_feature("editor") and Engine.has_singleton("TrenvoqWindowsManagedNative"):
			var n := Engine.get_singleton("TrenvoqWindowsManagedNative")
			if n != null and n.get_script() == null and n.get_class() == "TrenvoqWindowsManagedNative" and n.has_method(&"run_owned_candidate_probation"):
				n.call(&"run_owned_candidate_probation")
		await InertPreflight.report_if_requested(tree)
		push_warning("TRENVOQ_WINDOWS_STARTUP_HELD: unsupported or unverified generation state.")
		tree.quit(Entry.HOLD_EXIT)
		return
	# Do not instantiate the Main scene or its service children until allowed.
	# This is a scene switch, not a process handoff; stock v1 health receipt
	# continues to see the same PID and the actual Main current scene.
	if tree.change_scene_to_file(MainScene) != OK:
		push_error("TRENVOQ could not open the main scene.")
		tree.quit(1)
		return
