extends SceneTree

const Boot = preload("res://update/windows_generation_boot_policy.gd")
var _checked := 0
var _failures := 0

func _known_root() -> Boot.Evidence:
	var e := Boot.Evidence.new()
	e.installation_verified = true
	e.v1 = Boot.V1.EXACT_COMMITTED
	e.v2 = Boot.V2.NO_JOURNAL
	e.pointer = Boot.Pointer.ROOT_05
	e.pointer_authoritative = true
	e.active_generation_verified = true
	e.admission = Boot.Admission.OWNED_NORMAL
	return e

func _expect(e: Boot.Evidence, desired: Boot.Action, checkpoint: String) -> void:
	var got := Boot.decide(e)
	_checked += 1
	var services := desired in [Boot.Action.RUN_ACTIVE, Boot.Action.RUN_LEGACY_MAIN]
	var legacy_receipt := desired == Boot.Action.RUN_LEGACY_MAIN
	var trial_receipt := desired == Boot.Action.PROBE_NEW_GENERATION
	var mutate := desired in [Boot.Action.PUBLISH_POINTER_ONLY, Boot.Action.RESTORE_POINTER_ONLY]
	if got.action != desired or got.allow_normal_services != services 		or got.allow_legacy_same_pid_receipt != legacy_receipt or got.allow_trial_receipt_only != trial_receipt 		or got.allow_pointer_mutation != mutate:
		_failures += 1
		push_error("%s: expected %d and matching authority; got %s" % [checkpoint, desired, got])

func _initialize() -> void:
	var e := _known_root()
	_expect(e, Boot.Action.RUN_ACTIVE, "verified 05 standalone or legacy-committed baseline")
	e.v1 = Boot.V1.NO_JOURNAL
	_expect(e, Boot.Action.RUN_ACTIVE, "manually provisioned verified 05, no v2")
	e.v2 = Boot.V2.STAGING
	_expect(e, Boot.Action.HOLD, "unqualified manual install cannot promote v2")
	e = _known_root()
	e.admission = Boot.Admission.OTHER_OWNS
	_expect(e, Boot.Action.WAIT, "simultaneous ordinary non-holder cannot start services")
	e.admission = Boot.Admission.NONE
	_expect(e, Boot.Action.HOLD, "unowned launch cannot start services")
	e = _known_root()
	e.installation_verified = false
	_expect(e, Boot.Action.HOLD, "unverified installation")
	e = _known_root()
	e.pointer_authoritative = false
	_expect(e, Boot.Action.HOLD, "pointer name exists but no authoritative evidence")

	e = _known_root()
	e.v1 = Boot.V1.EXACT_PENDING
	_expect(e, Boot.Action.HOLD, "legacy pending, ordinary launch while helper absent")
	e.launch = Boot.Launch.V1_PROBATION
	e.admission = Boot.Admission.VERIFIED_V1_BOUND
	_expect(e, Boot.Action.HOLD, "v1 argv present, but not exact same-PID proof")
	e.legacy_same_pid_receipt_bound = true
	_expect(e, Boot.Action.RUN_LEGACY_MAIN, "04 helper's bound 05 candidate loads proper main and writes legacy receipt")
	e.admission = Boot.Admission.OTHER_OWNS
	_expect(e, Boot.Action.WAIT, "second legacy candidate never receives admission")
	e.admission = Boot.Admission.VERIFIED_V1_BOUND
	e.v2 = Boot.V2.STAGING
	_expect(e, Boot.Action.HOLD, "legacy claim cannot run during v2 transaction")
	e.v2 = Boot.V2.NO_JOURNAL
	e.v1 = Boot.V1.EXACT_COMMITTED
	_expect(e, Boot.Action.HOLD, "no replay of legacy probation args after commit")

	e = _known_root()
	e.v2 = Boot.V2.STAGING
	_expect(e, Boot.Action.RUN_ACTIVE, "kill during stage; old immutable body remains complete")
	e.active_generation_verified = false
	_expect(e, Boot.Action.HOLD, "staging denied if old active files are mixed or corrupt")
	e = _known_root()
	e.v2 = Boot.V2.STAGING
	e.pointer = Boot.Pointer.PREVIOUS
	_expect(e, Boot.Action.HOLD, "previous cannot coexist without validated prior proof")
	e.previous_generation_verified = true
	_expect(e, Boot.Action.RUN_ACTIVE, "subsequent staging can leave exact old selected generation running")
	e.pointer = Boot.Pointer.TARGET
	_expect(e, Boot.Action.HOLD, "pending staging cannot be made active by a pointer name")

	e = _known_root()
	e.v2 = Boot.V2.TRIAL
	e.target_generation_verified = true
	_expect(e, Boot.Action.HOLD, "ordinary launch doesn't activate an unaccepted v2 image")
	e.launch = Boot.Launch.V2_PROBATION
	e.admission = Boot.Admission.VERIFIED_V2_BOUND
	_expect(e, Boot.Action.HOLD, "trial argv alone cannot run target")
	e.trial_launch_bound = true
	_expect(e, Boot.Action.PROBE_NEW_GENERATION, "validated v2 trial can write only isolated readiness receipt")
	e.admission = Boot.Admission.OTHER_OWNS
	_expect(e, Boot.Action.WAIT, "two simultaneous trials cannot both probe")
	e.admission = Boot.Admission.VERIFIED_V2_BOUND
	e.target_generation_verified = false
	_expect(e, Boot.Action.HOLD, "trial with one missing managed file")
	e.target_generation_verified = true
	e.pointer = Boot.Pointer.TARGET
	_expect(e, Boot.Action.HOLD, "target pointer is too early until trial terminal proof")

	e = _known_root()
	e.v2 = Boot.V2.TERMINAL_READY
	e.target_generation_verified = true
	e.trial_accepted = true
	_expect(e, Boot.Action.HOLD, "ordinary launch cannot publish even accepted target")
	e.launch = Boot.Launch.RECOVERY
	e.admission = Boot.Admission.OWNED_RECOVERY
	_expect(e, Boot.Action.PUBLISH_POINTER_ONLY, "kill after durable acceptance before pointer permits atomic publish only")
	e.admission = Boot.Admission.OTHER_OWNS
	_expect(e, Boot.Action.WAIT, "second process cannot race pointer publish")
	e.admission = Boot.Admission.OWNED_NORMAL
	e.launch = Boot.Launch.NORMAL
	e.pointer = Boot.Pointer.TARGET
	_expect(e, Boot.Action.RUN_ACTIVE, "kill after authoritative pointer flip before cleanup runs target")
	e.trial_accepted = false
	_expect(e, Boot.Action.HOLD, "pointer flipped but missing exact trial readiness proof")
	e.trial_accepted = true
	e.v2 = Boot.V2.COMMITTED
	_expect(e, Boot.Action.RUN_ACTIVE, "normal committed generation")
	e.target_generation_verified = false
	_expect(e, Boot.Action.HOLD, "committed pointer with corrupt generation denies services; no automatic downgrade")

	e = _known_root()
	e.v2 = Boot.V2.ROLLBACK_AUTHORIZED
	e.pointer = Boot.Pointer.TARGET
	e.trial_accepted = true
	e.previous_generation_verified = true
	e.authorized_local_rollback = true
	_expect(e, Boot.Action.HOLD, "ordinary launcher cannot perform or override rollback")
	e.launch = Boot.Launch.RECOVERY
	e.admission = Boot.Admission.OWNED_RECOVERY
	e.previous_generation_verified = false
	_expect(e, Boot.Action.HOLD, "unknown rollback source does not modify pointer")
	e.previous_generation_verified = true
	_expect(e, Boot.Action.RESTORE_POINTER_ONLY, "recovery leases exact previous generation; no services until flip")
	e.pointer = Boot.Pointer.PREVIOUS
	e.launch = Boot.Launch.NORMAL
	e.admission = Boot.Admission.OWNED_NORMAL
	_expect(e, Boot.Action.RUN_ACTIVE, "kill after rollback pointer flip before cleanup launches only authenticated previous")
	e.authorized_local_rollback = false
	_expect(e, Boot.Action.HOLD, "rollback mark cannot stand in for downgrade authorization")
	e.authorized_local_rollback = true
	e.v2 = Boot.V2.ROLLED_BACK
	_expect(e, Boot.Action.RUN_ACTIVE, "valid completed rollback")
	e.active_generation_verified = false
	_expect(e, Boot.Action.HOLD, "rollback pointer with unknown/corrupt previous")

	e = _known_root()
	e.v2 = Boot.V2.UNKNOWN
	_expect(e, Boot.Action.HOLD, "torn/unknown journal")
	if _failures == 0:
		print("TRENVOQ_WINDOWS_BOOT_POLICY_SMOKE_OK checks=", _checked, " pure=true native=false")
	quit(1 if _failures else 0)
