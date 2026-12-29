extends Node

func _enter_tree() -> void:
	print("M3630_SYNTH_ENTER")

func _ready() -> void:
	print("M3630_SYNTH_READY native=" + str(Engine.has_singleton("TrenvoqWindowsManagedNative")))
	await get_tree().process_frame
	await get_tree().process_frame
	print("M3630_SYNTH_FRAME display=" + DisplayServer.get_name())
	await get_tree().create_timer(4.0).timeout
	print("M3630_SYNTH_EXIT")
	get_tree().quit(0)
