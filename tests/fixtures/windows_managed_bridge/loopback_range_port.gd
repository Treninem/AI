extends "res://update/update_manager.gd"
## Disposable fixture only. Inherited stock streaming handles the Range body.
const V2 = preload("res://update/windows_managed_latest_plan.gd")
const CACHE_FIXTURE = preload("res://update/windows_managed_blob_cache.gd")
var port := 0
var _exact_url := ""

static func permitted() -> bool:
	if OS.get_name() == "Windows":
		return OS.has_feature("trenvoq_managed_loopback_fixture") and OS.get_environment("GITHUB_ACTIONS") == "true"
	return OS.has_feature("editor") and DisplayServer.get_name() == "headless"

func _ready() -> void:
	set_process(false)

func _update_part_url_allowed(url: String) -> bool:
	return permitted() and not _exact_url.is_empty() and _exact_url == url

func _part_timeout_seconds(_bytes: int) -> float:
	return 5.0

func fetch_selected_fixture_part(part: Dictionary, path: String) -> Dictionary:
	if not permitted() or port < 1 or port > 65535 or not _exact_url.is_empty():
		return {"ok": false, "error": "fixture port locked"}
	var name := str(part.get("name", ""))
	var route := RegEx.create_from_string("^(v1\\.5\\.0\\.(?:6|99))/(tq-v2-([0-9a-f]{64})\\.part-000)$")
	var signed := str(part.get("url", ""))
	if not signed.begins_with(V2.ROOT_URL):
		return {"ok": false, "error": "fixture origin"}
	var parsed := route.search(signed.substr(V2.ROOT_URL.length()))
	if parsed == null or parsed.get_string(2) != name or parsed.get_string(3) != part.get("sha256"):
		return {"ok": false, "error": "fixture only permits selected single-part test rows"}
	var size := int(part.get("size", 0))
	var exact_path := ProjectSettings.globalize_path(CACHE_FIXTURE.CACHE).path_join(parsed.get_string(3)).path_join("p-000.partial")
	if size <= 0 or size > 524288 or path != exact_path:
		return {"ok": false, "error": "fixture target path or bounds"}
	_exact_url = "http://127.0.0.1:%d/part/%s" % [port, parsed.get_string()]
	var result := await _download_part_once(_exact_url, size, path)
	_exact_url = ""
	return result
