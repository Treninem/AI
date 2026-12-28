class_name TrenvoqModuleSetupOperation
extends RefCounted
## One actual installer/probe per app. A cancellation marker is cooperative;
## never discard a live PID or claim a native child tree has been stopped.
static var _active: WeakRef
const MAX_INSTALL_MS := 30 * 60 * 1000
const DEAD_SETTLE_POLLS := 3
var phase := "idle"
var progress := 0
var message := ""
var diagnostic_detail := ""
var pid := 0
var attempt := ""
var cancel_path := ""
var cancel_requested := false
var deadline := 0
var dead_polls := 0
var generation := 0

static func any_busy() -> bool:
	var current = _active.get_ref() if _active != null else null
	return current != null and current.busy()

func busy() -> bool:
	return phase in ["claimed", "install", "verify", "stopping"]

func _owns_claim() -> bool:
	return _active != null and _active.get_ref() == self

func claim() -> bool:
	if busy(): return false
	var current = _active.get_ref() if _active != null else null
	if current != null and current != self and current.busy():
		message = "Другой модуль ещё подготавливается."
		return false
	_active = weakref(self)
	phase = "claimed"
	progress = 0
	attempt = ""
	cancel_path = ""
	deadline = 0
	generation += 1
	cancel_requested = false
	dead_polls = 0
	message = ""
	diagnostic_detail = ""
	return true

func begin_verify() -> void:
	if not _owns_claim() or pid != 0 or phase not in ["claimed", "install"]: return
	phase = "verify"
	progress = 90
	message = "Проверяю запуск и работу модуля…"

func begin_install(state_prefix: String, installer: String, extra: PackedStringArray, launch: Callable) -> bool:
	if not _owns_claim() or phase != "claimed" or pid != 0: return false
	if installer.is_empty():
		finish(false, "Установщик не найден.")
		return false
	var nonce := Crypto.new().generate_random_bytes(16).hex_encode()
	attempt = state_prefix + "-" + nonce + ".json"
	cancel_path = state_prefix + "-" + nonce + ".cancel"
	if FileAccess.file_exists(attempt) or FileAccess.file_exists(cancel_path):
		finish(false, "Не удалось создать отдельную попытку.")
		return false
	var args := PackedStringArray(["-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass",
		"-File", installer, "-StateFile", ProjectSettings.globalize_path(attempt),
		"-CancelFile", ProjectSettings.globalize_path(cancel_path)])
	args.append_array(extra)
	phase = "install"
	var launched = launch.call(args)
	if not launched is int or launched <= 0:
		finish(false, "Не удалось запустить установщик.")
		return false
	pid = launched
	progress = 0
	deadline = Time.get_ticks_msec() + MAX_INSTALL_MS
	message = "Подготовка компонентов…"
	return true

func read_attempt() -> Dictionary:
	if attempt.is_empty(): return {}
	var f := FileAccess.open(attempt, FileAccess.READ)
	if f == null: return {}
	if f.get_length() > 65536:
		f.close()
		return {}
	var parser := JSON.new()
	var parse_code := parser.parse(f.get_as_text())
	f.close()
	if parse_code != OK or not parser.data is Dictionary: return {}
	var data: Dictionary = parser.data
	var stage = data.get("stage")
	var percent = data.get("progress")
	if not stage is String or not data.get("message") is String or not (percent is int or percent is float):
		return {}
	if not is_finite(float(percent)) or float(percent) < 0 or float(percent) > 100:
		return {}
	if stage == "ready" and float(percent) != 100.0:
		return {}
	return data

func cancel() -> void:
	if not _owns_claim() or not busy() or cancel_requested: return
	cancel_requested = true
	if phase == "claimed":
		finish(false, "Подготовка отменена до запуска.")
		return
	phase = "stopping"
	message = "Отмена запрошена. Ожидаю завершения текущего этапа…"
	if pid > 0 and not cancel_path.is_empty():
		var f := FileAccess.open(cancel_path, FileAccess.WRITE)
		if f != null:
			f.store_string("cancel")
			f.close()
		else:
			message = "Не удалось передать запрос отмены. Новый запуск заблокирован до выхода установщика."

func poll(running: Callable) -> String:
	if not _owns_claim() or phase not in ["install", "stopping"] or pid <= 0: return ""
	if phase == "install" and Time.get_ticks_msec() >= deadline:
		cancel()
		message = "Превышено время установки. Ожидаю подтверждённого завершения."
	var data := read_attempt()
	var stage := str(data.get("stage", ""))
	if not cancel_requested and not data.is_empty():
		progress = clampi(int(float(data.progress) * 0.85), 0, 85)
		diagnostic_detail = str(data.message)
		message = {"runtime":"Подготовка локальной среды Python","components":"Подготовка локальной среды Python","venv":"Создание изолированной среды","dependencies":"Подготовка зависимостей","ocr":"Подготовка OCR","portable":"Подготовка переносимой среды","ffmpeg":"Подготовка FFmpeg","xtts_dependencies":"Подготовка XTTS-v2","wake_word":"Проверка модели активации","stt_model":"Подготовка распознавания речи","tts_model":"Подготовка базового голоса","xtts_model":"Проверка XTTS-v2","microphone":"Проверка аудиобиблиотеки","verify":"Проверка компонентов","ready":"Компоненты подготовлены; ожидаю выхода установщика","error":"Ошибка подготовки"}.get(stage,"Подготовка компонентов…")
	if bool(running.call(pid)):
		if cancel_requested and Time.get_ticks_msec() >= deadline + 30000:
			message = "Остановка ещё не подтверждена. Повторный запуск заблокирован."
		dead_polls = 0
		return ""
	dead_polls += 1
	if dead_polls < DEAD_SETTLE_POLLS: return ""
	pid = 0
	if cancel_requested:
		finish(false, "Компоненты уже подготовлены; контрольная проверка отменена." if stage == "ready" else "Подготовка остановлена. Можно повторить.")
		return "done"
	if stage == "ready":
		begin_verify()
		return "verify"
	finish(false, "Ошибка установки. Технические сведения доступны в подсказке." if stage == "error" else "Установщик завершился без подтверждённого результата.")
	return "done"

func finish(ok: bool, detail: String) -> void:
	# Caller may only finish after its own probe returned or installer exited.
	if not _owns_claim() or not busy() or pid > 0: return
	var cancelled := cancel_requested
	phase = "ready" if ok and not cancelled else ("cancelled" if cancelled else "error")
	progress = 100 if phase == "ready" else mini(progress, 99)
	message = detail
	if _active != null and _active.get_ref() == self: _active = null
