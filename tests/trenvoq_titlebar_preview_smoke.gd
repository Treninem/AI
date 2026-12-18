extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

func _init() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition

func _run() -> void:
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await process_frame
	await process_frame
	if not _check(not root.borderless and Chrome.install(main), "Expected normal frame until preview is explicitly installed"):
		return
	await process_frame
	await process_frame
	var row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	var bar := main.find_child("TrenvoqTitleBar", true, false) as Control
	var group := row.get_node("PreviewCaptionControls") as HBoxContainer
	var status := row.get_node("MainStatus") as Label
	var side := main.find_child("TrenvoqSidebarLane", true, false) as Control
	if not _check((DisplayServer.get_name() == "headless" or root.borderless) and group.get_child_count() == 3 and row.get_node("PreviewWordmarkSlot").get_index() == 0 and row.get_node("PreviewWordmarkSlot/TrenvoqWordmark").get_global_rect().position.x < 12.0, "One title row must contain the brand and controls"):
		return
	for menu in ["DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		var node := row.get_node_or_null(menu) as MenuButton
		if not _check(node != null and node.get_theme_font("font").get_font_name().begins_with("Jura") and node.get_global_rect().position.y <= row.get_global_rect().position.y + 1.0, "Menu name/font/alignment missing " + menu):
			return
	if not _check(status.get_index() == group.get_index() - 1 and side.get_global_rect().position.y >= bar.get_global_rect().end.y and side.get_global_rect().position.y - bar.get_global_rect().end.y < 12.0, "Status or sidebar did not move into the expected layout"):
		return
	var menu_center := (row.get_node("DesktopFileMenu") as Control).get_global_rect().get_center().y
	var mark_center := (row.get_node("PreviewWordmarkSlot/TrenvoqWordmark") as Control).get_global_rect().get_center().y
	print("HEADER_CENTERS ", menu_center, " ", status.get_global_rect().get_center().y, " ", group.get_global_rect().get_center().y, " ", mark_center)
	if not _check(absf(status.get_global_rect().get_center().y - menu_center) <= 1.0 and absf(group.get_global_rect().get_center().y - menu_center) <= 1.0 and absf(mark_center - menu_center) <= 1.0, "Header items must share the same vertical center"):
		return
	var dir := OS.get_environment("TRENVOQ_TITLEBAR_CAPTURE_DIR")
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-единая-верхняя-строка.png")) == OK, "Could not capture preview"):
			return
	var file_button := row.get_node("DesktopFileMenu") as MenuButton
	var edit_button := row.get_node("DesktopEditMenu") as MenuButton
	var edit_x := edit_button.position.x
	file_button.mouse_entered.emit()
	await process_frame
	await process_frame
	if not _check(file_button.get_theme_font("font").resource_path.ends_with("Jura-700.ttf")
		and is_equal_approx(edit_button.position.x, edit_x), "Hover font did not switch or shifted the next menu"):
		return
	if not dir.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not _check(root.get_texture().get_image().save_png(dir.path_join("TRENVOQ-верхняя-строка-наведение.png")) == OK, "Could not capture preview hover"):
			return
	file_button.mouse_exited.emit()
	if not _check(file_button.get_theme_font("font").resource_path.ends_with("Jura-500.ttf"), "Menu did not restore its idle font"):
		return
	print("TRENVOQ_SINGLE_TITLEBAR_PREVIEW_PASS")
	quit(0)
