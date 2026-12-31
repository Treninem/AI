extends SceneTree

class FixtureAI extends AIClient:
	func _ready() -> void: pass
	func is_available() -> bool: return false
	func runtime_info() -> Dictionary: return {"platform":"Linux","model_installed":false,"desktop":{"engine_installed":false,"running":false}}
	func warmup() -> Dictionary: return {"ok":false}

var failures:=0
var checks:=0
func _initialize(): run.call_deferred()
func check(ok:bool,label:String):
	checks+=1
	if not ok:
		failures+=1
		print("FAIL ",label)
func settle():
	for i in range(5): await process_frame
func fits(input:TextEdit)->bool:
	var font:=input.get_theme_font("font")
	var width:=font.get_string_size(input.placeholder_text,HORIZONTAL_ALIGNMENT_LEFT,-1,input.get_theme_font_size("font_size")).x
	var style:=input.get_theme_stylebox("normal")
	return width<=input.size.x-style.get_margin(SIDE_LEFT)-style.get_margin(SIDE_RIGHT)-14.0
func run():
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	var requested:=Vector2i(1280,900)
	match OS.get_environment("TQ_COMPOSER_SIZE"):
		"1": requested=Vector2i(1050,620)
		"2": requested=Vector2i(560,460)
	root.size=requested
	root.content_scale_size=requested
	Engine.max_fps=120
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main=(load("res://main.tscn") as PackedScene).instantiate()
	main.ai.free()
	main.ai=FixtureAI.new()
	root.add_child(main)
	await create_timer(0.7).timeout
	var input:TextEdit=main.input
	var title:=main.find_child("WelcomePrompt",true,false) as Label
	var subtitle:=main.find_child("WelcomeSubtitle",true,false) as Label
	var chat_button:=main.find_child("WelcomeChatButton",true,false) as Button
	var work_button:=main.find_child("WelcomeWorkButton",true,false) as Button
	var menu:PopupMenu=main.find_child("ComposerMore",true,false).get_popup()
	var timer:=input.get_node("TrenvoqComposerHintTimer") as Timer
	chat_button.pressed.emit()
	await settle()
	check(title.text=="Чем займёмся?","chat title")
	check(menu.get_item_index(117)==-1,"no folder action for Chat")
	var chat_hint:=input.placeholder_text
	check(not chat_hint.is_empty() and fits(input),"chat hint fits")
	for i in range(4):
		check(fits(input) and input.text.is_empty(),"Chat hint fits "+str(i))
		timer.timeout.emit()
	work_button.pressed.emit()
	await settle()
	print("STATE Work ",title.text," | ",subtitle.text," | ",input.placeholder_text," width=",input.size.x)
	check(title.text=="Что нужно сделать?","work title")
	check(subtitle.text.contains("рабочую папку"),"work guidance")
	check(input.placeholder_text!=chat_hint and not input.placeholder_text.is_empty(),"distinct Work hint")
	check(menu.get_item_index(117)>=0,"folder action exists")
	for i in range(5):
		check(fits(input) and input.text.is_empty(),"Work hint fits "+str(i))
		timer.timeout.emit()
	var home:=OS.get_environment("HOME")
	var fixture:=home.path_join("Documents")
	DirAccess.make_dir_recursive_absolute(fixture)
	menu.id_pressed.emit(117)
	await settle()
	var dialog:FileDialog=main.get("_inline_folder_dialog")
	print("STATE folder title=",dialog.title," dir=",dialog.current_dir," native=",dialog.use_native_dialog)
	check(dialog.title=="Выбрать рабочую папку","Russian title")
	check(dialog.ok_button_text=="Выбрать" and dialog.cancel_button_text=="Отмена","Russian actions")
	check(dialog.current_dir==fixture or dialog.current_dir==home or dialog.current_dir==OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS),"user directory rather than install")
	check(dialog.use_native_dialog and dialog.file_mode==FileDialog.FILE_MODE_OPEN_DIR and dialog.access==FileDialog.ACCESS_FILESYSTEM,"existing picker contract")
	var initial_chat:String=main.chats.active_chat_id
	dialog.canceled.emit()
	dialog.hide()
	check(main._inline_folder(main.chats.get_active_chat()).is_empty(),"cancel preserves unlinked folder")
	input.text="Черновик задачи"
	await settle()
	check(input.placeholder_text.is_empty() and timer.is_stopped(),"draft hides hints")
	menu.id_pressed.emit(117)
	await settle()
	dialog.dir_selected.emit(fixture)
	dialog.hide()
	await settle()
	check(main._inline_folder(main.chats.get_active_chat())==fixture,"explicit directory selection")
	check(input.text=="Черновик задачи" and main.chats.active_chat_id==initial_chat,"selection preserves draft and chat")
	menu.id_pressed.emit(117)
	await settle()
	check(dialog.current_dir==fixture,"reopen selected folder")
	dialog.hide()
	input.clear()
	await settle()
	check(not input.placeholder_text.is_empty() and fits(input),"clear restores Work hint")
	chat_button.pressed.emit()
	await settle()
	check(title.text=="Чем займёмся?" and menu.get_item_index(117)==-1,"return chat scope")
	check(not input.placeholder_text.is_empty() and fits(input),"return Chat hint")
	check(main.chats.active_chat_id==initial_chat and main._inline_folder(main.chats.get_active_chat())==fixture,"mode switch preserves linked directory")
	var other:=home.path_join("Other")
	DirAccess.make_dir_recursive_absolute(other)
	work_button.pressed.emit()
	menu.id_pressed.emit(117)
	await settle()
	check(not main.can_auto_apply_update(),"visible picker blocks restart")
	dialog.canceled.emit()
	dialog.hide()
	dialog.dir_selected.emit(other)
	check(main._inline_folder(main.chats.get_active_chat())==fixture,"late selection after cancellation rejected")
	menu.id_pressed.emit(117)
	await settle()
	chat_button.pressed.emit()
	dialog.dir_selected.emit(other)
	dialog.hide()
	check(main._inline_folder(main.chats.get_active_chat())==fixture,"late selection after mode change rejected")
	work_button.pressed.emit()
	menu.id_pressed.emit(117)
	await settle()
	main._new_chat()
	await settle()
	check(main.chats.active_chat_id!=initial_chat,"new chat")
	dialog.dir_selected.emit(other)
	dialog.hide()
	check(main._inline_folder(main.chats.get_active_chat()).is_empty() and main._inline_folder(main.chats.get_chat(initial_chat))==fixture,"late selection after chat change rejected")
	check(title.text=="Что нужно сделать?" and fits(input),"new Work chat mode/hint restored")
	chat_button.pressed.emit()
	await settle()
	check(input.accessibility_name=="Текст сообщения" and not input.tooltip_text.contains("Рабочая папка"),"Chat accessibility/help restored")
	work_button.pressed.emit()
	check(input.accessibility_name=="Описание задачи" and input.tooltip_text.contains("Рабочая папка"),"Work accessibility/help")
	main.chats.set_inline_work_folder(main.chats.active_chat_id,home.path_join("missing"))
	main._sync_inline_folder_button()
	menu.id_pressed.emit(117)
	await settle()
	check(dialog.current_dir==fixture or dialog.current_dir==home or dialog.current_dir==OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS),"invalid folder falls back to user location")
	dialog.canceled.emit()
	dialog.hide()
	check(main._inline_folder(main.chats.get_active_chat())==home.path_join("missing"),"fallback does not silently relink")
	print("WORK_COMPOSER_RESULT ",checks-failures,"/",checks)
	quit(1 if failures else 0)
