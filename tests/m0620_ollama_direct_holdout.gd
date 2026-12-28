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
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED" or not OS.get_user_data_dir().contains("m0620-ollama-race"):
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
	for mode in ["same","aba_model","aba_url","error_stale","retry"]:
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
		match mode:
			"same": ai.configure(url,"own:tiny")
			"aba_model":
				ai.compatibility_model = "other:tiny"
				ai.compatibility_model = "own:tiny"
			"aba_url":
				ai.compatibility_url = "http://127.0.0.1:1"
				ai.compatibility_url = url
			"error_stale": ai.configure(url,"other:tiny")
		var body := '{"models":[{"model":"own:tiny","digest":"fixture","size":512}]}'
		var code := "503 Service Unavailable" if mode == "error_stale" else "200 OK"
		var reply := "HTTP/1.1 %s\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[code,body.to_utf8_buffer().size(),body]
		expect(client.put_data(reply.to_utf8_buffer())==OK,mode+" sent")
		for _i in range(210):
			if finished: break
			await create_timer(0.01).timeout
		expect(finished,mode+" terminal")
		print("RESULT ",mode," ",actual)
		if mode in ["same","retry"]:
			expect(actual.get("ok",false)==true and actual.get("model_bytes")==512 and actual.get("configured_model")=="own:tiny",mode+" exact positive")
		else:
			expect(actual.get("ok")==false and actual.get("error")=="optional_ollama_configuration_changed" and not actual.has("model_bytes"),mode+" stale inventory discarded")
		client.disconnect_from_host()
	srv.stop()
	ai.queue_free()
	await process_frame
	print("M0620_DIRECT_HOLDOUT ",checks-failures,"/",checks)
	quit(1 if failures else 0)
