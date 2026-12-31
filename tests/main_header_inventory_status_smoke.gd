extends SceneTree

class FixtureAI extends AIClient:
	var info: Dictionary = {}
	var available_fixture := true
	var warmups := 0
	var reads := 0
	func _ready() -> void: pass
	func is_available() -> bool: return available_fixture
	func runtime_info() -> Dictionary:
		reads += 1
		return info.duplicate(true)
	func warmup() -> Dictionary:
		warmups += 1
		return {"ok":false}

var n := 0
var failures := 0
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	n += 1
	if not ok:
		failures += 1
		print("FAIL ",label)
func info(model: bool, engine: bool, running: bool, starting := false, platform := "Windows", android := false) -> Dictionary:
	return {"platform":platform,"model_installed":model,"desktop":{"engine_installed":engine,"running":running,"starting":starting},"android":{"llama_cpp":android},"last_local_request_sequence":0,"last_local_request_outcome":"not_run"}
func expect(main: Node, token: String, color: Color, label: String) -> void:
	var full: Label = main.status
	var compact: Label = main.find_child("TrenvoqCompactStatus",true,false)
	print("STATE ",label," ",full.text," ",full.get_theme_color("font_color")," compact=",compact.text," tooltip=",full.tooltip_text)
	check(full.text.contains(token),label+" text")
	check(full.get_theme_color("font_color")==color,label+" color")
	check(full.tooltip_text.contains(token),label+" tooltip")
	check(compact.text==full.text and compact.get_theme_color("font_color")==color and compact.tooltip_text==full.tooltip_text,label+" compact parity")
func run() -> void:
	if DisplayServer.get_name()!="headless" or OS.get_environment("TQ_STATUS_FIXTURE")!="SYNTHETIC_ISOLATED":quit(90);return
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main=(load("res://main.tscn") as PackedScene).instantiate()
	var fake:=FixtureAI.new()
	fake.info=info(true,true,false)
	main.ai.free()
	main.ai=fake
	root.add_child(main)
	for i in range(2): await process_frame
	check(main.status.get_theme_color("font_color")!=main.GREEN,"startup inventory never green before deferred refresh")
	await create_timer(0.7).timeout
	var co=main.get_node("CoreStatusCoordinator")
	expect(main,"служба не запущена",main.MUTED,"installed_stopped")
	var cases=[
		[info(true,true,true),"служба запущена"],
		[info(true,true,false,true),"служба запускается"],
		[info(true,false,false),"движок не установлен"],
		[info(false,true,false),"модель отсутствует"],
		[info(false,false,false),"не готов"],
		[info(true,true,false,false,"Android",true),"ответ не проверен"],
		[info(true,false,false,false,"Android",false),"среда запуска недоступна"],
		[info(true,true,false,false,"Linux"),"ответ не проверен"]
	]
	for i in range(cases.size()):
		fake.info=cases[i][0]
		await co.refresh_now()
		expect(main,cases[i][1],main.MUTED,"inventory_"+str(i))
	fake.info=info(true,true,false)
	root.content_scale_size=Vector2i.ZERO
	root.size=Vector2i(560,460)
	for i in range(8): await process_frame
	await co.refresh_now()
	expect(main,"служба не запущена",main.MUTED,"resize_inventory")
	var compact: Label=main.find_child("TrenvoqCompactStatus",true,false)
	print("HEADER_GEOMETRY root=",root.size," viewport=",root.get_visible_rect().size," full=",main.status.visible," compact=",compact.visible)
	check(root.get_visible_rect().size.x<600.0 and not main.status.visible and compact.visible,"actual compact presentation")
	root.size=Vector2i(1050,620)
	for i in range(8): await process_frame
	check(root.get_visible_rect().size.x>=600.0 and main.status.visible and not compact.visible,"actual full presentation")
	expect(main,"служба не запущена",main.MUTED,"restored_full_inventory")
	print("HEADER_GEOMETRY root=",root.size," viewport=",root.get_visible_rect().size," full=",main.status.visible," compact=",compact.visible)
	main.request_busy=true
	fake.info=info(true,true,true)
	await co.refresh_now()
	expect(main,"служба не запущена",main.MUTED,"busy_inventory_kept")
	main.request_busy=false
	main._set_chat_status("Черновик конкретного чата",true)
	await co.refresh_now()
	expect(main,"Черновик конкретного чата",main.GREEN,"chat_scope_kept")
	main._new_chat()
	await co.refresh_now()
	expect(main,"служба запущена",main.MUTED,"inventory_restored_on_new_chat")
	main._set_status("Ответ получен от локального ядра",true)
	await co.refresh_now()
	expect(main,"Ответ получен от локального ядра",main.GREEN,"completed")
	main._set_status("Последний запрос завершился ошибкой",false,true)
	await co.refresh_now()
	expect(main,"Последний запрос завершился ошибкой",main.DANGER,"failed")
	main._set_status("Запрос выполняется")
	main.request_busy=true
	await co.refresh_now()
	expect(main,"Запрос выполняется",main.MUTED,"busy")
	main.request_busy=false
	main._set_status("Проверка действия...")
	co.refresh_now()
	await create_timer(0.1).timeout
	main._set_status("Новое действие подтверждено",true)
	await create_timer(0.5).timeout
	expect(main,"Новое действие подтверждено",main.GREEN,"delayed_race")
	main.chats.storage_error="Синтетическая ошибка сохранения"
	main._set_status("Недопустимый статус",true)
	await co.refresh_now()
	expect(main,"Синтетическая ошибка сохранения",main.DANGER,"storage_error")
	check(fake.warmups==0,"no warmup")
	check(fake.reads>0,"runtime inventory read")
	print("HEADER_STATUS_RESULT ",n-failures,"/",n," failures=",failures)
	quit(0 if failures==0 else 1)
