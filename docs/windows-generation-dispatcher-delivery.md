# Windows dispatcher delivery without breaking the EXE-only bridge

## Chosen shape

Keep AuroraFox.exe as the original official Godot Windows export containing
the app PCK. Do not put a launcher executable or console wrapper at that path.
The stock 1.5.0.4 component helper starts and measures the replacement
AuroraFox.exe itself. A wrapper that launches Godot as another process changes
the PID in the 1.5.0.5 readiness receipt and is incompatible with that gate.

The regular EXE may contain **data** inside its authenticated PCK, including
an exact Windows PE helper and a pinned descriptor. Stock 04 can still receive
an asset with the single root member AuroraFox.exe; helper bytes become part
of the signed whole-executable hash and require no extra install entry for the
v1 transition. A file being readable from res:// is not proof that Windows
LoadLibrary, a GDExtension, or a CLR can execute it directly from the PCK.
This spike deliberately performs no helper extraction or launch.

## Runnable, disposable spike

In an exact pilot checkout on Windows CI with the Godot console editor and
official debug templates installed, run:

    pwsh -NoProfile -File tests/windows_generation_embedded_dispatcher_spike.ps1 -GodotConsole <godot_console.exe>

The script archives the checked-out revision into its own scratch location,
compiles the actual .NET production native-boundary files into a managed PE,
includes the PE as data in the unwrapped AuroraFox.exe's PCK, and launches
that installed filename directly. It validates the embedded size/digest in
the exact same OS process whose actual product code authors the existing 05
component readiness receipt after Main readiness. The parent compares that
PID and nonce to the actual started process and then verifies an EXE-only ZIP
shape without uploading or retaining an artifact. Neither a loose helper nor
a separate PCK is present beside the launched executable. It doesn't load the
managed PE. The script uses an isolated synthetic profile.

The prepared.claim path and original arguments follow the stock 04 shape,
but its old prepared record is synthetic. The test does **not** install or
run verified stock04, sign a candidate, prove that stock04 applies the actual
new artifact, or prove that a managed helper can execute on an owner's PC.
A final acceptance test must exercise that signed legacy update end to end.

## Required delivery work before activation

1. Build a deterministic, Windows x64 bootstrap/service with a checked native
   ABI and dependency closure. Prefer a runnable native binary or an
   independently tested self-contained managed executable with no assumption
   that pwsh/.NET is present. The assembly used here is not that host.
2. Embed a reviewed payload identity and bounded extraction inventory in the
   authenticated root artifact. Require the exact signed root image and an
   authorized installed context before selecting it. Windows DLL/EXE loading
   still needs verified native file identity (not a raw path, env, version
   string or command-line claim). Use a protected, native-verified directory,
   reject reparse/sideload paths, create a new bounded file, and verify exact
   bytes under held object/ACL/volume pins before executing or loading. The
   signed inventory must cover any extra runnable DLL/runtime the host needs.
3. Preserve the stock04 same-process receipt path: do not activate or create
   v2-owned state while that v1 transaction is pending. Defer native
   registration until verified legacy completion. In particular do not create
   .tq-generations/owner.lease/active on real installs before the selector is
   capable of recovering them; the current product gate intentionally holds.
4. A separate service cannot register an Engine singleton by itself. Either
   a thin reviewed in-process Windows bridge registers the existing
   TrenvoqWindowsManagedNative ABI and verifies its local IPC peer, or a
   properly packaged native GDExtension/engine module supplies it directly.
   No scripts or fixture feature may substitute for that provider.
5. Native readiness and durable transaction authority remain separate from
   packaging: secure native stage admission, contained probe, real allowed
   Main, crash recovery and active generation switch must pass on the signed
   candidate in an isolated installed Windows test before enabling managed
   updates or publishing anything.

If the checked embedding/loader/ACL or native dependency closure cannot be
demonstrated, use one separately verified signed full installer to deliver the
root app plus the native provider/runtime files; leave the legacy EXE-only
04→05 bridge and v2 affordance disabled. Do not publish a thin required helper
as a loose follow-up file for stock04 to copy: its existing path can only
replace AuroraFox.exe.
