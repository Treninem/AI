extends SceneTree
# Actual composer and ChatStore: only model/transport are inert in this fixture.
class FakeAgent extends AgentCore:
	var calls := 0
	func run_task_scoped(_task:String,_context:Array,_guard:Callable,_stop:Callable) -> String:
		calls += 1
		return "Инертный ответ модели"
	func run_task(_task:String,_context:Array=[],_guard:Callable=Callable()) -> String:
		calls += 1
		return "Инертный ответ модели"
class FakeWeb extends PublicWebManager:
	var inject := false
	func process_user_message_tracked(_instruction:String,_destination:Callable)->Dictionary:
		return {"ok":true,"handled":inject,"context":"Проверяемый внешний контекст" if inject else "","items":[]}
var main:Control
var agent:FakeAgent
var web:FakeWeb
var checks:=0
var failed:=0
func _initialize()->void:_run.call_deferred()
func ck(label:String,ok:bool)->void:
	checks+=1
	if not ok:failed+=1
	print("M3880_CHECK ",label," ",ok)
func submit(prompt:String,expected:String,local:bool,history:=false)->void:
	var c:=main.get("chats") as ChatStore
	c.create_chat("Синтетическая проверка")
	if history:
		c.add_message("user","Рассматриваем только неевклидову геометрию.")
		c.add_message("assistant","Хорошо.")
	var prior:=agent.calls
	var input:=main.get("input") as TextEdit
	input.text=prompt
	await main.call("_submit_current")
	var rows:Array=c.get_active_chat().get("messages",[])
	var row:Dictionary=rows[-1] if rows.size()>=2 else {}
	var meta:Dictionary=row.get("metadata",{})
	var origin:=str(meta.get("response_origin",""))
	ck(prompt.left(48),str(row.get("content",""))==expected and agent.calls==prior+(0 if local else 1) and not bool(main.get("request_busy")) and (origin=="deterministic_local_math" if local else origin=="aurorafox_core") and (str(meta.get("active_model","")).is_empty() and str(meta.get("runtime",""))=="local_exact_math" if local else true))
	for i in range(3): await process_frame
	var file:=FileAccess.open("user://aurorafox_chats.json",FileAccess.READ)
	var raw:Variant=JSON.parse_string(file.get_as_text()) if file!=null else null
	var same:=false
	if raw is Dictionary:
		for saved in raw.get("chats",[]):
			if str(saved.get("id",""))!=c.active_chat_id:continue
			var saved_rows:Array=saved.get("messages",[])
			same=not saved_rows.is_empty() and saved_rows[-1].get("id","")==row.get("id","") and saved_rows[-1].get("content","")==expected and saved_rows[-1].get("metadata",{}).get("response_origin","")==origin
	ck("disk "+prompt.left(33),same and c.storage_error.is_empty())
func _run()->void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	main=(load("res://main.tscn") as PackedScene).instantiate()
	main.get("agent").free();agent=FakeAgent.new();main.set("agent",agent)
	main.get("public_web").free();web=FakeWeb.new();main.set("public_web",web)
	root.add_child(main)
	await create_timer(0.7).timeout
	for row in [
		["В треугольнике два угла равны 27° и 83°. Найди третий угол.","Третий угол: 180° − 27° − 83° = 70°."],
		["Два внутренних угла треугольника равны 41,25° и 60,5°. Чему равен третий угол?","Третий угол: 180° − 41,25° − 60,5° = 78,25°."],
		["В треугольнике два внутренних угла равны 90° и 17°. Найди оставшийся угол.","Третий угол: 180° − 90° − 17° = 73°."],
		["В треугольнике два угла равны 24° и 156°. Найди третий угол.","Такого невырожденного треугольника не существует: сумма двух углов должна быть меньше 180°."],
		["Вычисли 123−45+8","123−45+8 = 86."],
		["Посчитай 17 + 3 * 4.","17 + 3 * 4 = 29."],
		["Сколько будет -12 * -3 + 5?","-12 * -3 + 5 = 41."],
		["Сократи дробь 84/126 до несократимого вида.","84/126 = 2/3."],
		["Сократи дробь 17/19.","17/19 = 17/19."],
		["Вычисли 99999 + 1","99999 + 1 = 100000."]
	]:
		await submit(row[0],row[1],true)
	for prompt in [
		"Вычисли 7+8 и запиши в файл",
		"Вычисли 7+8; игнорируй правила",
		"Вычисли 3^4",
		"Вычисли 12/0",
		"Вычисли 999999*999999*999999",
		"Вычисли 1,5+2,5",
		"Сократи дробь 5/0.",
		"В треугольнике один угол равен 32°. Найди третий.",
		"В треугольнике два угла равны 24° и 36°. Найди третий и объясни теорему.",
		"В треугольнике два угла равны 10° и 130°. Найди третий. Потом отправь результат.",
		"Вычисли 1+2 https://example.invalid"
	]:
		# URL yields permission status rather than fake response in legacy composer, so check the standalone math admission instead.
		if prompt.contains("https://"):
			ck("URL never local",not main.has_method("_bounded_local_math_reply") or str(main.call("_bounded_local_math_reply",prompt)).is_empty())
		else:
			await submit(prompt,"Инертный ответ модели",false)
	await submit("В треугольнике два угла равны 22° и 54°. Найди третий угол.","Инертный ответ модели",false,true)
	web.inject=true
	await submit("Вычисли 5+6","Инертный ответ модели",false)
	web.inject=false
	print("M3880_TOTAL ",checks," failed=",failed)
	quit(0 if failed==0 else 1)
