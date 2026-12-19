extends SceneTree

func _init() -> void:
	var bridge := AuroraApiAgentBridge.new()
	# Leave memory and agent absent so the fixture can never store any text.
	for opt_in: Variant in [false, null, "false", "true", 1, ["yes"], {"yes": true}]:
		var private := bridge._feedback_from_api(null, null, {
			"metadata": {"share_for_learning": opt_in},
			"message": "PRIVATE_REQUEST_FIXTURE",
			"answer": "PRIVATE_ANSWER_FIXTURE",
			"score": 1.0,
		})
		if not bool(private.get("ok")) or bool(private.get("global_learning", true)):
			push_error("A non-Boolean opt-in reached shared feedback learning")
			bridge.free()
			quit(1)
			return
	var malformed := bridge._feedback_from_api(null, null, {"metadata": "not a dictionary", "score": -1.0})
	if not bool(malformed.get("ok")) or bool(malformed.get("global_learning", true)):
		push_error("Malformed metadata did not fail closed")
		bridge.free()
		quit(1)
		return
	bridge.free()
	print("TRENVOQ_API_FEEDBACK_STRICT_OPT_IN_OK")
	quit(0)
