# Same-PID Godot and separate NativeAOT updater backend

The supported packaging candidate is a self-contained native C# **dispatcher
EXE**. It is not the application's entrypoint. The installed or candidate
`AuroraFox.exe` remains Godot and retains the actual PID expected by stock 04's
legacy receipt. No dispatcher is needed or started on stock 04's path to 05.
Do not start a child EXE as a substitute for the stock04 receipt.

[Microsoft's NativeAOT library documentation](https://learn.microsoft.com/dotnet/core/deploying/native-aot/libraries)
supports shared libraries, not static application libraries, and disallows
unloading. Linking a NativeAOT static library directly into the Godot PE is
therefore not the supported delivery path. A shared DLL may work with a
separate verified installer, but it does not solve the EXE-only bridge and
executes a library constructor in the main UI process. The dispatcher
keeps managed execution and its lifetime isolated; the only additional
runtime requirement should be normal platform libraries, not installed .NET.

This isolated project compiles the **actual**
`windows_generation_signed_inventory.cs`. No stage logic is linked.
On Windows x64, with a pinned official .NET SDK 10.0.405 and MSVC Windows
build tools available, run from a disposable checkout:

```powershell
pwsh -NoLogo -NoProfile -File tests/windows_managed_dispatcher_nativeaot_smoke.ps1 -NativeAot
```

The runner only publishes into a scratch tree, copies the native image by
itself and exercises that exact EXE directly. No binary upload or release
operation. The same runner without `-NativeAot` uses installed PowerShell Core
to compile C# and exercises the **same entry and binary protocol** in a
separate managed process. That is not native linking or native packaging
evidence. The pinned SDK is an exact prototype toolchain, not a shipping
security baseline; pin a supported serviced production SDK/runtime and record
the resulting binary digest before qualification.

## Private diagnostic ABI, version 1

A native parent sends exactly one little-endian 32-byte header, the exact
original manifest bytes (2..8,388,608 bytes), and the detached 512-byte
signature; then closes stdin. Header: 4 bytes ASCII `TQD1`, uint32 operation,
uint32 manifest length, uint32 signature length, four uint32 version parts.
Operation 1 inspects only the exact 04→05 bridge and requires zero request
version. Operation 2 inspects v2 inventory format and requires an exact supplied
four-part version (0..65535 per component). In the latter, the supplied version
is checked for grammar consistency with a signed payload, **not** authorized
latest. The helper is deliberately incapable of opening a path, loading an
executable, signing, running code, changing a pointer, or acting on a claim
from the request. Input paths only exist within signed grammar and are never
dereferenced. The eight-byte reply contains `TQR1` and uint32 `1`
(malformed), `2` (inventory rejected), or `3` (authenticated inventory parsed
only). A clean exit means a reply was emitted, not that any update is ready.
Unexpected stderr, framing, crashes, timeout or extra bytes must be treated
as rejection. The synthetic accepted vectors use an ephemeral key in a separate
nonshipping managed test copy; the library built for `-NativeAot` always uses
the unchanged C# release trust anchor and initially only has rejection controls.

## Before the static Godot module may invoke this helper

No loader/launcher registration or GDScript surface is introduced here.
No runtime argument, folder, executable name, or bare dependency lookup may
determine helper identity. A native parent must choose a single fixed member
of an authenticated bundle, hold the exact signed helper image and canonical
protected directory from before creation through native process
identity/creation-time confirmation, and fail closed on failure. Packaging must
decide how signed bytes and protected storage are provisioned without changing
the stock 04 EXE-only protocol; adding an unsigned neighbor is not acceptable.
A privately staged embedded executable may only be considered after authorized
package/signature verification and a non-reparse, protected layout/proven
handle lifecycle. Nothing in this proof performs extraction.

After authentication, a future native controller must create only that held
image with an explicit bounded environment and fixed working directory, a
kill-on-close Job/owned process handle, and an allowlist of exactly the
required anonymous inherited pipe handles. It must fence duplicate work,
deadline pipe write, EOF, bounded reply read and process exit, then close pipes
and reclaim the exact child. No real profile, model, install writes or external
network access belongs in this initial diagnostic round-trip. No fallback
executable or shell invocation. Caller-controlled booleans and status 3 must
never substitute for authenticated live bytes, lease, staged-file ownership,
inert process trial or promotion. Keep `managed_update_ready() == false`
until independent production qualification of those pieces.
