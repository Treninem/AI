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
