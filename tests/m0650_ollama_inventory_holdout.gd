extends SceneTree
var checks := 0
var failures := 0
var finished := false
var actual: Dictionary
func _initialize() -> void: _run.call_deferred()
func expect(ok: bool, label: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1
func _probe(ai: AIClient) -> void:
	actual = await ai.ollama_status()
	finished = true
func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED" or not OS.get_user_data_dir().contains("m0650-package"):
		quit(90)
		return
	root.get_node("AuroraUpdate").set_auto_check(false)
	var srv := TCPServer.new()
	var url := ""
	for port in range(39301,39340):
		if srv.listen(port,"127.0.0.1") == OK:
			url = "http://127.0.0.1:%s"%port
			break
	if url.is_empty():
		quit(91)
		return
	var ai := AIClient.new()
	root.add_child(ai)
	await process_frame
	var cases := [
		["duplicate_equal", '{"models":[{"model":"own:tiny","digest":"fixture","size":512},{"name":"own:tiny","digest":"fixture","size":512}]}', true, 512],
		["second_invalid", '{"models":[{"name":"own:tiny","digest":"fixture","size":512},{"name":"own:tiny","digest":"fixture","size":-1}]}', false, 0],
		["second_fraction", '{"models":[{"name":"own:tiny","digest":"fixture","size":512},{"name":"own:tiny","digest":"fixture","size":512.1}]}', false, 0],
		["size_conflict", '{"models":[{"model":"own:tiny","digest":"fixture","size":512},{"model":"own:tiny","digest":"fixture","size":1024}]}', false, 0],
		["digest_conflict", '{"models":[{"name":"own:tiny","digest":"a","size":512},{"model":"own:tiny","digest":"b","size":512}]}', false, 0],
		["max_bytes", '{"models":[{"name":"own:tiny","digest":"fixture","size":161061273600}]}', true, 161061273600],
		["over_max", '{"models":[{"name":"own:tiny","digest":"fixture","size":161061273601}]}', false, 0],
		["true_size", '{"models":[{"name":"own:tiny","digest":"fixture","size":true}]}', false, 0]
	]
	for row in cases:
		var mode: String = row[0]
		ai.configure(url,"own:tiny")
		finished = false
		actual = {}
		_probe(ai)
		var client: StreamPeerTCP
		var received := ""
		for _i in range(140):
			if srv.is_connection_available() and client == null:
				client = srv.take_connection()
			if client != null:
				client.poll()
				var b := client.get_available_bytes()
				if b > 0: received += client.get_utf8_string(b)
			if received.contains("\r\n\r\n"): break
			await create_timer(0.01).timeout
		var valid := received.begins_with("GET /api/tags HTTP/1.1")
		expect(valid,mode+" GET")
		if not valid: srv.stop(); quit(92); return
		var body: String = row[1]
		var code := "200 OK"
		var reply := "HTTP/1.1 %s\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[code,body.to_utf8_buffer().size(),body]
		expect(client.put_data(reply.to_utf8_buffer())==OK,mode+" sent")
		for _i in range(210):
			if finished: break
			await create_timer(0.01).timeout
		expect(finished,mode+" terminal")
		print("RESULT ",mode," ",actual)
		expect(actual.get("ok",false)==row[2], mode+" valid status")
		if row[2]:
			expect(actual.get("model_bytes")==row[3],mode+" exact size")
		else:
			expect(not actual.has("model_bytes"),mode+" no admitted size")
		var label := AuroraSettingsOverlay._optional_ollama_status_text(actual,"own:tiny")
		expect(label.contains("Ответ ещё не проверялся")==row[2], mode+" truthful label")
		client.disconnect_from_host()
	srv.stop()
	ai.queue_free()
	await process_frame
	print("M0650_INVENTORY_HOLDOUT ",checks-failures,"/",checks)
	quit(1 if failures else 0)
