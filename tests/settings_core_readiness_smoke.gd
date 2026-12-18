extends SceneTree

func _initialize() -> void:
	var cases := [
		[false, {}, "недоступен", AuroraSettingsOverlay.WARNING],
		[false, {"last_model_path": "old.gguf"}, "недоступен", AuroraSettingsOverlay.WARNING],
		[true, {}, "ещё не проверялся", AuroraSettingsOverlay.MUTED],
		[true, {"last_model_path": "active.gguf"}, "ответил в этом сеансе", AuroraSettingsOverlay.GREEN],
		[true, {"last_model_path": "active.gguf", "last_local_error": "timeout"}, "завершился ошибкой", AuroraSettingsOverlay.WARNING],
	]
	for item: Array in cases:
		var result := AuroraSettingsOverlay._core_readiness_label(item[0], item[1])
		if not str(result[0]).contains(item[2]) or result[1] != item[3]:
			push_error("Unexpected Settings readiness label for %s" % [item])
			quit(1)
			return
	print("SETTINGS_CORE_READINESS_SMOKE_PASS")
	quit()
