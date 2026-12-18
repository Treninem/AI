extends SceneTree

func _init() -> void:
	var four := DesktopLocalRuntime.memory_profile(4 * 1024 * 1024 * 1024)
	var eight := DesktopLocalRuntime.memory_profile(8 * 1024 * 1024 * 1024)
	var unknown := DesktopLocalRuntime.memory_profile(0)
	if not four.light_memory or four.threads != 2 or four.batch_size != 32 or four.ubatch_size != 16 or four.prompt_cache_ram_mib != 0:
		push_error("A 4 GiB desktop must use bounded Core processing.")
		quit(1)
		return
	if eight.light_memory or unknown.light_memory or eight.threads != 4 or eight.batch_size != 64:
		push_error("Default profile or unknown RAM changed unexpectedly.")
		quit(1)
		return
	if four.parallel_slots != 1 or eight.parallel_slots != 1 or four.context_size != eight.context_size:
		push_error("Do not shrink the accepted prompt length or start parallel models on 4 GiB.")
		quit(1)
		return
	print("TRENVOQ_LIGHT_MEMORY_PROFILE_OK")
	quit()
