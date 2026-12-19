# Dispatcher from an external prepared layout

This diagnostic bridge has no install-root handle, executable path,
environment, or lease argument. Its authority input is the existing
`SiblingPreparation.PreparedLayout`, not a caller assertion. The actual
external lease and current preparation phase stay under the layout's
`phaseGate` through the diagnostic exchange. No new layout, directory,
lease, stage, journal or pointer is created by this edge. The legacy 05
image is opened read-only and can have no in-root updater lease or state.

The protected sibling ancestry is verified from the retained canonical
workspace and a held matching owner-private parent. Three fixed objects are
opened relative to held native parents, read-only, `FILE_OPEN` only and
without reparse following: `.tq-dispatcher` and
`.tq-dispatcher-scratch` under the external workspace, and
`TrenvoqManagedDispatcher.exe` under the dispatcher directory. The private
owner/SYSTEM policy, no extra alternate stream on the image, canonical NTFS
volumes/file ids, closed helper directory and empty scratch are required.
Someone with an authorized protected bundle/storage provisioning capability
must establish these assets separately; a missing object never triggers
creation. No model or real profile is opened.

The detached helper-bundle schema **`trenvoq.windows.dispatcher.bundle.v2`**
uses the existing embedded release public key. It binds the exact signed
installed 05 bridge SHA-256, selected target version and exact **signed raw
target-manifest SHA-256**, and supported image name, byte length and digest.
The independently authenticated target must match the layout's own target.
Thus differently signed bytes for even the same target version do not
substitute for the prepared bytes. The narrower old in-root diagnostic
bundle format is intentionally not accepted on this edge.

After content/provenance checks, the existing owner path from the contained
in-root diagnostic is reused only for private stdin/stdout/stderr, Job,
exact suspended process/image verification, and bounded request/exit.
One attempted exchange consumes this layout's dispatch slot, even on failure
once the native operation starts. There is no loopback listener or
alternate IPC route in this path. Return values are diagnostic only. This
cannot grant readiness, staleness/freshness authority, stage application or
activation. The requirements for protected host launch policy and no broad
concurrent handle inheritance are unchanged.

## Tests

```powershell
pwsh -NoLogo -NoProfile -File tests/windows_generation_external_dispatcher_smoke.ps1
pwsh -NoLogo -NoProfile -File tests/windows_generation_external_dispatcher_smoke.ps1 -NativeDispatcherExe <diagnostic PE from this disposable CI runner's NativeAOT build>
```

The first command compiles the whole adapter with the real topology sources
in a scratch assembly and uses an isolated fixture key. It checks correct
bridge/target/image binding, malformed signature, and byte-exact target
identity even when separately signed manifests describe the same version.
The second command is explicitly Windows Actions only. A never-executed
versioned predecessor, protected peer and genuine prepared layout sit in
the disposable runner. It checks rejection of a different (independently
signed) same-version target, absent helper without provisioning, and then
one actual native diagnostic exchange after **fixture-only** provisioning.
It verifies replay is denied, prior install and sentinel untouched, and
that neither active nor pending authority nor staged files are created.
A synthetic helper NACK is used deliberately; it is not app health.

No production descriptor, service wiring, release, or customer data is part
of this change. Do not treat portable tests as native pipe, ACL, or kernel
evidence.
