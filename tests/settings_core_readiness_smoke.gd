extends SceneTree

func _initialize() -> void:
	var cases := [
		[false, {}, "недоступны", AuroraSettingsOverlay.WARNING],
		[false, {"last_model_path": "old.gguf"}, "недоступны", AuroraSettingsOverlay.WARNING],
		[true, {}, "не проверялся", AuroraSettingsOverlay.MUTED],
		[true, {"last_model_path": "active.gguf"}, "не проверялся", AuroraSettingsOverlay.MUTED],
		[true, {"last_model_path": "active.gguf", "last_local_error": "timeout"}, "не проверялся", AuroraSettingsOverlay.MUTED],
	]
	for item: Array in cases:
		var result := AuroraSettingsOverlay._core_readiness_label(item[0], item[1])
		if not str(result[0]).contains(item[2]) or result[1] != item[3]:
			push_error("Unexpected Settings readiness label for %s" % [item])
			quit(1)
			return
	var completion_cases := [
		[true, {}, "результат неизвестен", AuroraSettingsOverlay.MUTED],
		[true, {"last_local_request_sequence": 0, "last_local_request_outcome": "not_run"}, "ещё не выполнялся", AuroraSettingsOverlay.MUTED],
		[true, {"last_model_path": "old.gguf"}, "результат неизвестен", AuroraSettingsOverlay.MUTED],
		[true, {"last_local_request_sequence": 1, "last_local_request_outcome": "answered"}, "непустой ответ", AuroraSettingsOverlay.GREEN],
		[false, {"last_local_request_sequence": 1, "last_local_request_outcome": "answered"}, "непустой ответ", AuroraSettingsOverlay.MUTED],
		[true, {"last_local_request_sequence": 2, "last_local_request_outcome": "failed", "last_local_error": ""}, "завершился ошибкой", AuroraSettingsOverlay.WARNING],
		[true, {"last_local_request_sequence": 3, "last_local_request_outcome": "empty_response"}, "без текста", AuroraSettingsOverlay.WARNING],
		[true, {"last_local_request_sequence": 4, "last_local_request_outcome": "unknown"}, "неизвестен", AuroraSettingsOverlay.MUTED],
	]
	for item: Array in completion_cases:
		var result := AuroraSettingsOverlay._core_request_label(item[0], item[1])
		if not str(result[0]).contains(item[2]) or result[1] != item[3]:
			push_error("Unexpected request status for %s" % [item])
			quit(1)
			return
	print("SETTINGS_CORE_READINESS_SMOKE_PASS")
	quit()
