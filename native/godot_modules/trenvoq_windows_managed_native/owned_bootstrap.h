#ifndef TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_H
#define TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_H

#include "core/variant/variant.h"
#include <memory>

namespace trenvoq_owned_bootstrap {

// Opaque evidence-and-pins only. Never exported to ClassDB or GDScript.
// No file writes, spawning, activation or readiness.
class ParentPins {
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

} // namespace trenvoq_owned_bootstrap
#endif
