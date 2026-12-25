extends RefCounted
## Approved desktop header, with single-row custom Windows caption controls.

const MINIMIZE_ICON := preload("res://assets/ui/caption/minimize.png")
const MAXIMIZE_ICON := preload("res://assets/ui/caption/maximize.png")
const RESTORE_ICON := preload("res://assets/ui/caption/restore.png")
const CLOSE_ICON := preload("res://assets/ui/caption/close.png")
const SIDEBAR_COLLAPSE := preload("res://assets/ui/caption/sidebar-collapse.svg")
const RESIZE_EDGE_WIDTH := 8.0
const DesktopLayout := preload("res://scripts/trenvoq_desktop_layout.gd")
const WORK_AREA_RESTORE := &"trenvoq_caption_work_area_restore"

static func _background(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	return style

static func _button(glyph: Texture2D, purpose: String, action: Callable) -> Button:
	var button := Button.new()
	button.icon = glyph
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.tooltip_text = purpose
	button.accessibility_name = purpose
	button.custom_minimum_size = Vector2(30, 30)
	button.add_theme_constant_override(&"icon_max_width", 19)
	button.add_theme_stylebox_override(&"normal", _background(Color.TRANSPARENT))
	button.add_theme_stylebox_override(&"hover", _background(Color("#2e1d43") if purpose != "Закрыть" else Color("#9b2954")))
	button.add_theme_stylebox_override(&"pressed", _background(Color("#3a2351")))
	button.pressed.connect(action)
	return button

static func uses_native_client_layout(platform: String) -> bool:
	return platform == "Windows"

static func install(main: Control, custom_caption := true) -> bool:
	var row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	var bar := main.find_child("TrenvoqTitleBar", true, false) as PanelContainer
	if row == null or bar == null or row.has_meta(&"trenvoq_chrome_installed"):
		return false
	var window := main.get_window()
	var sidebar := main.find_child("Sidebar", true, false) as ColorRect
	var sidebar_body := main.find_child("SidebarContent", true, false) as VBoxContainer
	var sidebar_margin := main.find_child("SidebarMargin", true, false) as MarginContainer
	var sidebar_toggle := main.find_child("DesktopSidebarToggle", true, false) as Button
	var mark := row.get_node_or_null("TrenvoqWordmark") as TextureRect
	if sidebar == null or sidebar_body == null or sidebar_toggle == null or mark == null:
		return false
	row.set_meta(&"trenvoq_chrome_installed", true)
	if custom_caption:
		bar.set_meta(DesktopLayout.STYLED_CAPTION_GEOMETRY, true)
		# Native Windows is configured borderless from creation. Do not change
		# frame style during a successful startup. Other platforms keep the
		# diagnostic custom-caption admission flow.
		if OS.get_name() != "Windows" or DisplayServer.get_name() == "headless":
			window.borderless = false
		# Reserve a dedicated 8 px hit area at the right/bottom. Shift the
		# content inset (including the external scrollbar) rather than stealing
		# mouse input from the scrollbar or the bottom action buttons.
		var content_inset := main.find_child("TrenvoqDesktopInset", true, false) as MarginContainer
		if content_inset != null:
			content_inset.add_theme_constant_override(&"margin_right", 9)
			content_inset.add_theme_constant_override(&"margin_bottom", 5)
	row.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	bar.add_theme_stylebox_override(&"panel", _background(Color.TRANSPARENT))
	# Keep the header above the compact sidebar overlay and chat backdrop.
	bar.z_index = 4
	var shared_wave := _use_shared_wave(main, sidebar)
	var logo_offset := MarginContainer.new()
	logo_offset.add_theme_constant_override(&"margin_left", 0)
	logo_offset.add_theme_constant_override(&"margin_top", -5)
	logo_offset.add_theme_constant_override(&"margin_bottom", 5)
	sidebar_body.add_child(logo_offset)
	sidebar_body.move_child(logo_offset, 0)
	mark.reparent(logo_offset, false)
	mark.custom_minimum_size = Vector2(102, 27)
	mark.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	if sidebar_margin != null:
		# Keep the sidebar widgets the same width, but align their left
		# gutter to the marked inset. The footer follows the lower guide.
		sidebar_margin.add_theme_constant_override(&"margin_left", 4)
		sidebar_margin.add_theme_constant_override(&"margin_right", 28)
		sidebar_margin.add_theme_constant_override(&"margin_top", 0)
		# The marked line is the account text baseline, not the footer rectangle.
		sidebar_margin.add_theme_constant_override(&"margin_bottom", -2)
	var search := sidebar_body.get_node_or_null("TrenvoqSidebarSearch") as PanelContainer
	if search != null:
		var search_right := MarginContainer.new()
		search_right.add_theme_constant_override(&"margin_right", 15)
		sidebar_body.add_child(search_right)
		sidebar_body.move_child(search_right, search.get_index())
		search.reparent(search_right, false)
		search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var search_editor := search.find_child("ChatSearch", true, false) as LineEdit
		if search_editor != null:
			search_editor.custom_minimum_size.y = 27
	_style_preview_account(main)
	sidebar_toggle.reparent(row, false)
	row.move_child(sidebar_toggle, 0)
	sidebar_toggle.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	sidebar_toggle.custom_minimum_size = Vector2(30, 30)
	sidebar_toggle.add_theme_constant_override(&"icon_max_width", 24)
	sidebar_toggle.icon = SIDEBAR_COLLAPSE
	var sync_sidebar_icon := func():
		row.queue_sort()
	sidebar.visibility_changed.connect(sync_sidebar_icon)
	sync_sidebar_icon.call()
	var rail := main.find_child("TrenvoqSidebarIconRail", true, false) as PanelContainer
	if rail != null:
		var frame := rail.get_theme_stylebox(&"panel").duplicate() as StyleBoxFlat
		if frame != null:
			frame.set_border_width_all(0)
			if shared_wave:
				frame.draw_center = false
			rail.add_theme_stylebox_override(&"panel", frame)
	var menu_font = preload("res://assets/fonts/settings/Jura-500.ttf")
	var active_menu_font = preload("res://assets/fonts/settings/Jura-700.ttf")
	for menu_name in ["DesktopSidebarToggle", "DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		var menu := row.get_node_or_null(menu_name) as MenuButton
		if menu != null:
			menu.add_theme_font_override(&"font", menu_font)
			menu.add_theme_font_size_override(&"font_size", 13)
			menu.custom_minimum_size.y = 30.0
			for state in [&"normal", &"hover", &"pressed", &"focus"]:
				var menu_style := menu.get_theme_stylebox(state).duplicate() as StyleBox
				menu_style.set_content_margin(SIDE_LEFT, 2.5)
				menu_style.set_content_margin(SIDE_RIGHT, 2.5)
				menu_style.set_content_margin(SIDE_TOP, 2.5)
				menu_style.set_content_margin(SIDE_BOTTOM, 7.5)
				menu.add_theme_stylebox_override(state, menu_style)
			menu.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			var measured_width := maxf(menu_font.get_string_size(menu.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x,
				active_menu_font.get_string_size(menu.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x)
			menu.custom_minimum_size.x = ceilf(measured_width) + 5.0
			_style_menu_interaction(menu, menu_font, active_menu_font)
	main.set_meta(&"preview_raised_mode", true)
	var mode_badge := main.find_child("CurrentModeBadge", true, false) as MarginContainer
	if mode_badge != null:
		mode_badge.add_theme_constant_override(&"margin_top", -2)
		mode_badge.add_theme_constant_override(&"margin_bottom", 2)
	var capsule_offset := main.find_child("WelcomeModeOffset", true, false) as MarginContainer
	if capsule_offset != null:
		capsule_offset.add_theme_constant_override(&"margin_top", -14)
		capsule_offset.add_theme_constant_override(&"margin_bottom", 14)
	var status := row.get_node_or_null("MainStatus") as Label
	var status_gap := Control.new()
	status_gap.name = "PreviewStatusTrailingGap"
	status_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(status_gap)
	if status != null:
		row.move_child(status_gap, status.get_index() + 1)
	var fit_status_gap := func() -> void:
		# When the status label is hidden in compact mode the flexible space
		# must not vanish with it: it is the blank draggable header beside
		# Help and keeps all three caption buttons against the right edge.
		if custom_caption and not bool(bar.get_meta(&"trenvoq_native_caption_policy",false)):
			if main.is_inside_tree() and main.get_viewport() != null:
				DesktopLayout.fit_styled_caption_geometry(bar, row, mark, main.get_viewport_rect().size)
			return
		status_gap.size_flags_horizontal = Control.SIZE_FILL
		status_gap.visible = status != null and status.visible and window.size.x > 600
		status_gap.custom_minimum_size.x = roundf(145.0 * clampf((window.size.x - 600.0) / 300.0, 0.0, 1.0))
	if status != null:
		status.visibility_changed.connect(fit_status_gap)
	var resize_bar := func() -> void:
		if not main.is_inside_tree() or main.get_viewport() == null:
			return
		if custom_caption and not bool(bar.get_meta(&"trenvoq_native_caption_policy",false)):
			fit_status_gap.call()
			return
		bar.custom_minimum_size.y = 34.0
		row.add_theme_constant_override(&"separation", 3)
		mark.custom_minimum_size = Vector2(92 if window.size.x < 600 else 112, 27)
		fit_status_gap.call()
	window.size_changed.connect(resize_bar)
	resize_bar.call()
	main.tree_exiting.connect(func():
		# Changing native decorations during quit emits a resize into other
		# teardown callbacks whose viewports may already have gone away.
		if is_instance_valid(window) and window.size_changed.is_connected(resize_bar):
			window.size_changed.disconnect(resize_bar)
	, CONNECT_ONE_SHOT)

	if custom_caption:
		var pending := {"drag": false, "start": Vector2.ZERO}
		row.gui_input.connect(func(event: InputEvent) -> void:
			if not window.borderless or bool(bar.get_meta(&"trenvoq_native_caption_policy",false)):
				pending.drag = false
				return
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
				if not event.pressed:
					pending.drag = false
					return
				row.accept_event()
				if event.double_click:
					pending.drag = false
					_toggle_maximize(window)
				elif window.has_meta(WORK_AREA_RESTORE):
					# Wait for real motion before restoring, so a click/double click
					# never leaves the work-area alternative stuck.
					pending.drag = true
					pending.start = event.position
				else:
					window.start_drag()
			elif event is InputEventMouseMotion and pending.drag:
				if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
					pending.drag = false
					return
				if event.position.distance_to(pending.start) >= 4.0:
					pending.drag = false
					row.accept_event()
					var pointer := DisplayServer.mouse_get_position()
					var fraction := clampf(float(pointer.x - window.position.x) / maxf(1.0, window.size.x), 0.0, 1.0)
					var pointer_y := clampi(pointer.y - window.position.y, 0, 32)
					_toggle_maximize(window)
					window.position = pointer - Vector2i(roundi(window.size.x * fraction), pointer_y)
					window.start_drag()
		)
	if status != null:
		status.mouse_filter = Control.MOUSE_FILTER_IGNORE
		status.custom_minimum_size.y = 30.0
		status.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if custom_caption:
		var group := HBoxContainer.new()
		group.name = "PreviewCaptionControls"
		group.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		group.add_theme_constant_override(&"separation", 0)
		row.add_child(group)
		group.add_child(_button(MINIMIZE_ICON, "Свернуть", func(): window.mode = Window.MODE_MINIMIZED))
		var zoom := _button(MAXIMIZE_ICON, "Развернуть", func(): _toggle_maximize(window))
		zoom.name = "PreviewCaptionZoom"
		group.add_child(zoom)
		var resize_edges := _install_resize_grips(main, window)
		var sync_zoom := func():
			if not is_instance_valid(zoom) or not is_instance_valid(resize_edges): return
			var maximized := is_caption_maximized(window)
			_sync_maximize_icon(zoom, maximized)
			var allow_resize := window.borderless and window.mode == Window.MODE_WINDOWED and not maximized and not window.unresizable
			if resize_edges.visible != allow_resize:
				resize_edges.visible = allow_resize
		var frame_tree := main.get_tree()
		frame_tree.process_frame.connect(sync_zoom)
		main.tree_exiting.connect(func():
			if is_instance_valid(frame_tree) and frame_tree.process_frame.is_connected(sync_zoom):
				frame_tree.process_frame.disconnect(sync_zoom)
		, CONNECT_ONE_SHOT)
		sync_zoom.call()
		group.add_child(_button(CLOSE_ICON, "Закрыть", func(): window.close_requested.emit()))
		_guard_caption_layout(main, window, bar, row, group, resize_edges, resize_bar)
	var bar_margin := row.get_parent() as MarginContainer
	bar_margin.add_theme_constant_override(&"margin_left", 7)
	bar_margin.add_theme_constant_override(&"margin_right", 9) # Move the caption group right by half a visible glyph.
	var settings := main.get_node_or_null("SettingsOverlay") as AuroraSettingsOverlay
	if settings != null and settings.popup != null:
		settings.set_meta(&"preview_caption_bar", bar)
		_install_settings_join(bar, settings.popup)
		settings.popup.visibility_changed.connect(func() -> void:
			bar_margin.add_theme_constant_override(&"margin_left", 3 if settings.popup.visible else 7)
		)
	return true

# Geometry is checked after layout frames, not after model availability.
# The same guard detects a clipped/missing header after resize or a failed
# custom layout. Once admitted, two bad frames allow the container to settle.
static func _caption_layout_ready(bar: Control, row: Control, group: Control) -> bool:
	if not is_instance_valid(bar) or not is_instance_valid(row) or not is_instance_valid(group):
		return false
	if not bar.is_visible_in_tree() or not row.is_visible_in_tree() or not group.is_visible_in_tree():
		return false
	var viewport := bar.get_viewport_rect()
	var bar_rect := bar.get_global_rect()
	var row_rect := row.get_global_rect()
	# Permit small rounding differences from client scaling, but no clipping.
	var bounds := viewport.grow(1.0)
	if bar_rect.size.y < 30.0 or bar_rect.position.y > viewport.position.y + 16.0 or not bounds.encloses(bar_rect):
		return false
	if not bar_rect.grow(1.0).encloses(row_rect) or not row_rect.grow(1.0).encloses(group.get_global_rect()):
		return false
	var controls: Array[Control] = []
	for menu_name in ["DesktopFileMenu", "DesktopEditMenu", "DesktopViewMenu", "DesktopHelpMenu"]:
		var menu := row.get_node_or_null(menu_name) as Control
		if menu == null:
			return false
		controls.append(menu)
	if group.get_child_count() != 3:
		return false
	for caption in group.get_children():
		if not caption is Button:
			return false
		controls.append(caption)
	for control in controls:
		var rect := control.get_global_rect()
		if not control.is_visible_in_tree() or (control is BaseButton and (control as BaseButton).disabled) or control.mouse_filter == Control.MOUSE_FILTER_IGNORE or rect.size.x < 20.0 or rect.size.y < 20.0 or not bounds.encloses(rect) or not row_rect.grow(1.0).encloses(rect):
			return false
	return true

# Native client and logical viewport are different coordinate spaces. Compare
# only the root Window size with the platform's client-size report, not a
# stretched logical viewport with physical pixels.
static func _native_client_geometry_ready(window: Window) -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	if window == null or window.unresizable:
		return false
	var native_size := DisplayServer.window_get_size(window.get_window_id())
	return native_size.x > 0 and native_size.y > 0 and absi(native_size.x-window.size.x) <= 2 and absi(native_size.y-window.size.y) <= 2

static func _native_menu_ready(main: Control, bar: Control, row: Control) -> bool:
	if not is_instance_valid(bar) or not is_instance_valid(row) or not bar.is_visible_in_tree() or not row.is_visible_in_tree(): return false
	var window := main.get_window()
	if window == null or window.borderless or not _native_client_geometry_ready(window): return false
	var group := main.find_child("PreviewCaptionControls",true,false) as Control
	var grips := main.find_child("TrenvoqCaptionResizeGrips",true,false) as Control
	if (group != null and group.is_visible_in_tree()) or (grips != null and grips.is_visible_in_tree()):return false
	var viewport := bar.get_viewport_rect();var br := bar.get_global_rect();var rr := row.get_global_rect()
	if br.size.y < 30.0 or br.position.y > viewport.position.y+16.0 or not viewport.grow(1.0).encloses(br) or not br.grow(1.0).encloses(rr):return false
	for name in ["DesktopSidebarToggle","DesktopFileMenu","DesktopEditMenu","DesktopViewMenu","DesktopHelpMenu"]:
		var button := row.get_node_or_null(name) as BaseButton
		if button==null or not button.is_visible_in_tree() or button.disabled or button.mouse_filter==Control.MOUSE_FILTER_IGNORE:return false
		var rect:=button.get_global_rect()
		if rect.size.x<20.0 or rect.size.y<20.0 or not rr.grow(1.0).encloses(rect):return false
	return true

static func startup_controls_ready(main: Control) -> bool:
	var bar := main.find_child("TrenvoqTitleBar", true, false) as Control
	var row := main.find_child("TrenvoqTitleRow", true, false) as Control
	if not is_instance_valid(bar) or bool(bar.get_meta(&"trenvoq_caption_transition_pending",false)):return false
	if bool(bar.get_meta(&"trenvoq_native_caption_policy",false)):return _native_menu_ready(main,bar,row)
	var group := main.find_child("PreviewCaptionControls", true, false) as Control
	var window := main.get_window()
	if OS.get_name() == "Windows" and DisplayServer.get_name() != "headless" and not window.borderless:
		return false
	return _caption_layout_ready(bar, row, group) and _native_client_geometry_ready(window)

static func _guard_caption_layout(main: Control, window: Window, bar: Control, row: Control, group: Control, resize_edges: Control, resize_bar: Callable) -> void:
	var tree := main.get_tree()
	var cold_windows := OS.get_name() == "Windows" and DisplayServer.get_name() != "headless"
	var initial_phase := "custom" if cold_windows else "native_start"
	var state := {"phase":initial_phase,"good":0,"bad":0,"refit":false,"retries":0,"last_check":0}
	bar.set_meta(&"trenvoq_caption_transition_pending",true)
	bar.set_meta(&"trenvoq_caption_phase",initial_phase)
	var refit := func() -> void:
		if not main.is_inside_tree() or not is_instance_valid(bar) or not is_instance_valid(row):return
		# An ordinary window must have its app menu. This runs before any
		# successful-layout assumption; the previous guard never retried an
		# initially invalid native-framed menu until the user resized it.
		if bar.get_parent() is CanvasItem and (bar.get_parent() as CanvasItem).is_visible_in_tree():
			bar.show()
			row.show()
		if main.has_method("_on_viewport_resized"):main.call("_on_viewport_resized")
		resize_bar.call()
		bar.update_minimum_size();bar.queue_sort();row.queue_sort()
		_queue_caption_redraw(bar)
		bar.set_meta(&"trenvoq_caption_refit_count",int(bar.get_meta(&"trenvoq_caption_refit_count",0))+1)
	var settle := func() -> void:
		if state.refit or not main.is_inside_tree():return
		state.refit=true;state.good=0;state.bad=0
		bar.set_meta(&"trenvoq_caption_transition_pending",true)
		refit.call_deferred()
		await tree.process_frame
		if not main.is_inside_tree() or not is_instance_valid(bar):return
		refit.call()
		await tree.process_frame
		if not main.is_inside_tree() or not is_instance_valid(bar):return
		state.refit=false;state.good=0;state.bad=0
	var fallback := func() -> void:
		state.phase="native_fallback";state.good=0;state.bad=0;state.retries=0
		bar.set_meta(&"trenvoq_caption_phase","native_fallback")
		bar.set_meta(&"trenvoq_native_caption_policy",true)
		bar.set_meta(DesktopLayout.STYLED_CAPTION_GEOMETRY,false)
		bar.set_meta(&"trenvoq_caption_transition_pending",true)
		window.borderless=false
		if is_instance_valid(group):group.hide();group.mouse_filter=Control.MOUSE_FILTER_IGNORE
		if is_instance_valid(resize_edges):resize_edges.hide();resize_edges.mouse_filter=Control.MOUSE_FILTER_IGNORE
		settle.call()
		push_warning("TRENVOQ_CUSTOM_CAPTION_INCOMPLETE: restored one OS frame and app menu")
	var check := func():
		if not is_instance_valid(window) or not main.is_inside_tree() or state.refit:return
		if DisplayServer.get_name() != "headless" and window.mode in [Window.MODE_MINIMIZED,Window.MODE_FULLSCREEN,Window.MODE_EXCLUSIVE_FULLSCREEN]:
			state.good=0;state.bad=0;return
		var ready:=_native_menu_ready(main,bar,row) if state.phase=="native_fallback" else (_caption_layout_ready(bar,row,group) and _native_client_geometry_ready(window))
		if ready:
			state.good+=1;state.bad=0
			if state.good>=2:
				if state.phase=="native_start":
					state.phase="custom";state.retries=0;bar.set_meta(&"trenvoq_caption_phase","custom")
					if DisplayServer.get_name()!="headless":window.borderless=true
					settle.call()
				else:
					bar.set_meta(&"trenvoq_caption_transition_pending",false)
					state.retries=0
			return
		state.good=0;state.bad+=1
		bar.set_meta(&"trenvoq_caption_transition_pending",true)
		if state.bad>=3:
			if state.retries<2:
				state.retries+=1;settle.call()
			elif state.phase!="native_fallback":fallback.call()
			# If the OS-framed menu itself remains invalid, do not flap or
			# declare readiness. A later real resize can recover it.
	var on_resize := func():
		if not main.is_inside_tree() or state.refit:return
		state.good=0;state.bad=0;state.retries=0
		settle.call_deferred()
	window.size_changed.connect(on_resize)
	tree.process_frame.connect(check)
	main.tree_exiting.connect(func():
		if is_instance_valid(tree) and tree.process_frame.is_connected(check):tree.process_frame.disconnect(check)
		if is_instance_valid(window) and window.size_changed.is_connected(on_resize):window.size_changed.disconnect(on_resize)
	,CONNECT_ONE_SHOT)
	# A launch override or failed initial native style keeps the OS frame;
	# never try to repair it with a second cold-start decoration transition.
	if cold_windows and not window.borderless:
		fallback.call()
	else:
		# Bounded initial reflow independent of successful geometry.
		settle.call_deferred()

static func _queue_caption_redraw(node: Node) -> void:
	if node is CanvasItem:
		(node as CanvasItem).queue_redraw()
	for child in node.get_children():
		_queue_caption_redraw(child)

static func _install_resize_grips(main: Control, window: Window) -> Control:
	# Right/bottom use the dedicated content gutter; corners are wider.
	const EDGE := 6.0
	const CORNER := 12.0
	var layer := Control.new()
	layer.name = "TrenvoqCaptionResizeGrips"
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_TOP_LEFT, Control.CURSOR_FDIAGSIZE, Vector4(0, 0, 0, 0), Vector4(0, 0, CORNER, CORNER))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_TOP, Control.CURSOR_VSIZE, Vector4(0, 0, 1, 0), Vector4(CORNER, 0, -CORNER, EDGE))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_TOP_RIGHT, Control.CURSOR_BDIAGSIZE, Vector4(1, 0, 1, 0), Vector4(-CORNER, 0, 0, CORNER))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_LEFT, Control.CURSOR_HSIZE, Vector4(0, 0, 0, 1), Vector4(0, CORNER, EDGE, -CORNER))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_RIGHT, Control.CURSOR_HSIZE, Vector4(1, 0, 1, 1), Vector4(-RESIZE_EDGE_WIDTH, CORNER, 0, -CORNER))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_BOTTOM_LEFT, Control.CURSOR_BDIAGSIZE, Vector4(0, 1, 0, 1), Vector4(0, -CORNER, CORNER, 0))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_BOTTOM, Control.CURSOR_VSIZE, Vector4(0, 1, 1, 1), Vector4(CORNER, -RESIZE_EDGE_WIDTH, -CORNER, 0))
	_resize_grip(layer, window, DisplayServer.WINDOW_EDGE_BOTTOM_RIGHT, Control.CURSOR_FDIAGSIZE, Vector4(1, 1, 1, 1), Vector4(-CORNER, -CORNER, 0, 0))
	return layer

static func _resize_grip(layer: Control, window: Window, edge: DisplayServer.WindowResizeEdge, cursor: Control.CursorShape, anchors: Vector4, offsets: Vector4) -> void:
	var grip := Control.new()
	grip.name = "ResizeEdge%d" % edge
	grip.mouse_filter = Control.MOUSE_FILTER_STOP
	grip.mouse_default_cursor_shape = cursor
	layer.add_child(grip)
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		grip.set_anchor(side, anchors[side])
		grip.set_offset(side, offsets[side])
	grip.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and window.mode == Window.MODE_WINDOWED and not is_caption_maximized(window) and not window.unresizable:
			grip.accept_event()
			window.start_resize(edge)
	)

static func _style_preview_account(main: Control) -> void:
	var shell := main.find_child("TrenvoqSidebarAccount", true, false) as PanelContainer
	var row := main.find_child("DesktopAccountRow", true, false) as HBoxContainer
	var label := main.find_child("DesktopAccountButton", true, false) as Button
	var arrow := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	if shell == null or row == null or label == null or arrow == null:
		return
	shell.add_theme_stylebox_override(&"panel", StyleBoxEmpty.new())
	label.add_theme_stylebox_override(&"normal", StyleBoxEmpty.new())
	# The fixed account lane is wide enough for the idle label. Keep the
	# highlight but give its text the same space in every interaction state.
	for state in [&"hover", &"pressed", &"focus", &"disabled", &"hover_pressed"]:
		if not label.has_theme_stylebox_override(state):
			continue
		var style := label.get_theme_stylebox(state).duplicate() as StyleBox
		style.set_content_margin(SIDE_LEFT, 0)
		style.set_content_margin(SIDE_RIGHT, 0)
		label.add_theme_stylebox_override(state, style)
	# Keep the visual baseline while trimming the transparent vertical targets.
	shell.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.custom_minimum_size.y = 24.0
	arrow.custom_minimum_size.y = 24.0
	label.icon = preload("res://assets/ui/caption/account-owner-clear.png")
	label.add_theme_font_size_override(&"font_size", label.get_theme_font_size(&"font_size") + 1)
	label.add_theme_constant_override(&"icon_max_width", 19)
	label.add_theme_constant_override(&"h_separation", label.get_theme_constant(&"h_separation") + 3)
	row.add_theme_constant_override(&"separation", 1)
	label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	arrow.icon = preload("res://assets/ui/caption/account-up.svg")
	arrow.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	# A stable lane keeps the visible chevron on the guide, regardless
	# of the account display name. Existing ellipsis and tooltip remain.
	label.custom_minimum_size.x = 89.0


static func _use_shared_wave(main: Control, sidebar: ColorRect) -> bool:
	# Use the one fullscreen texture for both panes; a separately stretched
	# sidebar image would restart the pattern at its edge as the window resizes.
	var backdrop := main.find_child("TrenvoqDesktopBackground", true, false) as TextureRect
	if backdrop == null or backdrop.texture == null or not backdrop.visible:
		return false
	var sidebar_art := sidebar.get_node_or_null("TrenvoqDesktopSidebar") as TextureRect
	if sidebar_art != null:
		sidebar_art.hide()
	sidebar.color = Color.TRANSPARENT
	var messages := main.find_child("MessagesMargin", true, false) as Control
	var chat_pane := messages.get_parent() as Control if messages != null else null
	if chat_pane != null:
		var tint := ColorRect.new()
		tint.name = "TrenvoqChatPaneTint"
		tint.color = Color(0.013, 0.008, 0.043, 0.22)
		tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		backdrop.add_child(tint)
		var status := main.find_child("MainStatus", true, false) as Label
		var fit_tint := func():
			var rect := chat_pane.get_global_rect()
			var top := rect.position.y
			if status != null and status.is_visible_in_tree():
				var status_rect := status.get_global_rect()
				var font := status.get_theme_font(&"font")
				var font_size := status.get_theme_font_size(&"font_size")
				# Bottom of a capital glyph in a vertically centred one-line label.
				top = roundf(status_rect.get_center().y - font.get_height(font_size) * 0.5 + font.get_ascent(font_size))
			tint.position = Vector2(rect.position.x, top) - backdrop.get_global_rect().position
			tint.size = Vector2(rect.size.x, maxf(0.0, rect.end.y - top))
		chat_pane.item_rect_changed.connect(fit_tint)
		backdrop.item_rect_changed.connect(fit_tint)
		if status != null:
			status.item_rect_changed.connect(fit_tint)
			status.visibility_changed.connect(fit_tint)
		fit_tint.call_deferred()
	return true

static func _install_settings_join(bar: PanelContainer, popup: Window) -> void:
	var surface := popup.find_child("SettingsWindowBackground", true, false) as Panel
	var page := popup.find_child("SettingsRoot", true, false) as VBoxContainer
	if surface == null or page == null:
		return
	var solid := surface.get_theme_stylebox(&"panel") as StyleBoxFlat
	if solid == null:
		return
	var outline := solid.duplicate() as StyleBoxFlat
	outline.border_color = Color("#8024e3")
	outline.border_width_left = 1
	outline.border_width_right = 1
	outline.border_width_bottom = 1
	outline.corner_radius_bottom_left = 20
	outline.corner_radius_bottom_right = 20
	surface.add_theme_stylebox_override(&"panel", outline)
	var inset := page.get_parent() as MarginContainer
	inset.add_theme_constant_override(&"margin_top", 0)
	page.add_theme_constant_override(&"separation", 3)
	var back := page.find_child("SettingsDoneButton", true, false) as Button
	if back != null:
		back.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	# Fade into the exact settings fill above the page. Paint behind the controls,
	# across the entire inner shell width (including its 3px side insets).
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.12, 0.56, 1.0])
	var start := solid.bg_color
	start.a = 0.0
	var low := start
	low.a = 0.10
	var high := start
	high.a = 0.78
	gradient.colors = PackedColorArray([start, low, high, solid.bg_color])
	var ramp := GradientTexture2D.new()
	ramp.gradient = gradient
	ramp.width = 2
	ramp.height = 96
	ramp.fill_from = Vector2.ZERO
	ramp.fill_to = Vector2.DOWN
	# Node2D keeps the band out of container layout; draw its entire subtree behind the title bar.
	var paint := Node2D.new()
	paint.show_behind_parent = true
	paint.name = "PreviewSettingsHeaderPaint"
	bar.add_child(paint)
	var fade := TextureRect.new()
	fade.name = "PreviewSettingsHeaderFade"
	fade.texture = ramp
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	paint.add_child(fade)
	var fit := func() -> void:
		var r := bar.get_global_rect()
		fade.position = Vector2(-r.position.x, 0)
		fade.size = Vector2(bar.get_viewport_rect().size.x, r.size.y)
	bar.item_rect_changed.connect(fit)
	popup.visibility_changed.connect(func():
		fade.visible = popup.visible
		fit.call()
	)
	fade.visible = popup.visible
	fit.call()

static func _style_menu_interaction(menu: MenuButton, normal: Font, active: Font) -> void:
	var popup := menu.get_popup()
	var pointer := {"inside": false}
	menu.mouse_entered.connect(func() -> void:
		pointer.inside = true
		menu.add_theme_font_override(&"font", active)
	)
	menu.mouse_exited.connect(func() -> void:
		pointer.inside = false
		if not popup.visible:
			menu.add_theme_font_override(&"font", normal)
	)
	menu.button_down.connect(func() -> void: menu.add_theme_font_override(&"font", active))
	menu.about_to_popup.connect(func() -> void: menu.add_theme_font_override(&"font", active))
	popup.popup_hide.connect(func() -> void:
		menu.add_theme_font_override(&"font", active if pointer.inside else normal)
	)

static func _sync_maximize_icon(button: Button, maximized: bool) -> void:
	var current := RESTORE_ICON if maximized else MAXIMIZE_ICON
	if button.icon == current:
		return
	button.icon = current
	button.tooltip_text = "Восстановить размер окна" if maximized else "Развернуть"
	button.accessibility_name = button.tooltip_text

static func is_caption_maximized(window: Window) -> bool:
	return window.mode == Window.MODE_MAXIMIZED or window.has_meta(WORK_AREA_RESTORE)

static func _toggle_maximize(window: Window) -> void:
	if window.has_meta(WORK_AREA_RESTORE):
		var restore: Rect2i = window.get_meta(WORK_AREA_RESTORE)
		window.remove_meta(WORK_AREA_RESTORE)
		if window.mode != Window.MODE_WINDOWED:
			window.mode = Window.MODE_WINDOWED
		window.size = restore.size
		window.position = restore.position
		return
	if window.mode == Window.MODE_MAXIMIZED:
		window.mode = Window.MODE_WINDOWED
		return
	if OS.get_name() == "Windows" and window.borderless and window.mode == Window.MODE_WINDOWED:
		# Godot's Windows borderless maximize can remain WINDOWED on a
		# taskbar monitor and silently become FULLSCREEN without a taskbar.
		# Our caption owns this reversible work-area state explicitly.
		var usable := DisplayServer.screen_get_usable_rect(window.current_screen)
		if not usable.has_area() or usable.size.x < window.min_size.x or usable.size.y < window.min_size.y:
			return
		window.set_meta(WORK_AREA_RESTORE, Rect2i(window.position, window.size))
		window.position = usable.position
		window.size = usable.size
		return
	window.mode = Window.MODE_MAXIMIZED
