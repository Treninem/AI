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
#include "signed_owner_inventory.h"
#endif

namespace trenvoq_owned_bootstrap {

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
	std::unique_ptr<ParentPins> pins;
	String helper_sha;
	uint32_t helper_size=0;
	std::vector<uint8_t> signed_request;
	bool retained_cache_role=false;
	std::array<uint8_t,32> retained_cache_manifest{};
	// Exact verified bytes retained privately for the fixed TQB3 order:
	// predecessor, target, helper descriptor; each body then signature.
	std::array<PackedByteArray,6> retained_cache_control_envelopes;
	std::shared_ptr<const uint8_t> retained_cache_issuer_binding;
	static std::unique_ptr<SignedOwnerInventoryPins> verify_bound(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &,bool);
	std::unique_ptr<SuspendedOwnedDispatcher> create_suspended_owned_once();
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
	// Narrow ordinary signed-purpose route. Currently stopped at an exact
	// owned suspended process and private pending input; no resume/grant.
	std::unique_ptr<SuspendedOwnedDispatcher> create_suspended_retained_cache_once();
#ifdef TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
	// Separate diagnostic driver only. Not bound at Godot startup or the
	// updater ABI; returns a scoped Job, never installation/ready state.
	std::unique_ptr<SuspendedOwnedDispatcher> exercise_retained_cache_bootstrap_for_fixture(unsigned deadline_ms);
#endif
	static std::unique_ptr<SignedOwnerInventoryPins> verify_retained_cache(
			const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,const PackedByteArray &,
			const PackedByteArray &,const PackedByteArray &);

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
