extends SceneTree

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	print("M3610_SYNTH_TREE")
	root.title = "TRENVOQ M3610 synthetic diagnostics"
	await process_frame
	await process_frame
	print("M3610_SYNTH_FRAME display=" + DisplayServer.get_name())
	await create_timer(6.0).timeout
	print("M3610_SYNTH_EXIT")
	quit(0)
