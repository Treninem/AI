extends SceneTree

const Layout = preload("res://scripts/trenvoq_desktop_layout.gd")
const Manager = preload("res://update/update_manager.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var manager := Manager.new()
	var values: Array[Dictionary] = []
	manager.sidebar_update_progress_changed.connect(func(p: Dictionary): values.append(p))
	manager._set_sidebar_progress("downloading", 9, 10)
	assert(values.is_empty())  # Background activity must not change the click indicator.
	manager._sidebar_update_busy = true
	var bar := Layout.SidebarUpdateActivity.new()
	bar.hide()
	root.add_child(bar)
	manager.sidebar_update_progress_changed.connect(bar.set_update_progress)
	bar.show()
	await process_frame
	manager._set_sidebar_progress("downloading", 25, 100)
	assert(is_equal_approx(bar.fraction, 0.25) and not bar.is_processing())
	manager._set_sidebar_progress("downloading", 25, 100)
	assert(values.size() == 1)
	manager._set_sidebar_progress("retrying", 15, 100)
	assert(is_equal_approx(bar.fraction, 0.15))
	manager._set_sidebar_progress("downloading", 60, 100)
	assert(is_equal_approx(bar.fraction, 0.6))
	manager._set_sidebar_progress("downloading", 100, 100)
	assert(bar.fraction < 0 and bar.is_processing()) # all bytes, still not approved installation
	manager._set_sidebar_progress("verifying")
	assert(bar.fraction < 0 and bar.is_processing())
	manager._set_sidebar_progress("applying")
	assert(bar.fraction < 0 and bar.is_processing())
	manager._set_sidebar_progress("downloading", 7, 0)
	assert(bar.fraction < 0 and bar.is_processing())
	bar.hide()
	assert(not bar.is_processing())
	manager.free()
	bar.queue_free()
	print("TRENVOQ_SIDEBAR_ACTUAL_BYTES_PROGRESS_OK")
	quit()
