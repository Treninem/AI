# Native managed-provider registration: disabled ABI prototype

This is a native Godot ABI implementation, not a GDScript stand-in. It
registers the scriptless class and Engine singleton TrenvoqWindowsManagedNative.
The no-argument methods have the declared types bool and Dictionary and return
false and an empty Dictionary respectively. It deliberately does not install
or scan the product, read a profile, launch a helper, accept a request, read
a model, or enable the update button. Instantiating the ClassDB type separately
does not bypass this policy.

The tiny C provider has no godot-cpp or CLR dependency. The smoke compiles it
against the exact official host's generated GDExtension header and method
metadata. It checks the fixed host digest given by the controlling CI job,
validates x86-64/single precision and actual engine commit, then verifies an
ephemeral test-signed manifest covering the exact full fixture installation
including the library and descriptor under pinned file handles. Tampering
is rejected before Godot loads anything. No manifest, certificate, or key
from this fixture is a production trust root or distribution credential.

In a disposable Windows CI workspace with the official Godot 4.7.1 x64
executable (a13da4feb build), an MSVC x64 toolchain and the already verified
binary digest, run:

    pwsh -NoProfile -File tests/windows_generation_native_provider_registration_smoke.ps1 -GodotExecutable <godot.exe> -GodotSha256 <verified-sha256>

The runner derives headers from that host, builds the Windows DLL, stages
an authenticated package layout with no auto-imported extension list, then
uses Godot's supported explicit GDExtensionManager loader. It checks native
ClassDB and singleton identity, type metadata, dynamic and statically typed
GDScript calls, collision protection in the extension and the permanently
false capability. Linux 4.8 official may also be used for a portable smoke;
it is not a Windows or 4.7.1 claim.

## Loader and packaging decisions

- **Official Godot + full package, external GDExtension:** supported loading
  route shown here. Production would need a release-authenticated DLL,
  descriptor and complete runtime inventory, guarded installation ACL/path
  identity, and a trusted pre-load entry. Do not rely on a filename, an
  executable's untrusted command line, or an auto-imported extension list
  to grant authority. The smoke's ephemeral signer and temporary launcher
  are not that production loader. This patch does not add a descriptor to
  the product, add it to an installer, or change any current app capability.
- **Official Godot + EXE-only PCK:** an embedded DLL or PE blob is readable
  data, not a mapped native module. Windows' OS loader requires a verified
  real file for the normal GDExtension path. Without an already-trusted
  pre-load native/root bootstrap, PCK-only is not an authenticated native
  provider installation. Do not self-seed by extracting bytes from user://,
  an arbitrary installation path, or a caller-provided digest/receipt.
- **Custom Godot export template + static native module:** a plausible
  future same-PID single-EXE route, distinct from this DLL. Compile the
  reviewed native registry/backend into a custom pinned Godot Windows
  template, embed the PCK, and keep the exported AuroraFox.exe as the
  actual process. Build and verify both official-version-compatible export
  profiles, and qualify the exact signed stock04 transition with the real
  05 readiness writer before deployment. An external helper alone cannot
  register an Engine singleton in the original Godot process. A wrapper
  spawning another Godot PID would break the legacy receipt.
- If the custom root cannot be qualified, a separately authenticated full
  installer can deliver the signed external native provider and dependencies.
  That is a different delivery path and requires the owner's decision. It
  does not alter or implicitly replace the user's EXE-only 04-to-05 bridge.

Official primary references: Godot's 4.7 GDExtension engine API and the pinned
host-generated headers; Godot's comparison of GDExtension versus compiled-in
C++ modules. Actual Windows native loading and installed product authenticity
are separate from the portable registration proof.
