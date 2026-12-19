extends RefCounted
## Pure, inactive policy prototype. Only a privileged-by-ownership native
## adapter may construct these facts after verifying them under the same lease.
## Never populate Evidence directly from JSON, a path, environment, arguments,
## a PID, or an exposed receipt. This script opens no file and starts no work.

enum Launch { NORMAL, V1_PROBATION, V2_PROBATION, RECOVERY }
enum Admission { NONE, OWNED_NORMAL, OWNED_RECOVERY, VERIFIED_V1_BOUND, VERIFIED_V2_BOUND, OTHER_OWNS }
enum V1 { NO_JOURNAL, EXACT_COMMITTED, EXACT_PENDING, UNKNOWN }
enum V2 { NO_JOURNAL, STAGING, TRIAL, TERMINAL_READY, COMMITTED, ROLLBACK_AUTHORIZED, ROLLED_BACK, UNKNOWN }
enum Pointer { ROOT_05, PREVIOUS, TARGET, UNKNOWN }
enum Action { HOLD, WAIT, RUN_ACTIVE, RUN_LEGACY_MAIN, PROBE_NEW_GENERATION, PUBLISH_POINTER_ONLY, RESTORE_POINTER_ONLY }

class Evidence extends RefCounted:
	# Adapter verifies canonical installation ownership and frozen 05 root.
	var installation_verified := false
	var launch := Launch.NORMAL
	var admission := Admission.NONE
	var v1 := V1.UNKNOWN
	var v2 := V2.UNKNOWN
	var pointer := Pointer.UNKNOWN
	var pointer_authoritative := false
	# Verified contents for the pointer slot and its terminal predecessor;
	# prospective targets must be complete before they are probed/published.
	var active_generation_verified := false
	var target_generation_verified := false
	var previous_generation_verified := false
	# Bound process/version/nonce/lease proof, established outside the model.
	var legacy_same_pid_receipt_bound := false
	var trial_launch_bound := false
	# A validated terminal result from the isolated exact-image trial.
	var trial_accepted := false
	var authorized_local_rollback := false

static func decide(e: Evidence) -> Dictionary:
	if e == null or not e.installation_verified:
		return _decision(Action.HOLD)
	if e.admission == Admission.OTHER_OWNS:
		return _decision(Action.WAIT)
	if e.v1 == V1.UNKNOWN or e.v2 == V2.UNKNOWN or e.pointer == Pointer.UNKNOWN or not e.pointer_authoritative:
		return _decision(Action.HOLD)
	if e.v1 == V1.EXACT_PENDING:
		# 04's existing transaction expects the 05 candidate itself to load the
		# actual app and issue the bound same-PID receipt. This exception is
		# about unchanged v1 semantics, not permission to run a mixed v2 tree.
		if e.launch == Launch.V1_PROBATION and e.admission == Admission.VERIFIED_V1_BOUND 			and e.pointer == Pointer.ROOT_05 and e.v2 == V2.NO_JOURNAL and e.active_generation_verified 			and e.legacy_same_pid_receipt_bound:
			return _decision(Action.RUN_LEGACY_MAIN)
		return _decision(Action.HOLD)
	if e.launch == Launch.V1_PROBATION:
		return _decision(Action.HOLD)
	# A v2 journal must never run from old 04 or an uncommitted v1 handoff.
	if e.v2 != V2.NO_JOURNAL and e.v1 != V1.EXACT_COMMITTED:
		return _decision(Action.HOLD)
	if e.v2 == V2.NO_JOURNAL:
		if e.pointer == Pointer.ROOT_05 and e.active_generation_verified and _normal(e):
			return _decision(Action.RUN_ACTIVE)
		return _decision(Action.HOLD)
	match e.v2:
		V2.STAGING:
			if _last_known_good(e) and _normal(e):
				return _decision(Action.RUN_ACTIVE)
		V2.TRIAL:
			if _last_known_good(e) and e.target_generation_verified and e.trial_launch_bound 				and e.launch == Launch.V2_PROBATION and e.admission == Admission.VERIFIED_V2_BOUND:
				return _decision(Action.PROBE_NEW_GENERATION)
		V2.TERMINAL_READY:
			# Activation is explicit and atomic. Ordinary launch cannot
			# promote merely because a prepared target exists.
			if _last_known_good(e) and e.target_generation_verified and e.trial_accepted and _recovery(e):
				return _decision(Action.PUBLISH_POINTER_ONLY)
			# Authentic pointer flip is the commitment boundary. The last
			# cleanup record may be missing after deliberate interruption.
			if (e.pointer == Pointer.TARGET and e.active_generation_verified and e.target_generation_verified
				and e.trial_accepted and _normal(e)):
				return _decision(Action.RUN_ACTIVE)
		V2.COMMITTED:
			if e.pointer == Pointer.TARGET and e.active_generation_verified and e.target_generation_verified 				and e.trial_accepted and _normal(e):
				return _decision(Action.RUN_ACTIVE)
		V2.ROLLBACK_AUTHORIZED:
			# Do not choose an older image on any ordinary invalid input.
			# Recovery may choose the recorded previous immutable generation
			# only under explicit policy and its own exclusive admission.
			if e.pointer == Pointer.TARGET and e.previous_generation_verified and e.trial_accepted 				and e.authorized_local_rollback and _recovery(e):
				return _decision(Action.RESTORE_POINTER_ONLY)
			if _known_rollback(e) and _normal(e):
				return _decision(Action.RUN_ACTIVE)
		V2.ROLLED_BACK:
			if _known_rollback(e) and _normal(e):
				return _decision(Action.RUN_ACTIVE)
	return _decision(Action.HOLD)

static func _normal(e: Evidence) -> bool:
	return e.launch == Launch.NORMAL and e.admission == Admission.OWNED_NORMAL

static func _recovery(e: Evidence) -> bool:
	return e.launch == Launch.RECOVERY and e.admission == Admission.OWNED_RECOVERY

static func _last_known_good(e: Evidence) -> bool:
	return e.pointer in [Pointer.ROOT_05, Pointer.PREVIOUS] and e.active_generation_verified 		and (e.pointer != Pointer.PREVIOUS or e.previous_generation_verified)

static func _known_rollback(e: Evidence) -> bool:
	return (e.pointer == Pointer.PREVIOUS and e.active_generation_verified and e.previous_generation_verified
		and e.trial_accepted and e.authorized_local_rollback)

static func _decision(action: Action) -> Dictionary:
	return {
		"action": action,
		"allow_normal_services": action in [Action.RUN_ACTIVE, Action.RUN_LEGACY_MAIN],
		"allow_legacy_same_pid_receipt": action == Action.RUN_LEGACY_MAIN,
		"allow_trial_receipt_only": action == Action.PROBE_NEW_GENERATION,
		"allow_pointer_mutation": action in [Action.PUBLISH_POINTER_ONLY, Action.RESTORE_POINTER_ONLY],
	}
