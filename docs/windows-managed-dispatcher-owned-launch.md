# Authenticated native dispatcher launch (diagnostic only)

`RunAuthenticatedDispatcher` is an unwired, internal Windows leaf. It never
loads a DLL into the caller, starts Main, provides an updater-ready capability,
changes a pointer, writes to the live install, or opens model/profile files.
A result of 1, 2 or 3 remains only the dispatcher's reply to that diagnostic
request. Nothing treats it as fresh or authorized inventory.

## Wire trust and kernel binding

* Authenticate the exact stable 04→05 bridge envelope using the existing
  release public key, then authenticate a distinct bounded raw descriptor with
  the same release trust. The second JSON has the closed key set
  `schema: trenvoq.windows.dispatcher.bundle.v1`, `channel: stable`,
  `bridge_version: 1.5.0.5`, `bridge_sha256`, and `helper` with exactly
  `path: TrenvoqManagedDispatcher.exe`, `size`, `sha256`. No URI, runtime
  trust override, package path, command line, or signing changes.
* Start with already-held native handles for an owned install root, exact
  exclusive `owner.lease`, and separate empty owned scratch. Root NTFS
  validation, canonical GUID paths and file IDs bind the one exact fixed
  `.tq-dispatcher/TrenvoqManagedDispatcher.exe` leaf and the installed
  `AuroraFox.exe` to the lease; verify both signed lengths/digests, bridge PE
  version, absence of reparse/multiple links, and exact helper directory
  contents. Held read-share-only files stay pinned until the child exits.
* [Win32 Job+handle attributes](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-updateprocthreadattribute):
  the job has kill-on-close and only one process; on the same CreateProcessW
  call only the three explicit anonymous standard pipe handles are passed,
  no shell or process lookup fallback. Checks after suspended creation bind
  PID, primary thread, birth time, Job and actual image file ID before exactly
  one resume. Only a scoped finite binary request is written; cap reply to 8
  bytes and reject any stderr, extra output, disagreement, timeout or failure.
  I/O, resume and exit share a deadline after signature verification; a fixed
  teardown allowance of two seconds is separate. This does not claim that a
  kernel-blocked CreateProcess or disk call is preemptible.
* The child receives only a small explicit Windows environment and a private
  empty scratch as its working/profile/temp directory. Job lifetime limits do
  not sandbox OS filesystem or network privileges. That trust comes from the
  fixed release-authenticated diagnostic image (no external tools or paths).
  Do not point the diagnostic bundle at a general updater or dynamic host.

## Disposable test

```powershell
pwsh -NoLogo -NoProfile -File tests/windows_managed_dispatcher_owner_smoke.ps1
pwsh -NoLogo -NoProfile -File tests/windows_managed_dispatcher_owner_smoke.ps1 -NativeDispatcherExe <exact diagnostics-only NativeAOT image built on this CI runner>
```

The portable, first command compiles actual C# leaves twice in separate
processes: unchanged production key rejects the synthetic signature; in a
test-only source copy with an ephemeral public key, bridge validation succeeds
and wrong bridge/wrong filename are rejected. The second command uses only a
fresh synthetic install/scratch, a versioned inert PE which is never run as
`AuroraFox.exe`, and the compiled diagnostic helper, whose own production key
remains unchanged. It covers shared lease rejection, signed wrong image hash,
app-directory foreign entry, exact owned launch and complete private NACK
round-trip. Never pass a system or customer executable to the smoke. A
no-response/child-kill kernel case is a separate test before integration;
there is no portable claim about native PID, pipes, ACLs or timing.

## Remaining production gates

The protected install/scratch ancestry and no-broad-inheritance host policy
are requirements, not conditions established merely by a signed manifest or
directory handle. Holding a directory does not prevent adding a DLL under
writable ACLs. The future native owner must establish and retain the protected
ancestry and package binding and ensure no other thread creates an
unrestricted handle-inheriting process during the Win32 inheritable pipe
window (use a dedicated launch host with audited process-creation policy).
Never wire this leaf into arbitrary user-writable product directories or
normal app boot without those protections. The stock EXE-only bridge does not
provision the signed helper today. The production descriptor, approved package,
proper protected controller, actual Windows round-trip and timeout evidence,
and separate activation/recovery remain prerequisites. Keep managed readiness
false.

The isolated owner smoke also uses an in-install lease filename. This is
**not** a production layout: the current known-good root refuses reserved
lease names on restart. A production controller must pass the independently
verified external preparation lease and prove predecessor continuity. Do not
wire the fixture lease topology into the installed application.
