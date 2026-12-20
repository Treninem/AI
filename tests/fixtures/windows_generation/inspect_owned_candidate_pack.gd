extends MainLoop
# External read-only export inspector: no SceneTree, no project autoload or Main.
const BOOT := "res://startup/windows_generation_boot.tscn"
func _initialize() -> void:
	var cfg := "application/run/main_scene"
	if ProjectSettings.get_setting(cfg) != BOOT or ProjectSettings.get_setting_with_override(cfg) != BOOT:
		printerr("TRENVOQ_PACKED_BOOT_REFUSED entry")
		return
	for feature in ["trenvoq_generation_secondary", "trenvoq_fixture_main_trial", "trenvoq_fixture_owned_main_trial_v2"]:
		if not OS.has_feature(feature):
			printerr("TRENVOQ_PACKED_BOOT_REFUSED feature")
			return
	var boot := load(BOOT)
	var route := load("res://startup/windows_generation_boot.gd") as GDScript
	var fixture := load("res://test_only/fixture_main_admission.gd") as GDScript
	if not boot is PackedScene or route == null or fixture == null or not route.can_instantiate() or not fixture.can_instantiate():
		printerr("TRENVOQ_PACKED_BOOT_REFUSED resource")
		return
	print("TRENVOQ_PACKED_CANDIDATE_BOOT_OK explicit_base=true feature=true resources=true no_main=true")
func _process(_delta: float) -> bool:
	return true
