# Production Windows inert native preflight edge

The Windows Boot gate now has a strictly inert branch for an export compiled
with the trenvoq_generation_secondary feature. The default executable path,
normal profile bootstrap, and stock v1 receipt remain unchanged. Even a valid
route, a successful connection and a successful reply leave the process in
HOLD (exit 78); this code cannot load Main or start the parked autoloads, read
or write a user profile, or invoke an installer. It accepts one bounded frame
route on IPv4 localhost only. A CLI argument identifies the endpoint but
confers no authority.

Native call order for the future trusted launcher:

1. Independently validate the existing signed release envelope and staged
   inventory, then keep the native exclusive install lease, ancestry pins
   and hash-verified immutable image held by the native installer. The
   managed singleton API's raw transport and UI Boolean are not a proof.
2. Instantiate WindowsGenerationInertPreflight and use
   WindowsGenerationTrialContainment.OpenInertPreflightSuspended with those
   handles and that unique route. The job still starts suspended and retains
   the authentic local handles; stale, copied or unrelated processes can't
   be attached as an observation source.
3. No resume is available from this component. The separately reviewed
   trusted launcher must prove real install containment and signed stage,
   then resume the already-owned instance without broad inherited handles
   or elevated token. A refused, replaced or unverified worker cannot be
   used as a fallback.
4. Observe with the signed target version under the same retained route.
   The receiver compares two reciprocal kernel TCP owner observations to
   the exact suspended-creation process handle (PID + birth), job, canonical
   file identity and PE version. It checks the fixed release-domain nonce
   frame as a separate condition. No second attempt or cross-worker reuse.
5. The resulting typed InertReadiness describes only actual inert Boot,
   not product health, normal runtime admission, restart-safe READY,
   updater-button status or authorization to mutate a deployed pointer.

This deliberately does not implement signature trust by accepting an
unverified manifest, caller-supplied Boolean or quality marker. It does not
introduce a new crypto algorithm or singleton. Existing native containment
test now additionally proves that a routed suspended child cannot produce
readiness. The independent runner using -ProductionInert exercises the
real released Boot protocol with diagnostic-only owned-process supervision,
followed by natural HOLD; it is not a production resume/admission test.
