extends SceneTree
class FixtureUpdater extends AuroraUpdateManager:
	var next_version := "1.5.1.8"
	var opened := ""
	func _uses_windows_update_button() -> bool:
		return true
	func _component_profile() -> bool:
		return true
	func _check_latest_and_clear_stale(manual: bool) -> Dictionary:
		return _component_refusal(next_version, "different_component_base", manual)
	func _open_manual_release_page(page: String) -> int:
		opened = page
		return OK

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var fixture := FixtureUpdater.new()
	fixture.current_version = "1.5.1.0"
	fixture.settings["auto_apply"] = true
	fixture.settings["auto_download"] = true
	var result := fixture._component_refusal("1.5.1.3", "different_component_base", false)
	assert(result.available and not result.download_allowed and fixture.has_sidebar_update_offer())
	assert(fixture.latest_info.version == "1.5.1.3" and fixture.opened.is_empty())
	assert(not fixture._has_matching_download())
	var download := await fixture.download_update(false)
	assert(not download.ok and download.manual_required and fixture.opened.is_empty())
	result = await fixture.install_sidebar_update()
	assert(result.ok and result.manual_required and fixture.latest_info.version == "1.5.1.8")
	assert(fixture.opened == "https://github.com/Treninem/AI/releases/tag/v1.5.1.8")
	assert(not fixture.is_sidebar_update_busy() and not fixture._has_matching_download())
	fixture._component_refusal("1.5.1.0", "older", false)
	assert(not fixture.has_sidebar_update_offer())
	fixture._component_refusal("https://example.invalid", "invalid", false)
	assert(not fixture.has_sidebar_update_offer())
	fixture.free()
	print("TRENVOQ_WINDOWS_LATEST_MANUAL_FALLBACK_OK")
	quit()
