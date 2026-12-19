extends SceneTree

class FixtureGateway extends AuroraApiGatewayManager:
	var starts := 0

	func start_gateway() -> Dictionary:
		starts += 1
		return {"ok": true}

func _init() -> void:
	var gateway := FixtureGateway.new()
	if gateway.enabled:
		push_error("A new profile must opt in explicitly to the local API")
		gateway.free()
		quit(1)
		return
	gateway.set_enabled(true)
	if gateway.starts != 1:
		push_error("Explicit opt-in did not start the gateway")
		gateway.free()
		quit(2)
		return
	var restored := FixtureGateway.new()
	restored._load_settings()
	restored.online = true
	restored.set_enabled(true)
	if not restored.enabled or restored.starts != 0:
		push_error("Stored opt-in was lost or an already online server was relaunched")
		gateway.free()
		restored.free()
		quit(3)
		return
	var file := FileAccess.open(AuroraApiGatewayManager.SETTINGS_PATH, FileAccess.WRITE)
	file.store_string('{"enabled":"false"}')
	file.close()
	restored._load_settings()
	if restored.enabled:
		push_error("Malformed API configuration re-enabled background startup")
		gateway.free()
		restored.free()
		quit(4)
		return
	gateway.free()
	restored.free()
	print("TRENVOQ_API_GATEWAY_EXPLICIT_START_OK default_off=true opted_in=true existing_reused=true malformed_denied=true")
	quit(0)
