extends SceneTree
var checks := 0
var failures := 0
var server := TCPServer.new()
var peer: StreamPeerTCP
var request_text := ""
var accepted := 0
var url := ""
var active := false
var answer := {"models":[{"name":"fixture:a","digest":"fixture-a","size":20},{"name":"fixture:b","digest":"fixture-b","size":30}]}
func _initialize() -> void: _run.call_deferred()
func check(ok: bool, label: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		failures += 1
func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_SETTINGS_HEADLESS_FIXTURE") != "SYNTHETIC_ISOLATED" or not OS.get_user_data_dir().contains("m0620-ollama-race"):
		quit(90)
		return
	root.gui_embed_subwindows = true
	root.get_node("AuroraUpdate").set_auto_check(false)
	var port := 0
	for p in range(39172, 39210):
		if server.listen(p,"127.0.0.1") == OK:
			port = p
			break
	if port == 0:
		print("LOOPBACK_UNAVAILABLE")
		quit(91)
		return
	url = "http://127.0.0.1:%s" % port
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await create_timer(0.5).timeout
	var ai := main.get("ai") as AIClient
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	ai.configure(url,"fixture:a")
	settings.show_settings("tools")
	await create_timer(0.3).timeout
	var button := settings.popup.find_child("SettingsCheckOptionalOllama",true,false) as Button
	var label := settings.popup.find_child("SettingsOptionalOllamaStatus",true,false) as Label
	var before := ai.ollama_fallback_enabled()
	check(button != null and label != null,"controls exist")
	if button == null or label == null:
		quit(1)
		return
	# Only the server bound by this fixture is contacted. It cannot POST or serve chats.
	for mode in ["positive","address","model","retry"]:
		ai.configure(url,"fixture:a")
		peer = null
		request_text = ""
		button.pressed.emit()
		for _i in range(140):
			if server.is_connection_available() and peer == null:
				peer = server.take_connection()
			if peer != null:
				peer.poll()
				var bytes := peer.get_available_bytes()
				if bytes > 0:
					request_text += peer.get_utf8_string(bytes)
			if request_text.contains("\r\n\r\n"):
				break
			await create_timer(0.01).timeout
		var valid := request_text.begins_with("GET /api/tags HTTP/1.1")
		check(valid,mode+" GET real local fixture")
		check(button.disabled,mode+" busy")
		if not valid:
			print("NETWORK_OR_FIXTURE_FAILURE ",request_text)
			server.stop()
			quit(92)
			return
		accepted += 1
		if mode == "address":
			ai.configure("http://127.0.0.1:1","fixture:a")
		elif mode == "model":
			ai.configure(url,"fixture:b")
		var body := JSON.stringify(answer)
		var data := ("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[body.to_utf8_buffer().size(),body]).to_utf8_buffer()
		check(peer.put_data(data) == OK,mode+" sent")
		for _i in range(200):
			if not button.disabled: break
			await create_timer(0.01).timeout
		check(not button.disabled,mode+" released")
		print("STATUS ",mode,": ",label.text)
		if mode == "positive" or mode == "retry":
			check(label.text.contains("fixture:a") and label.text.contains("Ответ ещё не проверялся"),mode+" presence is not reply verification")
		else:
			check(label.text.contains("изменились") and not label.text.contains("найдена"),mode+" stale response rejected")
		check(ai.ollama_fallback_enabled()==before,mode+" preference unchanged")
		if peer != null: peer.disconnect_from_host()
	check(accepted==4,"exactly four GET requests")
	server.stop()
	print("M0620_OLLAMA_RACE ",checks-failures,"/",checks)
	quit(1 if failures else 0)
