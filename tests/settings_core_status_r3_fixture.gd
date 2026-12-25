extends SceneTree

class FixtureRuntime extends AuroraCoreRuntime:
	var next_result := {}
	var calls := 0
	func _chat_local(_messages: Array, _temperature: float, _stop_check: Callable = Callable()) -> Dictionary:
		calls += 1
		return next_result.duplicate(true)

class FixtureAI extends AIClient:
	var available_fixture := true
	var fixture: FixtureRuntime
	var warmups := 0
	func _init() -> void:
		core_runtime.free()
		fixture = FixtureRuntime.new()
		core_runtime = fixture
	func _ready() -> void:
		add_child(fixture)
	func is_available() -> bool:
		return available_fixture
	func warmup() -> Dictionary:
		warmups += 1
		return {"ok": true, "fixture": true}

var failures: Array[String] = []
var baseline := false

func _initialize() -> void: _run.call_deferred()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
		push_error(message)

func _settle() -> void:
	for i in range(6): await process_frame

func _button(popup: Window, text: String) -> Button:
	for item in popup.find_children("*", "Button", true, false):
		if (item as Button).text == text: return item as Button
	return null

func _open_settings(main: Node, settings: AuroraSettingsOverlay) -> void:
	var account := main.find_child("DesktopAccountButton", true, false) as Button
	var menu := main.find_child("DesktopAccountMenu", true, false) as MenuButton
	_expect(account != null and menu != null, "desktop entry absent")
	account.pressed.emit()
	await _settle()
	var index := menu.get_popup().get_item_index(2)
	_expect(index >= 0 and menu.get_popup().get_item_text(index).contains("Настройки"),"menu item")
	menu.get_popup().hide()
	menu.get_popup().id_pressed.emit(2)
	await _settle()
	_expect(settings.popup.visible,"settings did not open")

func _refresh(settings: AuroraSettingsOverlay, fake: FixtureAI, label: String) -> void:
	var calls_before := fake.fixture.calls
	var warmups_before := fake.warmups
	var button := _button(settings.popup, "Обновить состояние ИИ и голоса")
	_expect(button != null, "refresh control absent")
	button.pressed.emit()
	await _settle()
	_expect(fake.fixture.calls == calls_before and fake.warmups == warmups_before,"refresh launched inference or warmup")
	var request_status := settings.popup.find_child("SettingsCoreRequestStatus", true, false) as Label
	var status := settings.core_status.text
	if request_status != null: status += " / " + request_status.text
	print("STATE ",label," calls=",fake.fixture.calls," warmups=",fake.warmups," text=",status)

func _result(fake: FixtureAI, result: Dictionary) -> void:
	fake.fixture.next_result = result
	await fake.fixture.chat_local_only([{"role":"user","content":"synthetic fixture only"}],0.0)

func _run() -> void:
	if DisplayServer.get_name() != "headless" or OS.get_environment("TQ_STATUS_FIXTURE") != "SYNTHETIC_ISOLATED": quit(90); return
	baseline = OS.get_environment("TQ_STATUS_BASELINE") == "1"
	root.gui_embed_subwindows = true
	root.size = Vector2i(960,620)
	root.get_node("AuroraUpdate").set_auto_check(false)
	var main := (load("res://main.tscn") as PackedScene).instantiate()
	var fake := FixtureAI.new()
	# Replace before scene ready so actual scene and account menu bind to fixture client.
	main.ai.free()
	main.ai = fake
	root.add_child(main)
	await create_timer(0.6).timeout
	root.content_scale_size = Vector2i.ZERO
	var settings := main.get_node("SettingsOverlay") as AuroraSettingsOverlay
	await _open_settings(main, settings)
	await _refresh(settings,fake,"initial")
	var request_status := settings.popup.find_child("SettingsCoreRequestStatus", true, false) as Label
	if not baseline:
		_expect(request_status != null and request_status.text.contains("не выполнялся"), "initial request state")
	await _result(fake,{"ok":true,"content":"fixture success","model_path":"fixture.gguf"})
	await _refresh(settings,fake,"fixture_success")
	if baseline: _expect(settings.core_status.text.contains("ответил в этом сеансе"),"baseline success absent")
	else: _expect(request_status.text.contains("непустой ответ"),"explicit result not reflected")
	await _result(fake,{"ok":false,"error":"fixture failure"})
	await _refresh(settings,fake,"fixture_failure")
	if baseline: _expect(settings.core_status.text.contains("завершился ошибкой"), "baseline failure absent")
	else: _expect(request_status.text.contains("завершился ошибкой"),"failure absent")
	var requests_before := fake.fixture.calls
	fake.retry_core_now()
	await _refresh(settings,fake,"retry_only")
	_expect(fake.fixture.calls == requests_before,"retry ran inference")
	if baseline:
		_expect(settings.core_status.text.contains("ответил в этом сеансе"),"false-green not reproduced")
		_expect(str(fake.fixture.runtime_info().get("last_local_error", "missing")).is_empty(),"baseline transient error not cleared")
	else:
		_expect(request_status.text.contains("завершился ошибкой") and request_status.get_theme_color("font_color") == AuroraSettingsOverlay.WARNING,"false-green after retry")
		_expect(str(fake.fixture.runtime_info().get("last_local_error", "")) == "fixture failure","retry erased completed request error")
	var back := settings.popup.find_child("SettingsDoneButton", true, false) as Button
	back.pressed.emit()
	await _settle()
	await _open_settings(main,settings)
	_expect(fake.fixture.calls==requests_before,"reopen ran inference")
	if not baseline:
		_expect(request_status.text.contains("завершился ошибкой"), "reopen lost final failure")
		fake.available_fixture = false
		await _refresh(settings,fake,"unavailable")
		_expect(settings.core_status.text.contains("недоступны") and request_status.text.contains("завершился ошибкой"),"installation confused with last request")
		fake.available_fixture = true
		await _result(fake,{"ok":true,"content":"","model_path":"fixture.gguf"})
		await _refresh(settings,fake,"empty_response")
		_expect(request_status.text.contains("без текста") and request_status.get_theme_color("font_color")==AuroraSettingsOverlay.WARNING,"empty response falsely green")
		await _result(fake,{"ok":true,"content":"fixture fresh answer","model_path":"fixture.gguf"})
		await _refresh(settings,fake,"new_success")
		_expect(request_status.text.contains("непустой ответ") and request_status.get_theme_color("font_color")==AuroraSettingsOverlay.GREEN,"fresh result not green")
		_expect(settings.core_status.get_theme_color("font_color")==AuroraSettingsOverlay.MUTED,"installation availability incorrectly green")
		_expect(int(fake.fixture.runtime_info().get("last_local_request_sequence",0))==4,"completion sequence")
	else:
		await _result(fake,{"ok":false,"error":"second fixture failure"})
		await _refresh(settings,fake,"second_failure")
		_expect(settings.core_status.text.contains("завершился ошибкой"),"baseline second failure not reflected")
	print("TRENVOQ_CORE_STATUS_", "BASELINE_REPRODUCED" if baseline else "CANDIDATE_PASS"," failures=",failures)
	quit(0 if failures.is_empty() else 1)
