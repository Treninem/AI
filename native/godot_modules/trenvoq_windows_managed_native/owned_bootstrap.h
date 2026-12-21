#ifndef TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_H
#define TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_H

#include "core/variant/variant.h"
#include <memory>
#include <vector>
#include <array>
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN)
#include "owned_original_lease_frame.h"
#include "owned_candidate_stage_offer.h"
#include "owned_review_part_demand.h"
#include "owned_review_ready_wire.h"
#include <initializer_list>
#endif
#include "signed_owner_inventory.h"
#include "ordinary_approval_seal.h"

namespace trenvoq_owned_bootstrap {
#ifdef WINDOWS_ENABLED
class ExistingDispatcherOwnerLease;
enum class RootRecoveryDecision {
	verified_previous_only, verified_candidate_for_launcher, verified_no_selector, verified_prior_restored
};
class OrdinaryRootRecovery final {
	struct Impl;
	std::unique_ptr<Impl> held;
	RootRecoveryDecision decision;
	explicit OrdinaryRootRecovery(std::unique_ptr<Impl>,RootRecoveryDecision);
	enum class ReadIntent { full_selection, interrupted_first_trial, prior_startup_only, prior_presence_only };
	static std::unique_ptr<OrdinaryRootRecovery> read_bound(const ExistingDispatcherOwnerLease *,
			ReadIntent=ReadIntent::full_selection);
	bool restore_exact_held_trial();
	// Private transfer only to the same-process native supervisor. Unlike
	// an OS handle integer or path, this moves all original handles once.
	static bool committed_resources_live(const Impl &);
	bool exact_committed_resources_live() const;
	std::unique_ptr<Impl> take_committed_resources();
	friend class OrdinaryCommittedRestartSupervisor;
	friend class SignedOwnerInventoryPins;

public:
	~OrdinaryRootRecovery();
	OrdinaryRootRecovery(const OrdinaryRootRecovery &)=delete;
	OrdinaryRootRecovery &operator=(const OrdinaryRootRecovery &)=delete;
	// Null means HOLD here, never a request to start a fallback image.
	static std::unique_ptr<OrdinaryRootRecovery> read_first_committed_root();
	// Caller must already hold the live ordinary owner capability. No
	// fallback reopen is allowed if that exact FILE_OBJECT is unavailable.
	static std::unique_ptr<OrdinaryRootRecovery> read_first_under_original_lease(const ExistingDispatcherOwnerLease &);

	// Native-only, not registered or wired into Boot. This exact operation
	// can only remove an authenticated first Trial and verify old-root
	// recovery, never select a generation or grant Main.
	static bool restore_interrupted_first_trial(const ExistingDispatcherOwnerLease * = nullptr);
	// Genuine prior-only result retains verified identity and exclusive
	// workspace ownership (when present). Never implies a startup grant.
	static std::unique_ptr<OrdinaryRootRecovery> read_first_prior_startup_under_custody(
			const ExistingDispatcherOwnerLease * = nullptr);

	// Read-only existing product root census: verified_no_selector or null/HOLD.
	// No startup authority is returned and no selector, catalog or lease is written.
	static std::unique_ptr<OrdinaryRootRecovery> probe_exact_prior_absence_under_custody();

	RootRecoveryDecision route() const { return decision; }
};
#endif
#ifdef WINDOWS_ENABLED
bool ordinary_candidate_probation_receipt_once();
int ordinary_committed_startup_state();
bool ordinary_report_initialized_main();
String ordinary_committed_core_asset_path(int64_t);
#endif


#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN) && defined(TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED)
bool fixture_candidate_verify_main_ticket_once();
bool fixture_candidate_main_grant_live();
bool fixture_candidate_report_main_ready();
void fixture_candidate_cancel_main();
#endif

// Opaque evidence-and-pins only. Never exported to ClassDB or GDScript.
// No file writes, spawning, activation or readiness.
class SignedOwnerInventoryPins;
class SuspendedOwnedDispatcher final {
	struct Impl;
	std::unique_ptr<Impl> held;
	explicit SuspendedOwnedDispatcher(std::unique_ptr<Impl> p_pins);
	friend class SignedOwnerInventoryPins;
public:
	~SuspendedOwnedDispatcher();
	SuspendedOwnedDispatcher(const SuspendedOwnedDispatcher &) = delete;
	SuspendedOwnedDispatcher &operator=(const SuspendedOwnedDispatcher &) = delete;
};
class ExistingDispatcherOwnerLease final {
	struct Impl;
	std::unique_ptr<Impl> held;
	explicit ExistingDispatcherOwnerLease(std::unique_ptr<Impl> p_pins);
	friend class SignedOwnerInventoryPins;
#ifdef WINDOWS_ENABLED
	friend class OrdinaryRootRecovery;
#endif

public:
	~ExistingDispatcherOwnerLease();
	ExistingDispatcherOwnerLease(const ExistingDispatcherOwnerLease &) = delete;
	ExistingDispatcherOwnerLease &operator=(const ExistingDispatcherOwnerLease &) = delete;
};
class ParentPins {
	friend class SignedOwnerInventoryPins;
	struct Impl;
	std::unique_ptr<Impl> held;
	explicit ParentPins(std::unique_ptr<Impl> p_pins);
	static std::unique_ptr<ParentPins> open_read_only_bound(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,bool);


public:
	~ParentPins();
	ParentPins(const ParentPins &) = delete;
	ParentPins &operator=(const ParentPins &) = delete;
	static std::unique_ptr<ParentPins> open_read_only(
			const PackedByteArray &p_bundle, const PackedByteArray &p_bundle_signature,
			const PackedByteArray &p_target, const PackedByteArray &p_target_signature);
#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
	bool materialize_then_discard_for_fixture();
#endif
};

// Inactive native-only witness. No accessors for handles, paths, or running
// a helper, and no implication that the signed target is the latest release.
enum class DispatcherProbeReply : uint8_t { denied, parsed_only
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN)
	 , review_stage_closed, review_canonical_repinned, review_main_prepared_suspended, review_main_observed_no_activation, review_private_committed_rolled_back, review_private_dead_first_denied
#endif
};
class SignedOwnerInventoryPins final {
#ifdef WINDOWS_ENABLED
	friend class OrdinaryRootRecovery;
#endif
	std::unique_ptr<ParentPins> pins;
	String helper_sha;
	uint32_t helper_size=0;
	std::vector<uint8_t> signed_request;
	bool retained_cache_role=false;
	std::array<uint8_t,32> retained_cache_manifest{};
	// Exact verified bytes retained privately for the fixed TQB3 order:
	// predecessor, target, helper descriptor; each body then signature.
	std::array<PackedByteArray,6> retained_cache_control_envelopes;
	// Only the ordinary verified factory mints this independent receipt.
	// It is not a TQB3 field, script value, or release authorization itself.
	ordinary_seal::Wire retained_ordinary_approval{};
	owner_inventory::CandidateRows ordinary_candidate_rows;
	owner_inventory::ApprovedOrdinaryTarget ordinary_signed_target;
	std::array<uint8_t,32> ordinary_signed_previous{};
	std::shared_ptr<const uint8_t> retained_cache_issuer_binding;
	struct CacheSession;
	std::unique_ptr<CacheSession> ordinary_cache;
	String ordinary_checked_latest;
	static std::unique_ptr<SignedOwnerInventoryPins> verify_bound(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &,bool,const owner_inventory::ApprovedOrdinaryTarget * = nullptr);
	// No current ordinary caller: requires an independently approved target
	// supplied by a future native intake, never a GDScript IPC/handle argument.
	static std::unique_ptr<SignedOwnerInventoryPins> verify_ordinary_retained_inputs(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &,const owner_inventory::ApprovedOrdinaryTarget &);
	std::unique_ptr<SuspendedOwnedDispatcher> create_suspended_owned_once();
	std::unique_ptr<SuspendedOwnedDispatcher> create_suspended_retained_cache_once();
	// The production-compiled implementation is native-private. Its receiver
	// can only be obtained from the independently authenticated V3 factory.
	// An ACK proves custody, never provider readiness or install authority.
	std::unique_ptr<SuspendedOwnedDispatcher> begin_retained_cache_custody_once(unsigned deadline_ms);
	static std::unique_ptr<SignedOwnerInventoryPins> prepare_ordinary_owner_from_signed_offer(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &,const String &);
	bool issue_retained_cache_to_connected_helper_once(SuspendedOwnedDispatcher &,unsigned deadline_ms);
	bool write_retained_cache_control_once(SuspendedOwnedDispatcher &,unsigned deadline_ms);

#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN)
	owner_inventory::CandidateRows review_signed_rows;
	PackedByteArray review_signed_bridge,review_signed_bridge_sig;
	bool prepare_review_main_job_suspended(SuspendedOwnedDispatcher &,const PackedByteArray &,const PackedByteArray &);
	bool run_review_candidate_main_with_offline_scope(SuspendedOwnedDispatcher &) const;
	bool send_owned_review_main_ticket(SuspendedOwnedDispatcher &,unsigned milliseconds) const;
	trenvoq_fixture_main_ticket::ReadyVerdict observe_review_main_receipt(SuspendedOwnedDispatcher &,unsigned milliseconds) const;
	bool repin_review_candidate_offer(SuspendedOwnedDispatcher &,const trenvoq_owned_candidate::Offer &,
			const trenvoq_owned_candidate::Hash &) const;
	DispatcherProbeReply run_review_or_diagnostic(bool,const PackedByteArray *canonical_bytes=nullptr,
			const PackedByteArray *ticket=nullptr,const PackedByteArray *ticket_sig=nullptr);
	bool duplicate_review_original_owner_once(SuspendedOwnedDispatcher &,trenvoq_owned_lease::Wire &) const;
#endif
	explicit SignedOwnerInventoryPins(std::unique_ptr<ParentPins> p_pins,const String &p_sha,uint32_t p_size,
			std::vector<uint8_t> p_request);
public:
	~SignedOwnerInventoryPins();
	// No public handle export. Missing/busy lease returns no authority.
	std::unique_ptr<ExistingDispatcherOwnerLease> try_hold_existing_dispatcher_owner_lease() const;
	// Native owner only; the result never has a resume or handle-export method.
	std::unique_ptr<SuspendedOwnedDispatcher> create_suspended_existing_dispatcher_once();
#ifdef TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
	// Separate diagnostic driver only. Not bound at Godot startup or the
	// updater ABI; returns a scoped Job, never installation/ready state.
	std::unique_ptr<SuspendedOwnedDispatcher> exercise_retained_cache_bootstrap_for_fixture(unsigned deadline_ms);
#endif
	static std::unique_ptr<SignedOwnerInventoryPins> verify_retained_cache(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &);

	// Normal app read-only preview. All six external byte buffers are
	// independently verified before consulting the running install. It
	// exports no owner pointer or state and never creates a process/lease.
	static bool preview_signed_ordinary_offer(const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const String &checked_latest);
	// The lifetime is held by the native singleton; never returned to script.
	static std::unique_ptr<SignedOwnerInventoryPins> confirm_ordinary_offer_custody(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const String &);
	bool begin_managed_cache(const PackedByteArray &,const PackedByteArray &,const String &,const String &);
	int64_t managed_part_offset(const String &,int64_t);
	bool append_managed_part(const String &,int64_t,int64_t,const PackedByteArray &);
	bool finish_managed_part(const String &,int64_t);
	bool close_managed_cache(bool);
	bool ordinary_session_live() const;
	DispatcherProbeReply run_exact_owned_dispatcher_diagnostic_once();
#if defined(WINDOWS_ENABLED) && defined(TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN)
	bool run_owned_lease_stage_for_disposable_review_once();
	bool run_owned_canonical_cache_for_disposable_review_once(const PackedByteArray &changed_app);
	bool run_owned_main_preparation_for_disposable_review_once(const PackedByteArray &changed_app,
			const PackedByteArray &ticket,const PackedByteArray &ticket_sig);
#endif
	SignedOwnerInventoryPins(const SignedOwnerInventoryPins &) = delete;
	SignedOwnerInventoryPins &operator=(const SignedOwnerInventoryPins &) = delete;
	static std::unique_ptr<SignedOwnerInventoryPins> verify(
			const PackedByteArray &bridge,const PackedByteArray &bridge_signature,
			const PackedByteArray &bundle,const PackedByteArray &bundle_signature,
			const PackedByteArray &target,const PackedByteArray &target_signature);
};

#ifdef TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED
uint64_t fixture_dispatcher_attempt_counts();
uint32_t fixture_dispatcher_lease_status();
#endif

} // namespace trenvoq_owned_bootstrap
#endif
