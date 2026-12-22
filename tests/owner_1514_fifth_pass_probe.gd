extends SceneTree

var failed := false
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func _initialize() -> void:
	_run.call_deferred()

func _frames(n: int = 8) -> void:
	for i in range(n): await process_frame

func _menu_index(popup: PopupMenu, title: String) -> int:
	for i in range(popup.item_count):
		if popup.get_item_text(i)==title: return i
	return -1

func _run() -> void:
	root.gui_embed_subwindows=true
	root.get_node("AuroraUpdate").set_auto_check(false)
	root.size=Vector2i(1000,650)
	root.content_scale_size=root.size
	if FileAccess.file_exists("user://aurorafox_chats.json") or FileAccess.file_exists("user://aurorafox_chats.json.tmp"):
		push_error("Fresh isolated profile required")
		quit(2)
		return
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames()
	var store = main.chats
	store.add_message("user","Сообщение для выделения")
	store.add_message("assistant","Проверяем выделенный ответ")
	main.call("_render_active_chat")
	await _frames()
	main.input.text="Несвязанный черновик"
	main.input.grab_focus()
	main.input.select_all()
	var label := main.message_list.find_child("MessageContent",true,false) as RichTextLabel
	label.grab_focus()
	label.select_all()
	await _frames()
	check(label.get_selected_text()=="Сообщение для выделения","Failed to establish selected message fixture")
	var edit := main.find_child("DesktopEditMenu",true,false) as MenuButton
	var popup := edit.get_popup()
	edit.grab_focus()
	popup.about_to_popup.emit()
	var copy_i := _menu_index(popup,"Скопировать")
	var cut_i := _menu_index(popup,"Вырезать")
	var all_i := _menu_index(popup,"Выделить весь текст")
	check(label.get_selected_text()=="Сообщение для выделения" and not popup.is_item_disabled(copy_i) and popup.is_item_disabled(cut_i) and not popup.is_item_disabled(all_i),"Edit menu targeted unrelated editable draft")
	# Demonstrate ordinary copy menu targeting from current readable selection, not the clipboard itself in headless.
	var editable = main.input
	check(editable.text=="Несвязанный черновик","Draft unexpectedly changed")
	if not popup.is_item_disabled(cut_i):
		popup.id_pressed.emit(popup.get_item_id(cut_i))
	await _frames()
	check(editable.text=="Несвязанный черновик","Cut deleted unrelated draft")
	popup.id_pressed.emit(popup.get_item_id(copy_i))
	await _frames()
	if DisplayServer.get_name() != "headless":
		check(DisplayServer.clipboard_get()=="Сообщение для выделения","Copy took text from wrong target")
	var settings=main.get_node("SettingsOverlay")
	settings.show_settings("voice")
	await _frames()
	var field := settings.popup.find_child("SettingsSearch",true,false) as LineEdit
	var nav := settings.popup.find_child("SettingsNavigation",true,false) as Control
	field.text="Громкость"
	field.text_changed.emit(field.text)
	await _frames()
	settings.popup.hide()
	await _frames()
	settings.show_settings("updates")
	await _frames()
	check(field.text.is_empty() and nav.visible and settings.page_stack.current_tab==settings.nav_indices["updates"],"Opening another settings section retained hidden old navigation")
	settings.popup.hide()
	await _frames()
	root.size=Vector2i(560,460)
	root.content_scale_size=root.size
	main.call("_on_viewport_resized")
	await _frames()
	# Geometry-only: open an inert confirmation fixture; never authorize or run a tool.
	var dialog: ConfirmationDialog = main.security_review_dialog
	main.security_scope_summary.text="Подтвердите право тестировать все URL из scope. Будут выполнены ограниченные GET-запросы. Проверьте адреса, срок, private-lab и лимиты ниже."
	main.security_scope_view.text="Синтетическая строка для проверки чтения. ".repeat(30)
	main.call("_fit_security_review_dialog")
	dialog.popup(main.call("_security_review_bounds"))
	main.call_deferred("_fit_security_review_dialog")
	await _frames()
	var deny := dialog.get_cancel_button()
	var approve := dialog.get_ok_button()
	var bounds := Rect2(Vector2.ZERO,Vector2(dialog.size))
	print("CONFIRM_GEOM viewport=",main.get_viewport_rect()," root_visible=",root.get_visible_rect()," desired=",main.call("_security_review_bounds")," dialog=",dialog.size," scope=",main.security_scope_view.size," deny=",deny.get_global_rect()," approve=",approve.get_global_rect()," summary=",main.security_scope_summary.size)
	check(dialog.size.x<=root.size.x and dialog.size.y<=root.size.y and main.security_scope_view.size.y>=76 and bounds.encloses(deny.get_global_rect()) and bounds.encloses(approve.get_global_rect()) and bounds.encloses(main.security_scope_view.get_global_rect()),"Confirmation inaccessible: %s" % dialog.size)
	var capture := OS.get_environment("TRENVOQ_1514_FIFTH_PASS_CAPTURE")
	if not capture.is_empty() and DisplayServer.get_name() != "headless":
		await create_timer(0.20).timeout
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().save_png(capture)==OK,"Confirmation screenshot unavailable")
	dialog.hide()
	if not failed: print("TRENVOQ_FIFTH_PASS_REGRESSION_OK")
	quit(1 if failed else 0)
