extends SceneTree
class Fixture extends FileIntelligenceClient:
	var port := 0
	var installed := false
	var launches := 0
	func _ready() -> void: pass
	func _desktop_service_supported() -> bool: return true
	func _desktop_service_url() -> String: return "http://127.0.0.1:%d" % port
	func runtime_is_installed() -> bool: return installed
	func _start_backend_if_installed() -> void: launches += 1
var total := 0
var failed := 0
func _init() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	total += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failed += 1
func run() -> void:
	root.get_node("AuroraUpdate").set_auto_check(false)
	var client := Fixture.new()
	client.port = int(OS.get_environment("TQ_TEST_FILE_PORT"))
	if client.port <= 0: quit(90);return
	root.add_child(client)
	await process_frame
	var r := await client._request("/good",HTTPClient.METHOD_GET,{},5.0,false,false)
	print("VALID ",r)
	check(r.get("ok") is bool and r.get("ok")==true and r.get("content")=="good","valid response")
	r = await client._request("/failure",HTTPClient.METHOD_GET,{},1.0,false,false)
	check(r.get("ok") is bool and r.get("ok")==false and r.get("error")=="Проверка не прошла","valid reported failure")
	r = await client._request("/wrong_type",HTTPClient.METHOD_GET,{},1.0,false,false)
	check(r.get("ok") is bool and r.get("ok")==false,"malformed ok type")
	r = await client._request("/missing_ok",HTTPClient.METHOD_GET,{},1.0,false,false)
	check(r.get("ok") is bool and r.get("ok")==false,"missing ok")
	r = await client._request("/bad_json",HTTPClient.METHOD_GET,{},1.0,false,false)
	check(r.get("ok") is bool and r.get("ok")==false and r.get("error","")!="","invalid JSON")
	r = await client._request("/redirect_get",HTTPClient.METHOD_GET,{},1.0,false,false)
	check(r.get("ok") is bool and r.get("ok")==false,"redirect GET refused")
	r = await client._request("/redirect_post",HTTPClient.METHOD_POST,{"path":"fixture-only"},1.0,true,false)
	check(r.get("ok") is bool and r.get("ok")==false,"redirect POST refused")
	client._analysis_cancel_uncertain=false
	client.installed=true
	r = await client._request("/partial",HTTPClient.METHOD_POST,{"path":"fixture-only"},2.0,true,true)
	check(r.get("ok") is bool and r.get("ok")==false,"partial wire response refused")
	print("PARTIAL ",r)
	check(client._analysis_cancel_uncertain,"partial response marked uncertain")
	check(client.launches==0,"no restart after ambiguous POST")
	client.installed=false
	client._analysis_cancel_uncertain=false
	r = await client._request("/timeout",HTTPClient.METHOD_POST,{"path":"fixture-only"},0.2,true,false)
	check(r.get("ok") is bool and r.get("ok")==false and client._analysis_cancel_uncertain,"timeout marked uncertain")
	client._analysis_cancel_uncertain=false
	r = await client._request("/busy",HTTPClient.METHOD_POST,{},1.0,true,false)
	check(r.get("ok") is bool and r.get("ok")==false and r.get("http")==409 and r.get("error")=="Другой файл ещё обрабатывается.","known 409 unchanged")
	check(not client._analysis_cancel_uncertain,"valid busy response not uncertain")
	var unsupported := await client.clear_cache()
	check(unsupported.get("ok") is bool and unsupported.get("ok")==false,"unsupported cache clear not success")
	client.queue_free()
	await process_frame
	print("RESULT %d/%d" % [total-failed,total])
	quit(0 if failed==0 else 1)
