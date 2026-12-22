extends SceneTree
const H = preload("res://update/windows_component_handoff.gd")
func _initialize() -> void:
    var root := OS.get_environment("TRENVOQ_TEST_FIXTURE_ROOT")
    var junction := OS.get_environment("TRENVOQ_TEST_LINKED_PROFILE")
    var parent := H.activation_parent_for_local_appdata(OS.get_environment("LOCALAPPDATA"))
    if root.is_empty() or junction.is_empty() or parent.is_empty():
        quit(1)
        return
    if H._ensure_unlinked_directory_path(junction.replace("\\", "/").path_join("must-not-create")):
        push_error("Junction must not be used as an activation parent")
        quit(2)
        return
    if DirAccess.dir_exists_absolute(junction.path_join("must-not-create")):
        push_error("Refused junction nevertheless received a write")
        quit(3)
        return
    if not H._ensure_unlinked_directory_path(parent):
        quit(4)
        return
    var report := FileAccess.open(root.path_join("chosen-stage.txt"), FileAccess.WRITE)
    if report == null:
        quit(5)
        return
    report.store_string(parent)
    report.close()
    quit()
