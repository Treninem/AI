extends SceneTree

const Chrome = preload("res://scripts/trenvoq_window_chrome_preview.gd")

func _initialize() -> void:
	_run.call_deferred()

func _require(condition: bool, detail: String) -> bool:
	if not condition:
		push_error(detail)
		quit(1)
	return condition

func _run() -> void:
	if not _require(Chrome.uses_native_client_layout("Windows")
		and not Chrome.uses_native_client_layout("Android")
		and not Chrome.uses_native_client_layout("Linux"), "The normal native client layout targets Windows only"):
		return
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size = Vector2i(1050, 620)
	var main := (load("res://main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	await process_frame
	await process_frame
	var active := Chrome.uses_native_client_layout(OS.get_name())
	var row := main.find_child("TrenvoqTitleRow", true, false) as HBoxContainer
	if not _require(row != null and row.has_meta(&"trenvoq_chrome_installed") == active
		and not root.borderless and not root.unresizable, "Normal Windows launch must activate the client style without replacing system controls"):
		return
	if not active and not _require(Chrome.install(main, false), "Could not install the native client-area layout for portable assertions"):
		return
	await process_frame
	await process_frame
	if not _require(not root.borderless and not root.unresizable and root.min_size == Vector2i(420, 340)
		and row.get_node_or_null("PreviewCaptionControls") == null
		and row.get_node_or_null("PreviewStatusTrailingGap") != null
		and row.get_node_or_null("DesktopFileMenu") != null
		and not Chrome.install(main, false), "Native titlebar must remain the only caption and layout must install once"):
		return
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	settings.show_settings()
	await process_frame
	await process_frame
	if not _require(settings.popup.visible
		and settings.get_meta(&"preview_caption_bar", null) != null, "The live settings view must join the approved client-area design"):
		return
	settings.popup.hide()
	await process_frame
	if not _require(not settings.popup.visible and not root.borderless, "Closing settings must not mutate system chrome"):
		return
	print("TRENVOQ_NATIVE_CLIENT_LAYOUT_PASS native_platform=", active)
	quit()
