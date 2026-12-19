extends SceneTree

const Planner := preload("res://update/windows_component_plan.gd")

var checked := 0

func _require(test: bool, label: String) -> void:
	checked += 1
	if not test:
		printerr("UPDATE_COMPONENT_PLAN_FAIL ", label)
		quit(27)
		assert(test, label)

func _row(path: String, size: int, digest: String) -> Dictionary:
	return {"path": path, "size": size, "sha256": digest}

func _fallback(d: Dictionary, p: Dictionary, label: String, expected := "1.5.0.5") -> void:
	var result := Planner.plan(d, p, expected)
	_require(result.get("mode") == "legacy_full_required" and not result.has("changed"), label)

func _initialize() -> void:
	var model := "core_runtime/engine/aurorafox-core.gguf"
	var engine := "core_runtime/engine/llama-server.exe"
	var old: Array = [
		_row("AuroraFox.exe", 3, "a".repeat(64)),
		_row(model, 1280000000, "b".repeat(64)),
		_row(engine, 42, "c".repeat(64)),
		_row("ui/gone.svg", 4, "d".repeat(64)),
	]
	var target: Array = [
		_row("AuroraFox.exe", 7, "e".repeat(64)),
		old[1].duplicate(), old[2].duplicate(),
		_row("ui/new.svg", 1, "f".repeat(64)),
	]
	var proof := {"component_capable": true, "reparse_free": true, "version": "1.5.0.4", "files": old}
	var d := {
		"schema": Planner.SCHEMA, "base_version": "1.5.0.4", "target_version": "1.5.0.5",
		"target_commit": "a".repeat(40),
		"base_inventory_sha256": Planner.inventory_sha256(old),
		"target_inventory_sha256": Planner.inventory_sha256(target),
		"files": target, "overlay": {"size": 228, "sha256": "1".repeat(64)},
	}
	var p := Planner.plan(d, proof, "1.5.0.5")
	_require(p.get("mode") == "components", "select component overlay only")
	_require(p["changed"].size() == 2 and p["changed_logical_bytes"] == 8 and p["expected_overlay_bytes"] == 228, "exact changed and transport payload bytes")
	_require(p["changed_gguf_logical_bytes"] == 0, "no model bytes in overlay plan")
	_require(p["reuse"] == [old[1], old[2]] and p["delete"] == ["ui/gone.svg"], "unchanged model+engine identities, delete exact")
	_require(Planner.inventory_sha256(old.slice(1) + old.slice(0, 1)) == d["base_inventory_sha256"], "order-independent canonical inventory")
	var roundtrip = JSON.parse_string(JSON.stringify(d))
	_require(Planner.plan(roundtrip, proof, "1.5.0.5") == p, "actual Godot JSON roundtrip")
	var changed_proof := proof.duplicate(true)
	changed_proof["version"] = "1.5.0.3"
	changed_proof["component_capable"] = false
	_fallback(d, changed_proof, "legacy first hop stays full")
	changed_proof = proof.duplicate(true)
	changed_proof["version"] = "1.5.0.3"
	_fallback(d, changed_proof, "exact base version")
	changed_proof = proof.duplicate(true)
	changed_proof["reparse_free"] = false
	_fallback(d, changed_proof, "trusted scanner rejected a reparse point")
	changed_proof = proof.duplicate(true)
	changed_proof["files"][1]["sha256"] = "c".repeat(64)
	_fallback(d, changed_proof, "same-version damaged installed model")
	changed_proof = proof.duplicate(true)
	changed_proof["files"].remove_at(1)
	_fallback(d, changed_proof, "missing installed model")
	_fallback(d, proof, "must match the signed release target", "1.5.0.6")
	var broken := d.duplicate(true)
	broken["target_version"] = "1.5.0.3"
	_fallback(broken, proof, "reject downgrade", "1.5.0.3")
	broken["target_version"] = "1.5.0.04"
	_fallback(broken, proof, "noncanonical version alias", "1.5.0.04")
	broken = d.duplicate(true)
	broken["overlay"]["size"] = 1.1
	_fallback(broken, proof, "fractional transport length")
	broken["overlay"]["size"] = 17179869185
	_fallback(broken, proof, "oversized transport")
	broken = d.duplicate(true)
	broken["files"][0]["size"] = 4294967297
	_fallback(broken, proof, "oversized file")
	broken = d.duplicate(true)
	broken["files"][0]["sha256"] = "g".repeat(64)
	_fallback(broken, proof, "nonhex sha")
	broken = d.duplicate(true)
	broken["files"][0]["path"] = "aurorafox.EXE"
	broken["target_inventory_sha256"] = Planner.inventory_sha256(broken["files"])
	_fallback(broken, proof, "case-only rename")
	for name in ["../escape", "core/..", "C:/escape", "//unc/escape", "a\\b", "a/id:stream", "aux.txt", "a/COM1.bin", "a/trailing.", "a/trailing ", "a/SHORT~1", "a//b", "é.bin"]:
		_require(Planner.inventory_sha256([_row(name, 1, "b".repeat(64))]).is_empty(), "invalid Win32 path " + name)
	for pair in [["a/A", "a/a"], ["a", "a/b"], ["UI/X", "ui/Y"]]:
		_require(Planner.inventory_sha256([_row(pair[0], 1, "b".repeat(64)), _row(pair[1], 1, "b".repeat(64))]).is_empty(), "case/ancestor collision " + str(pair))
	print("WINDOWS_COMPONENT_PLAN_SMOKE_OK checks=%d changed_logical=8 expected_overlay=228 model_download_bytes=0 reuse_model_hash=true" % checked)
	quit(0)
