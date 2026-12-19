extends SceneTree
const Intake = preload("res://update/windows_managed_feed_intake.gd")
const V = preload("res://update/windows_managed_latest_plan.gd")
const Previous = preload("res://update/windows_component_previous.gd")
var crypto := Crypto.new()
var key: CryptoKey
var verifies := 0

func sha(data: PackedByteArray) -> PackedByteArray:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(data)
	return h.finish()

func _sign(raw: PackedByteArray) -> PackedByteArray:
	return crypto.sign(HashingContext.HASH_SHA256, sha(raw), key)

func verify(raw: PackedByteArray, sig: PackedByteArray) -> bool:
	verifies += 1
	return crypto.verify(HashingContext.HASH_SHA256, sha(raw), sig, key)

func manifest(target: String) -> Dictionary:
	var rows: Array = []
	var blobs := {}
	var index := 0
	for path in [V.APP, "api/install_api.ps1", "computer/install_computer.ps1"]:
		var hash: String = ["a","b","c"][index].repeat(64)
		var ref := "v" + target if index == 0 else "v1.5.0.6"
		var name := "tq-v2-%s.part-000" % hash
		var bytes := index + 10
		rows.append({"path": path, "sha256": hash, "size": bytes})
		blobs[hash] = {"release_ref": ref, "parts": [{"name": name, "url": V.ROOT_URL + ref + "/" + name, "size": bytes, "sha256": hash}]}
		index += 1
	return {"schema_version": 2, "channel": "stable", "version": target, "mandatory": false,
		"windows_managed": {"schema": V.SCHEMA, "target_version": target, "target_commit": "a".repeat(40),
		"min_compatible_version": "1.5.0.5", "layout": V.LAYOUT, "managed_files": rows, "blobs": blobs}}

func proof() -> Dictionary:
	return {"version": "1.5.0.5", "layout": V.LAYOUT, "component_capable": true, "reparse_free": true,
		"files": [{"path": V.APP, "state": "present", "sha256": "e".repeat(64), "size": 10},
			{"path": "api/install_api.ps1", "state": "missing"},
			{"path": "computer/install_computer.ps1", "state": "present", "sha256": "c".repeat(64), "size": 12}]}

func begin(g, version: String) -> int:
	var id: int = g.begin_authoritative_check("stable")
	assert(g.confirm_authoritative_latest(id, version))
	return id

func refused(g, raw: PackedByteArray, target: String, expected_reason: String) -> bool:
	var attempt: int = begin(g, target)
	return g.accept_authoritative_response(attempt, raw, _sign(raw), verify, proof()).get("reason") == expected_reason

func _initialize() -> void:
	key = crypto.generate_rsa(2048)
	var g := Intake.new()
	var old := JSON.stringify(manifest("1.5.0.9")).to_utf8_buffer()
	var latest := (JSON.stringify(manifest("1.5.0.99")) + "\n").to_utf8_buffer()
	var legacy_sig := _sign(old)
	var attempt := begin(g, "1.5.0.9")
	var selected := g.accept_authoritative_response(attempt, old, legacy_sig, verify, proof())
	if not selected.get("ok", false):
		printerr("old check fixture failed ", selected)
		quit(1)
		return
	var prior: String = selected["lease"]
	var new_id := g.begin_authoritative_check("stable")
	var ok: bool = not g.confirm_authoritative_latest(attempt, "1.5.0.9") and g.confirm_authoritative_latest(new_id, "1.5.0.99")
	g.fail_authoritative_check(attempt) # stale failure must not cancel newer result
	ok = ok and not g.is_current(prior) and not g.reauthorize_for_stage(prior, proof(), verify).get("ok", true)
	ok = ok and g.accept_authoritative_response(attempt, old, legacy_sig, verify, proof()).get("reason") == "stale_or_consumed_response"
	# A replay with a current transport attempt is still the wrong release.
	ok = ok and g.accept_authoritative_response(new_id, old, legacy_sig, verify, proof()).get("reason") == "not_checked_signed_latest"
	new_id = begin(g, "1.5.0.99")
	var invalid := latest.duplicate()
	invalid[3] ^= 1
	ok = ok and g.accept_authoritative_response(new_id, invalid, _sign(latest), verify, proof()).get("reason") == "invalid_signature"
	new_id = begin(g, "1.5.0.99")
	var latest_sig := _sign(latest)
	var current := g.accept_authoritative_response(new_id, latest, latest_sig, verify, proof())
	if not current.get("ok", false):
		printerr("exact latest fixture failed ", current)
		quit(1)
		return
	var lease: String = current["lease"]
	var returned: Dictionary = current["plan"]
	ok = ok and lease != prior and returned["downloads"]["b".repeat(64)]["release_ref"] == "v1.5.0.6"
	ok = ok and g.accept_authoritative_response(new_id, old, legacy_sig, verify, proof()).get("reason") == "stale_or_consumed_response" and g.is_current(lease)
	# Mutating the caller's result cannot retarget the stored lease.
	returned["latest"] = "1.5.0.6"
	var ready := g.reauthorize_for_stage(lease, proof().merged({"verified_cache": {"b".repeat(64): 11}}), verify)
	ok = ok and ready.get("ok", false) and ready.get("raw") == latest and ready.get("signature") == latest_sig
	ok = ok and ready.get("manifest_sha256") == sha(latest).hex_encode() and ready.get("latest") == "1.5.0.99"
	var drift := proof()
	drift["files"][0]["sha256"] = "f".repeat(64)
	ok = ok and not g.reauthorize_for_stage(lease, drift, verify).get("ok", true) and not g.is_current(lease)
	var malformed := manifest("1.5.0.99")
	malformed["schema_version"] = 1
	ok = ok and refused(g, JSON.stringify(malformed).to_utf8_buffer(), "1.5.0.99", "not_checked_signed_latest")
	malformed = manifest("1.5.0.99")
	malformed["channel"] = "test"
	ok = ok and refused(g, JSON.stringify(malformed).to_utf8_buffer(), "1.5.0.99", "not_checked_signed_latest")
	malformed = manifest("1.5.0.99")
	malformed["windows_managed"]["target_version"] = "1.5.0.98"
	ok = ok and refused(g, JSON.stringify(malformed).to_utf8_buffer(), "1.5.0.99", "not_exact_stable_latest")
	malformed = manifest("1.5.0.99")
	malformed["windows_managed"]["blobs"]["b".repeat(64)]["parts"][0]["url"] = "https://github.com/wrong/repo/not-authorized"
	ok = ok and refused(g, JSON.stringify(malformed).to_utf8_buffer(), "1.5.0.99", "invalid_content_reference")
	var ambiguous := ('{"version":"1.5.0.6",' + JSON.stringify(manifest("1.5.0.99")).substr(1)).to_utf8_buffer()
	ok = ok and refused(g, ambiguous, "1.5.0.99", "ambiguous_signed_json")
	var before := verifies
	var large := PackedByteArray()
	large.resize(Previous.MAX_MANIFEST + 1)
	new_id = begin(g, "1.5.0.99")
	ok = ok and g.accept_authoritative_response(new_id, large, latest_sig, verify, proof()).get("reason") == "invalid_envelope_bounds" and verifies == before
	ok = ok and g.begin_authoritative_check("beta") == -1
	print("WINDOWS_MANAGED_INTAKE_OK rsa=true stale_replay_rejected=true historical_blob=true stage_reauthorized=true" if ok else "WINDOWS_MANAGED_INTAKE_FAIL")
	quit(0 if ok else 1)
