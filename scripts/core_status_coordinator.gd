class_name AuroraCoreStatusCoordinator
extends Node

var _updated_once := false

func _ready() -> void:
	call_deferred("_refresh_after_startup")

func _refresh_after_startup() -> void:
	if _updated_once:
		return
	await get_tree().create_timer(0.35).timeout
	var main := get_parent()
	if main == null:
		return
	var ai_value = main.get("ai")
	if not ai_value is AIClient or not main.has_method("_set_core_inventory_status"):
		return
	var ai: AIClient = ai_value
	var info: Dictionary = ai.runtime_info()
	main.call("_set_core_inventory_status", _status_text(info))
	_updated_once = true

func refresh_now() -> void:
	_updated_once = false
	await _refresh_after_startup()

func _status_text(info: Dictionary) -> String:
	var platform := str(info.get("platform", OS.get_name()))
	var model_installed := bool(info.get("model_installed", false))
	var fallback := bool(info.get("ollama_fallback", false))
	var suffix := " • режим совместимости Ollama разрешён" if fallback else ""
	if platform == "Windows":
		var desktop: Dictionary = info.get("desktop", {})
		var engine_installed := bool(desktop.get("engine_installed", false))
		var running := bool(desktop.get("running", false))
		if model_installed and engine_installed:
			var service := "служба запущена" if running else "служба не запущена"
			if bool(desktop.get("starting", false)):
				service = "служба запускается"
			return ("Локальный ИИ установлен • %s • ответ не проверен" % service) + suffix
		if model_installed:
			return "Модель установлена • движок не установлен" + suffix
		if engine_installed:
			return "Движок установлен • модель отсутствует" + suffix
		return "Локальный ИИ не готов" + suffix
	if platform == "Android":
		var android: Dictionary = info.get("android", {})
		if model_installed and bool(android.get("llama_cpp", false)):
			return "Локальный ИИ установлен • ответ не проверен"
		if model_installed:
			return "Модель установлена • среда запуска недоступна"
		return "Локальный ИИ не готов"
	if model_installed:
		return "Модель установлена • ответ не проверен" + suffix
	return "Локальный ИИ недоступен в этой сборке" + suffix
