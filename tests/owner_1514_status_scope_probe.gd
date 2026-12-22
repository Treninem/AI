extends SceneTree
func _initialize()->void:_run.call_deferred()
func _frames(n:int=8)->void:
	for i in range(n):await process_frame
func _run()->void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.gui_embed_subwindows=true
	var main=load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	main.call("_set_status","Общее состояние приложения")
	main.call("_set_desktop_reply","Ж".repeat(4500))
	var before:String=main.status.tooltip_text
	main.call("_new_chat")
	await _frames()
	if not before.contains("4000") or main.status.tooltip_text!="Общее состояние приложения":
		push_error("Local error survived unrelated chat switch")
		quit(1)
		return
	main.call("_set_status","Глобальное предупреждение",false,true)
	main.call("_new_chat")
	await _frames()
	if main.status.tooltip_text!="Глобальное предупреждение":
		push_error("Global warning incorrectly cleared")
		quit(1)
		return
	print("TRENVOQ_STATUS_SCOPE_REGRESSION_OK")
	quit(0)
