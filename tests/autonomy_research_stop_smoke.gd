extends SceneTree

class OfflineCollector extends AuroraResearchCollector:
	var requests := 0

	func _collect_github(_query: String) -> Array:
		requests += 1
		await get_tree().process_frame
		return [{"title": "Synthetic local fixture; no real service contacted"}]

	func _collect_stackoverflow(_query: String) -> Array:
		requests += 1
		return []

	func _collect_reddit(_subreddit: String) -> Array:
		requests += 1
		return []

	func _collect_arxiv(_query: String) -> Array:
		requests += 1
		return []

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var collector := OfflineCollector.new()
	root.add_child(collector)
	var gate := {"allowed": true}
	var report_count := {"sent": 0}
	collector.research_completed.connect(func(_report: Dictionary): report_count.sent += 1)
	var stop := func(): gate.allowed = false
	stop.call_deferred()
	var result := await collector.collect("fixture", func(): return gate.allowed)
	if result.get("stage") != "autonomy_stop" or collector.requests != 1 or report_count.sent != 0 or bool(collector._busy):
		push_error("Revoked research did not stop subsequent sources and promotion signal")
		quit(1)
		return
	var before_call := await collector.collect("fixture", func(): return "true")
	if before_call.get("stage") != "autonomy_stop" or collector.requests != 1:
		push_error("Research guard accepted a non-Boolean authorization")
		quit(2)
		return
	print("TRENVOQ_AUTONOMY_RESEARCH_STOP_OK no_further_sources=true no_promotion=true")
	quit(0)
