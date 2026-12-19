extends SceneTree

var _test_enter_usec := 0

func _initialize() -> void:
	_test_enter_usec = Time.get_ticks_usec()
	call_deferred("_exercise")

func _require(condition: bool, description: String) -> bool:
	if not condition:
		push_error(description)
		quit(1)
	return condition

func _visible_rows(list: VBoxContainer) -> Array[Control]:
	var rows: Array[Control] = []
	for row in list.get_children():
		if row is Control and not row.is_queued_for_deletion() and row.get_node_or_null("MessageCard") != null:
			rows.append(row)
	return rows

func _exercise() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var shell_usec := Time.get_ticks_usec()
	if not _require(main.input != null and main.message_list != null, "desktop shell missing"):
		return
	var initial_id: String = main.chats.active_chat_id
	var list: VBoxContainer = main.message_list
	var expected: int = main.chats.get_active_chat().get("messages", []).size()
	var rows := _visible_rows(list)
	var shell_rows := rows.size()
	if not _require(expected >= 33, "missing seeded history"):
		return
	var frame := 0
	while rows.is_empty() and frame < 10:
		await process_frame
		frame += 1
		rows = _visible_rows(list)
	if not _require(rows.size() == 8, "recent-only first batch missing"):
		return
	var tail_usec := Time.get_ticks_usec()
	var anchor: Control = rows[0]
	var content := anchor.find_child("MessageContent", true, false) as RichTextLabel
	if not _require(content.text.begins_with("FIXTURE-%04d " % (expected - 8)), "initial viewport shows oldest, not recent"):
		return
	for _i in range(5):
		await process_frame
	if OS.get_environment("TRENVOQ_PILOT_NEW") == "1":
		var new_chat := main.find_child("NewChatButton", true, false) as Button
		new_chat.pressed.emit()
		await process_frame
		await process_frame
		if not _require(main.chats.active_chat_id != initial_id and main.chats.get_active_chat().get("messages", []).is_empty(), "new chat contaminated"):
			return
		if not _require(main.chats.get_chat(initial_id).get("messages", []).size() == expected and main.get_node_or_null("StartupHistoryStaging") == null, "startup leaked/damaged old history"):
			return
		print("TRENVOQ_STARTUP_PILOT2_NEW_CHAT_OK")
		quit()
		return
	var scroll := main.message_scroll as ScrollContainer
	var bar := scroll.get_v_scroll_bar()
	if not _require(absf(bar.value - maxf(0.0, bar.max_value - bar.page)) < 2.0, "recent chat not at newest/bottom"):
		return
	if OS.get_environment("TRENVOQ_PILOT_BOTTOM") != "1":
		scroll.scroll_vertical = maxi(0, scroll.scroll_vertical - 220)
	await process_frame
	var before_global_y := anchor.global_position.y
	var before_scroll := scroll.scroll_vertical
	var before_local_y := anchor.position.y
	var worst := 0.0
	while rows.size() < expected and frame < 1200:
		await process_frame
		frame += 1
		rows = _visible_rows(list)
		worst = maxf(worst, absf(anchor.global_position.y - before_global_y))
	var finish_usec := Time.get_ticks_usec()
	for _i in range(4):
		await process_frame
	if not _require(rows.size() == expected and main.chats.active_chat_id == initial_id, "missing history or active chat changed"):
		return
	var after_global_y := anchor.global_position.y
	print("TRENVOQ_PILOT_ANCHOR old_y=%.1f new_y=%.1f intermediate_worst=%.1f before_scroll=%d after_scroll=%d before_local=%.1f after_local=%.1f" % [
		before_global_y, after_global_y, worst, before_scroll, scroll.scroll_vertical, before_local_y, anchor.position.y,
	])
	if not _require(absf(after_global_y - before_global_y) <= 2.0, "visible scroll anchor moved after prepending"):
		return
	for i in rows.size():
		var label := rows[i].find_child("MessageContent", true, false) as RichTextLabel
		if not _require(label.text.begins_with("FIXTURE-%04d " % i), "missing or reordered content at row %d" % i):
			return
	var day_count := 0
	for child in list.get_children():
		if child.has_meta(&"trenvoq_message_day"):
			day_count += 1
	if not _require(day_count == 1, "day separator duplicated or missing"):
		return
	print("TRENVOQ_STARTUP_PILOT2_OK rows=%d initial=%d shell_usec=%d recent_usec=%d full_usec=%d frames=%d" % [
		rows.size(), shell_rows, shell_usec - _test_enter_usec, tail_usec - _test_enter_usec, finish_usec - _test_enter_usec, frame,
	])
	quit()
