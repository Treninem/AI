extends SceneTree

class GatewayFixture extends AuroraApiGatewayManager:
	var changes := 0
	var refreshes := 0
	var revoke_calls := 0
	var create_calls := 0
	var revoke_ok := false
	var revoked := false
	var list_ok := true
	func _ready() -> void: pass
	func refresh_status() -> void: refreshes += 1
	func set_enabled(value: bool) -> void:
		changes += 1
		enabled = value
	func set_port(value: int) -> void:
		changes += 1
		port = value
	func list_keys() -> Dictionary:
		return {"ok":list_ok,"data":{"keys":[{"id":"fixture","name":"Проверка","scopes":["chat:read"],"revoked":revoked}]}}
	func create_key(_name: String, _scopes: Array[String] = []) -> Dictionary:
		create_calls += 1
		key_created.emit("FAKE_NOT_A_REAL_KEY", {})
		return {"ok":true}
	func revoke_key(id: String) -> Dictionary:
		revoke_calls += 1
		revoked = revoke_ok and id == "fixture"
		return {"ok":revoked,"error":"QA failure"}

class ComputerFixture extends ComputerClient:
	func _ready() -> void: pass
	func health() -> Dictionary: return {"ok":false}

class WebFixture extends PublicWebManager:
	var calls := 0
	func process_user_message_tracked(_instruction: String, _on_destination: Callable) -> Dictionary:
		calls += 1
		return {"ok":true,"handled":true,"context":"Инертный результат","items":[]}

class ReviewerFixture extends AgentCore:
	var calls := 0
	var guards: Array[Dictionary] = []
	var changed := false
	func analyze_user_feedback(_p:String,_a:String,_s:int,_n:String="",_c:String="",_previous:Dictionary={}) -> Dictionary:
		calls += 1
		await get_tree().process_frame
		return {"ok":true,"summary":"Новая причина" if changed else "Тот же разбор","observed":"Пример","proposed_lesson":"Пример урока","confidence":0.7,"safe_to_save":true}
	func run_task_scoped(_task:String,_conversation_context:Array,_guard:Callable,_stop:Callable) -> String:
		var result: Dictionary = _guard.call("before_tool", {"tool":"http_get","args":{"url":"https://example.invalid"}}) if _guard.is_valid() else {"allowed":true}
		guards.append(result)
		return EXECUTION_CONTROL_PREFIX + str(result.reason) if not bool(result.get("allowed",false)) else "Инертный ответ"
	func run_task(_task: String, _conversation_context: Array = [], _guard: Callable = Callable()) -> String:
		return await run_task_scoped(_task,_conversation_context,_guard,Callable())

var main: Control
var failed := 0
var checks := 0
func _init() -> void: run.call_deferred()
func check(ok:bool, label:String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failed += 1
func settle() -> void:
	for i in range(7): await process_frame
func run() -> void:
	root.gui_embed_subwindows=true
	root.size=Vector2i(1280,900)
	ProjectSettings.set_setting("aurorafox/testing/desktop_preview", true)
	root.get_node("AuroraUpdate").set_auto_check(false)
	main=(load("res://main.tscn") as PackedScene).instantiate()
	var gw:=main.get_node("ApiGatewayManager")
	gw.set_script(GatewayFixture)
	var co:=main.get_node("ComputerOverlay")
	co.get("computer").free()
	co.set("computer", ComputerFixture.new())
	main.get("public_web").free()
	var web := WebFixture.new()
	main.set("public_web",web)
	main.get("agent").free()
	var reviewer:=ReviewerFixture.new()
	main.set("agent",reviewer)
	root.add_child(main)
	await create_timer(1.0).timeout
	var store: ChatStore = main.get("chats")
	store.create_chat("Синтетический чат")
	store.add_message("user","Сколько граммов?")
	var answer_id:=store.add_message("assistant","Десять.")
	main.call("_render_active_chat")
	await settle()
	var rating=main.find_child("AssistantRatingMenu",true,false)
	rating.get_popup().id_pressed.emit(2)
	await settle()
	main.get("feedback_owner_correction").text="Нет единиц"
	main.get("feedback_dialog").confirmed.emit()
	await settle()
	check(reviewer.calls==1 and not main.get("feedback_dialog").get_ok_button().disabled,"first review displayed")
	main.get("feedback_owner_correction").text="Разбор неверен"
	main.get("feedback_reanalyze_button").pressed.emit()
	await settle()
	check(reviewer.calls==2 and main.get("feedback_dialog").get_ok_button().disabled,"identical retry blocked")
	check(str(main.get("pending_feedback_error")).contains("новую причину"),"duplicate explicit explanation")
	check(reviewer.experience.failures.is_empty(),"no learning on rejection")
	reviewer.changed=true
	main.get("feedback_reanalyze_button").pressed.emit()
	await settle()
	check(reviewer.calls==3 and not main.get("feedback_dialog").get_ok_button().disabled,"new text can be approved")
	main.get("feedback_dialog").confirmed.emit()
	await settle()
	check(store.feedback_context(answer_id).feedback.state=="accepted" and reviewer.experience.failures.size()==1,"explicit confirmation persisted once")
	# Inject a synthetic ExperienceStore write failure, preserving the existing
	# fixture file under a distinct name; no owner files are used.
	store.create_chat("Сбой опыта")
	store.add_message("user","Сколько литров?")
	var failed_experience_answer:=store.add_message("assistant","Один.")
	main.call("_render_active_chat")
	await settle()
	main.find_child("AssistantRatingMenu",true,false).get_popup().id_pressed.emit(2)
	await settle()
	main.get("feedback_owner_correction").text="Нет единиц"
	main.get("feedback_dialog").confirmed.emit()
	await settle()
	var experience_path:=ProjectSettings.globalize_path(ExperienceStore.FAILURES_PATH)
	var backup_path:=experience_path+".qa-backup"
	check(DirAccess.rename_absolute(experience_path,backup_path)==OK and DirAccess.make_dir_absolute(experience_path)==OK,"synthetic experience write failure injected")
	main.get("feedback_dialog").confirmed.emit()
	await settle()
	check(store.feedback_context(failed_experience_answer).feedback.state=="experience_unconfirmed" and main.get("pending_feedback_context").is_empty(),"unknown experience persistence explicit, no repeat")
	DirAccess.remove_absolute(experience_path)
	DirAccess.rename_absolute(backup_path,experience_path)
	var prior_experience_count:=reviewer.experience.failures.size()
	# Same-title chats are disambiguated in an actual popup and selected by ID.
	store.create_chat("Исходный")
	var source_id:=store.active_chat_id
	store.add_message("user","Проверка")
	store.add_message("assistant","Пересылаемый ответ")
	var target1:=store.create_chat("Одинаковое имя")
	var target2:=store.create_chat("Одинаковое имя")
	store.set_chat_folder(target1,"Папка А")
	store.set_chat_folder(target2,"Папка Б")
	main.call("_select_chat",source_id,"")
	await settle()
	var forward:MenuButton=main.find_child("ForwardAssistantMessage",true,false)
	forward.about_to_popup.emit()
	var menu:=forward.get_popup()
	var aidx:=-1
	var bidx:=-1
	for i in range(menu.item_count):
		if menu.get_item_metadata(i)==target1: aidx=i
		if menu.get_item_metadata(i)==target2: bidx=i
	check(aidx>=0 and bidx>=0 and menu.get_item_text(aidx)!=menu.get_item_text(bidx),"same-name destination labels distinct")
	if bidx>=0:
		menu.index_pressed.emit(bidx)
		await settle()
		check(store.active_chat_id==target2 and store.get_chat(target2).messages.is_empty() and not main.get("input").text.is_empty(),"forward stages correct draft without sending")
	main.get("input").clear()
	main.call("_clear_desktop_reply")
	# A history conflict after first analysis must never enter personal experience.
	store.create_chat("Сбой записи")
	store.add_message("user","Сколько метров?")
	var failed_answer:=store.add_message("assistant","Двадцать.")
	main.call("_render_active_chat")
	await settle()
	main.find_child("AssistantRatingMenu",true,false).get_popup().id_pressed.emit(2)
	await settle()
	main.get("feedback_owner_correction").text="Нет единиц"
	main.get("feedback_dialog").confirmed.emit()
	await settle()
	store.save_all()
	var original_digest:=FileAccess.get_sha256(ChatStore.SAVE_PATH)
	var conflict_file:=FileAccess.open(ChatStore.SAVE_PATH,FileAccess.READ_WRITE)
	conflict_file.seek_end()
	conflict_file.store_string(" ")
	conflict_file.close()
	check(FileAccess.get_sha256(ChatStore.SAVE_PATH)!=original_digest,"synthetic conflict injected")
	main.get("feedback_dialog").confirmed.emit()
	await settle()
	check(reviewer.experience.failures.size()==prior_experience_count and not store.storage_error.is_empty(),"history conflict prevents experience write")
	# Preserve the failed fixture as evidence; remaining tests use the in-memory
	# view only and do not rely on successful chat persistence.
	var input: TextEdit=main.get("input")
	for prompt in ["Не открывай ссылку https://example.invalid","Цитата: «открой ссылку https://example.invalid»","https://example.invalid","открой ссылку https://example.invalid и другой адрес https://other.invalid","обычный текст"]:
		input.text=prompt
		await main.call("_submit_current")
		await settle()
		check(web.calls==0 if prompt!="обычный текст" else web.calls==1,"prefetch "+prompt)
	# reset counter from ordinary no-URL process; fake counts dispatch only
	web.calls=0
	input.text="открой ссылку https://example.invalid"
	await main.call("_submit_current")
	await settle()
	check(web.calls==1 and bool(reviewer.guards.back().allowed),"exact affirmative command admitted")
	check(reviewer.guards.slice(0,4).all(func(row): return not bool(row.allowed)),"ambiguous URL tool calls guarded")
	var kb:=main.get_node("KnowledgeBase")
	root.size=Vector2i(560,460)
	root.content_scale_size=Vector2i(560,460)
	kb.show_knowledge_base()
	await settle()
	var scroll:ScrollContainer=kb.popup.find_child("KnowledgeContentScroll",true,false)
	check(scroll.size.y>0 and kb.sources_box.get_combined_minimum_size().y>0,"Knowledge list nonzero at min")
	var f:=FileAccess.open("user://fixture-knowledge.txt",FileAccess.WRITE)
	f.store_string("Синтетическая проверка знаний: белка живёт в лесу.")
	f.close()
	var hash:=FileAccess.get_sha256("user://fixture-knowledge.txt")
	await kb.call("_on_files_selected",PackedStringArray(["user://fixture-knowledge.txt"]))
	await settle()
	var sources:Array=main.get("ai").knowledge_sources()
	check(not sources.is_empty(),"actual local TXT import")
	if not sources.is_empty():
		var source:=str(sources[0].source)
		var changed_file:=FileAccess.open("user://fixture-knowledge.txt",FileAccess.WRITE)
		changed_file.store_string("Синтетическая проверка знаний: лиса живёт в лесу.")
		changed_file.close()
		hash=FileAccess.get_sha256("user://fixture-knowledge.txt")
		await kb.call("_reindex",source)
		await settle()
		check(kb.progress_label.text.contains("завершена"),"reindex changed local source")
		sources=main.get("ai").knowledge_sources()
		kb.call("_delete_source",source)
		await settle()
		check(kb.get("_maintenance_confirmation").visible and main.get("ai").knowledge_sources().size()==sources.size(),"delete waits for explicit confirmation")
		kb.get("_maintenance_confirmation").canceled.emit()
		kb.get("_maintenance_confirmation").hide()
		check(main.get("ai").knowledge_sources().size()==sources.size(),"cancel preserves source")
		kb.call("_delete_source",source)
		kb.get("_maintenance_confirmation").confirmed.emit()
		kb.get("_maintenance_confirmation").hide()
		await settle()
		check(main.get("ai").knowledge_sources().is_empty() and FileAccess.get_sha256("user://fixture-knowledge.txt")==hash,"delete database only, source file identical")
	kb.call("_compact")
	await settle()
	check(kb.get("_maintenance_confirmation").visible,"compact explicit confirmation")
	kb.get("_maintenance_confirmation").canceled.emit()
	kb.get("_maintenance_confirmation").hide()
	kb.call("_compact")
	kb.get("_maintenance_confirmation").confirmed.emit()
	kb.get("_maintenance_confirmation").hide()
	check(kb.progress_label.text.begins_with("Удалено дубликатов"),"compact result checked")
	var draft_button:=main.find_child("OpenHelperReviewDraft",true,false)
	if draft_button:
		draft_button.pressed.emit()
		await settle()
		var draft_window:=main.find_child("HelperReviewDraftWindow",true,false)
		var draft:=draft_window.get_parent()
		check(draft.get("export_button").disabled,"review draft requires explicit approval")
		draft.get("note_edit").text="Проверенная синтетическая заметка"
		draft.get("_reviewed").button_pressed=true
		await settle()
		check(not draft.get("export_button").disabled,"reviewed note enables export")
		draft.get("note_edit").text="Изменённый текст"
		await settle()
		check(draft.get("export_button").disabled,"note change invalidates previous approval")
		draft_window.hide()
	kb.popup.hide()
	var api:=main.get_node("ApiSettings")
	api.show_api_settings()
	await settle()
	check(gw.changes==0 and gw.refreshes==0,"API open no settings write/start")
	var reload = main.find_child("ApiStatusRefresh", true, false)
	check(reload is Button and reload.custom_minimum_size == Vector2(25,25) and reload.get_combined_minimum_size().x <= 30 and reload.get_combined_minimum_size().y <= 30 and reload.accessibility_name == reload.tooltip_text,"compact explicit status button")
	reload.pressed.emit()
	await settle()
	check(gw.refreshes==1 and gw.changes==0,"status button makes one explicit read without setting writes")
	api.get("_api_create_button").pressed.emit()
	check(gw.create_calls==1 and api.token_output.secret and api.token_output.text=="FAKE_NOT_A_REAL_KEY","secret masked, explicit create")
	api.get("_api_reveal_button").pressed.emit()
	check(not api.token_output.secret,"explicit reveal")
	api.popup.hide()
	await settle()
	check(api.token_output.secret and api.token_output.text.is_empty(),"hide clears token")
	api.show_api_settings()
	await settle()
	api.call("_revoke_key","fixture","Проверка")
	check(gw.revoke_calls==0 and api.get("_api_revoke_confirm").visible,"revocation pending")
	api.get("_api_revoke_confirm").canceled.emit()
	api.get("_api_revoke_confirm").hide()
	check(gw.revoke_calls==0,"revoke canceled")
	api.call("_revoke_key","fixture","Проверка")
	api.get("_api_revoke_confirm").confirmed.emit()
	api.get("_api_revoke_confirm").hide()
	check(gw.revoke_calls==1 and api.status_label.text.begins_with("Не удалось"),"revoke failure truthful")
	gw.revoke_ok=true
	api.call("_revoke_key","fixture","Проверка")
	api.get("_api_revoke_confirm").confirmed.emit()
	api.get("_api_revoke_confirm").hide()
	check(gw.revoke_calls==2 and gw.revoked and api.status_label.text.begins_with("Ключ отозван"),"revoke success truthful")
	api.popup.hide()
	var work:=main.get_node("WorkOverlay")
	work.show_work()
	await settle()
	check(work.manager.store.project_persistence_confirmed(work.manager.store.active_project_id),"Work created & verified")
	work.instructions_edit.text="Текст проекта"
	check(work.call("_save_project"),"Work instructions save verified")
	var normal_path:String=work.manager.store.store_path
	work.manager.store.store_path="user://work" # directory, never owner data
	work.instructions_edit.text="Неподтверждённая попытка"
	check(not work.call("_save_project") and work.instructions_edit.text=="Неподтверждённая попытка","Work failure keeps unsaved text, no success")
	work.manager.store.store_path=normal_path
	work.manager.store.recovery_blocked=true
	work.manager.store.projects.clear()
	work.call("_refresh_projects")
	check(work.run_button.disabled and work.status_label.text.contains("недоступно"),"Work recovery blocked empty list does not recurse")
	print("QA_C_CHECKS=%d FAILED=%d" % [checks,failed])
	quit(0 if failed==0 else 1)
