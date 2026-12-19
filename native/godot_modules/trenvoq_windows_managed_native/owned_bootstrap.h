#ifndef TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_H
#define TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_H

#include "core/variant/variant.h"
#include <memory>
#include <vector>

namespace trenvoq_owned_bootstrap {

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
enum class DispatcherProbeReply : uint8_t { denied, parsed_only };
class SignedOwnerInventoryPins final {
	std::unique_ptr<ParentPins> pins;
	String helper_sha;
	uint32_t helper_size=0;
	std::vector<uint8_t> signed_request;
	explicit SignedOwnerInventoryPins(std::unique_ptr<ParentPins> p_pins,const String &p_sha,uint32_t p_size,
			std::vector<uint8_t> p_request);
public:
	~SignedOwnerInventoryPins();
	// No public handle export. Missing/busy lease returns no authority.
	std::unique_ptr<ExistingDispatcherOwnerLease> try_hold_existing_dispatcher_owner_lease() const;
	// Native owner only; the result never has a resume or handle-export method.
	std::unique_ptr<SuspendedOwnedDispatcher> create_suspended_existing_dispatcher_once();
	DispatcherProbeReply run_exact_owned_dispatcher_diagnostic_once();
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
