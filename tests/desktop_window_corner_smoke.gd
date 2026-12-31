extends SceneTree

const THEME: Theme = preload("res://ui/themes/AuroraFoxTheme.tres")
var checks := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	failures += int(not ok)
	print(("PASS " if ok else "FAIL ") + label)
func settle() -> void:
	for i in range(8): await process_frame
func shape(s: StyleBoxFlat) -> bool:
	return s != null and s.corner_radius_top_left == 0 and s.corner_radius_top_right == 0 and s.corner_radius_bottom_left == 0 and s.corner_radius_bottom_right == 0 and s.shadow_size == 0 and s.shadow_offset == Vector2.ZERO and s.bg_color.a == 1.0 and s.draw_center
func run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED":
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.6).timeout
	var shared := THEME.get_stylebox(&"panel", &"PopupPanel") as StyleBoxFlat
	var group := get_nodes_in_group("desktop_popup_background")
	check(group.size() >= 5, "Expected production window surfaces: %d" % group.size())
	for node in group:
		var panel := node as Panel
		var s := panel.get_theme_stylebox(&"panel") as StyleBoxFlat
		check(panel.get_parent() is Window and not panel.get_parent() is PopupPanel, "Real Window " + str(panel.get_path()))
		check(shape(s), "Square opaque no shadow: %s radius=%d shadow=%d" % [panel.name,s.corner_radius_top_left,s.shadow_size])
		check(s.bg_color.is_equal_approx(shared.bg_color) and s.border_color.is_equal_approx(shared.border_color), "Palette preserved " + str(panel.name))
		check(s != shared, "Not alias to rounded preset " + str(panel.name))
	var runtime := main.get_node("EvolutionRuntime")
	var surface := runtime.get_node("UserControlSurface") as AuroraEvolutionUserControlSurface
	var view := main.find_child("DesktopViewMenu",true,false) as MenuButton
	var menu := view.get_popup()
	var selected_id := -1
	for i in menu.item_count:
		if menu.get_item_text(i) == "Управление развитием":
			selected_id = menu.get_item_id(i)
			break
	check(selected_id != -1, "Actual menu")
	for size in [Vector2i(560,460), Vector2i(960,620), Vector2i(1440,900)]:
		root.size = size
		root.content_scale_size = Vector2i.ZERO
		await settle()
		menu.id_pressed.emit(selected_id)
		await settle()
		var background := surface._popup.get_node("DesktopDialogBackground") as Panel
		check(surface._popup.visible and background.position.is_equal_approx(Vector2.ZERO) and background.size.is_equal_approx(Vector2(surface._popup.size)), "Actual Evolution covers window %s / %s" % [size,surface._popup.size])
		check(shape(background.get_theme_stylebox(&"panel") as StyleBoxFlat), "Evolution corners %s" % size)
		check(runtime.status().get("session_permission_level",-1) == 0, "Permission unchanged")
		surface._popup.hide()
		await settle()
	var normalizer := main.find_child("DesktopVisualTheme",true,false) as AuroraDesktopVisualTheme
	var pop := PopupPanel.new()
	main.add_child(pop)
	var inner := Panel.new()
	inner.add_to_group("desktop_popup_background")
	pop.add_child(inner)
	var button := surface._apply_button
	var button_before := button.get_theme_stylebox(&"normal")
	normalizer._apply_popup_styles(main)
	check(inner.get_theme_stylebox(&"panel") == shared, "Non-window grouped Panel keeps rounded preset")
	check(button.get_theme_stylebox(&"normal") == button_before, "Inner button style unchanged")
	check(pop.get_theme_stylebox(&"panel") == shared, "PopupPanel keeps rounded resource")
	check(shared.corner_radius_top_left == 18 and shared.shadow_size == 18, "Shared preset unchanged")
	var raw := preload("res://scripts/trenvoq_persistent_dialog.gd").create(main,"Fixture",Vector2i(200,200),shared)
	var raw_style := (raw.get_node("DesktopDialogBackground") as Panel).get_theme_stylebox(&"panel") as StyleBoxFlat
	check(shape(raw_style), "Late-created window square immediately")
	check(shared.corner_radius_top_left == 18 and shared.shadow_size == 18, "Shared source unchanged after constructor")
	main.queue_free()
	await settle()
	print("DESKTOP_WINDOW_CORNER_RESULT %d/%d" % [checks-failures,checks])
	quit(0 if failures == 0 else 1)
