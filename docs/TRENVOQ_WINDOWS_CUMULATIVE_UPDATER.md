# TRENVOQ Windows: cumulative managed updates

Staged source/test work only. This branch is not a published update. No change
to stable feed or release signing in this change. The installed 1.5.0.4 still
uses its exact signed v1 EXE-only bridge to install 1.5.0.5. Its old manifest
envelope/keys and process readiness contract must continue to work.

The v2 target is one signed latest manifest for the complete managed set, never
a chain of intermediate releases. The initial allowlist covers the executable
and the two owner-controlled bundled maintenance scripts, treated as data by
the updater. The managed set explicitly excludes personal profile, settings,
shared model/runtime, uninstaller and unknown files. Checks are by byte size
and SHA-256, not timestamps or filename existence. At click time the existing
component lane refreshes the signed offer and discovery does not start a
background transfer. Noncomponent platforms keep their previous behavior.

A v2 release candidate references previously published canonical blobs from
reviewed immutable same-repository releases when their complete digests match.
Publisher planning is local only. It does not populate the catalog, upload,
sign, delete, or mark a release latest. Future publisher must resolve and verify
the retained catalog and never garbage-collect blobs still referenced from any
supported released manifest. The runtime verifies both signed metadata and the
bytes it consumes. A historical blob is not a historical app update.

This change includes a pure v2 client selection plan and read-only NTFS
inventory proof; neither is wired into v2 activation. The guarded Windows
workflow verifies discovery, malformed cases, and native probe on synthetic
temporary install files. It does not prove installation from 1.5.0.4 or a
complete v2 install.

Release is gated on an isolated boot proof and crash-recoverable whole-set
activation. Preserve old-v1 same-PID readiness. Prefer immutable staged
generations and a single authenticated durable selector; no services should
load uncommitted payload or an unverified root. Verify complete target, launch
trial without product side effects, commit only after authentic readiness, and
keep the old generation on failure. Test power loss before/during each
step, simultaneous launch, tampering, resume, v1 bootstrap and v2 direct to
latest; confirm unchanged model and private data hashes. Never expose a new
stable feed until those native gates and trusted publication pass.

## Isolated recovery and resume gates added in the same pilot

The download fixture starts separate processes in one isolated test profile:
it resumes only the interrupted chunk, rejects bad whole-file content and
stale plans, and never hits the network. The abstract storage guard must
not be used as proof of Windows path/handle safety by the live application.
The generation-pointer fixture exercises a synthetic local NTFS directory
with exclusive writer admission, checked expected pointer, flush and rename,
plus refusal/rollback. It still does not wire native launch, validate real
install/personal profiles, or prove loss of power at every boundary.

A separate test-only debug export, built exclusively from a disposable copy
with the explicitly isolated fixture overlay, exercises the real startup path
on Windows with typed **fixture** facts. It is not a trusted native admission
provider, actual 04 receipt proof, or a release artifact.

The native generation-location and image fixtures validate identity using only
anonymous Windows runner files. The process fixture keeps its copied, pinned
image suspended until it terminates its original process handle. It never
loads application code. The pure feed-intake gate verifies detached signatures
against the exact bytes selected by an independently confirmed latest check;
it is not wired to the live network or to activation.

The sidebar bridge fixture connects the actual button instance to a fake
transport, checks a newer signed offer at click time, and rejects a late older
reply. It cannot reach the production update manager or install anything.
The independent transaction fixture uses a real isolated Windows lease,
staged synthetic bytes, and exact suspended process identity. Its readiness
receipt is deliberately substituted test evidence; suspended fixtures never
start product services. It is not complete installed-app acceptance.
