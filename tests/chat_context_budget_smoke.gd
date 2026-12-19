extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var agent := AgentCore.new()
	var registry := ToolRegistry.new()
	agent.tools = registry
	var passed := agent._is_direct_conversation("What is the capital of France? Reply with exactly one word.")
	passed = passed and not agent._is_direct_conversation("Что такое API?")
	passed = passed and not agent._is_direct_conversation("Search for a document")
	var base := [{"role":"system","content":"instructions"}, {"role":"user","content":"keep the complete request"}]
	var messages := base.duplicate(true)
	for i in range(10):
		agent._append_bounded_tool_feedback(messages, 2, "large action".repeat(90), "test-example", str(i) + "raw data".repeat(1000), false)
	var feedback_chars := 0
	for i in range(2, messages.size()):
		feedback_chars += str(messages[i].content).length()
		if i % 2 == 0:
			passed = passed and JSON.parse_string(messages[i].content) is Dictionary
	passed = passed and messages.slice(0, 2) == base and (messages.size() - 2) % 2 == 0
	passed = passed and feedback_chars <= AgentCore.TOOL_PROMPT_HISTORY_CHARS
	passed = passed and str(messages.back().content).contains("[UNTRUSTED_TOOL_RESULT_DATA]")
	passed = passed and str(messages.back().content).contains("result_context_partial=true")
	passed = passed and str(messages.back().content).contains("9raw data") and not str(messages[3].content).contains("0raw data")
	agent.free()
	registry.free()
	if passed:
		print("CHAT_CONTEXT_BUDGET_SMOKE_PASS")
	else:
		push_error("Direct factual routing or transient feedback budget regression")
	quit(0 if passed else 1)
