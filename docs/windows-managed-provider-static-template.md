# Same-process managed updater provider: static template qualification

This opt-in experiment does not modify project settings, exports, release
workflows, updater logic, native dispatcher storage, or the stock 04 channel.
It uses only official Godot source at commit
[`a13da4feb8d8aefc283c3763d33a2f170a18d541`](https://github.com/godotengine/godot/commit/a13da4feb8d8aefc283c3763d33a2f170a18d541)
(4.7.1-stable). It uses the engine's supported
[`custom_modules` option](https://github.com/godotengine/godot/blob/a13da4feb8d8aefc283c3763d33a2f170a18d541/SConstruct)
and [built-in module pattern](https://github.com/godotengine/godot/tree/a13da4feb8d8aefc283c3763d33a2f170a18d541/modules/noise).
There are no Godot-C++ bindings, CLR, extra DLL, or submodule dependencies.

A Windows x64 export template with the static module keeps the executable a real
Godot PE. Starting the eventual stock 04 replacement directly as
`AuroraFox.exe` does not require a separate launcher PID. The probe only
registers a non-constructible native ClassDB/Engine singleton with
`managed_update_ready() -> bool` always false and
`scan_managed_install() -> Dictionary` always empty. It reads no files,
starts no helper, and grants no activation authority. In particular there is no
`trenvoq_managed_native_v2` feature toggle in this fixture.

## Disposable proof (Windows x64 MSVC developer environment)

Use a fresh non-privileged Windows CI workspace and the already pinned official
4.7.1 editor console wrapper. Run from the application's checkout. Pin Python
3.12 and use the explicit SCons version; do not install global tools or cache
untested binaries. Do not run this against the customer's install.

```powershell
$pin = 'a13da4feb8d8aefc283c3763d33a2f170a18d541'
$src = Join-Path $env:RUNNER_TEMP "tq-godot-$pin"
git init $src
git -C $src fetch --no-tags --depth=1 https://github.com/godotengine/godot.git $pin
git -C $src checkout --detach FETCH_HEAD
python -m venv "$env:RUNNER_TEMP/tq-godot-scons"
$py = "$env:RUNNER_TEMP/tq-godot-scons/Scripts/python.exe"
& $py -m pip install --disable-pip-version-check --no-deps 'SCons==4.9.1'
& $py tests/windows_generation_static_managed_native_smoke.py `
  --godot-source $src --godot-editor $GodotConsole --jobs 2
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
```

On Linux the same runner uses `platform=linuxbsd`; use the official matching
Linux 4.7.1 editor and the standard upstream Linux build dependencies.
The runner validates source commit and lack of submodules, builds a full debug
template with SCons, exports only a synthetic test scene as an embedded PCK,
checks that there is no PCK/DLL/wrapper beside the exported executable, and
starts the actual image directly. Marker contains the OS child PID held by the
runner, pinned engine commit, typed native object, and false capability. A
plain stock template would not register the class and the probe exits nonzero.
Full builds may take much longer than small app smokes: run independently of
short recurring UI CI and bound concurrent jobs to runner resources.

Expected marker:
`TRENVOQ_STATIC_NATIVE_EXE_ONLY_OK linked=true embedded_pck=true same_pid=true no_dll=true ready=false`.

## Promotion boundary

The synthetic same-PID marker is not a stock 04 health receipt. After a debug
template passes, independently build and attest the release-mode template
(`target=template_release` with the same x64 module/compiler/dependencies);
review product resources/export settings, including PE version, and export a
disposable actual bridge with the release template. Run native Windows checks
using the actual stock 04 predecessor, original **signed** manifest/ZIP path,
`AuroraFox.exe` filename, exact same-PID 05 Main health receipt, and rollback.
The stock official engine is not an interchangeable backend for this route.
Do not put the feature into an existing build or advertise provider readiness
until the independently authenticated installed update authority is connected.

## In-process release authenticity boundary (no install authority)

This adds a third typed native method,
`verify_release_signature(raw: PackedByteArray, signature: PackedByteArray) -> bool`.
It validates exact raw bytes (no JSON normalization), bounds the release bytes
to 2 bytes through 8 MiB inclusive and the signature
to exactly 512 bytes, and verifies SHA-256/RSA-PKCS#1 v1.5 using the pinned
[Godot native crypto backend](https://github.com/godotengine/godot/blob/a13da4feb8d8aefc283c3763d33a2f170a18d541/modules/mbedtls/crypto_mbedtls.cpp).
Its only key is the compiled release SPKI. CI compares the actual DER against
both `update/release_public.pub` and the C# staged-inventory anchor; the same
integration run checks its method types, a correctly signed yet unrelated key,
invalid signature length and over-limit input. The foreign-key positive control
is a published synthetic vector in the test fixture, never a compiled product
trust alternative. A real release-signed positive sample is not included here.

The request is synchronous, returns only a boolean, and retains no authority or
state between calls. It does not open or write files, spawn or communicate with
helpers, or access the network. A true result means only authenticity of those
bytes: it is **not** JSON/schema/freshness, staged-file ownership, controlled
launch readiness, durable pointer authority, or permission to activate. Do not
reuse a caller-supplied boolean as proof. The actual C# signed stage boundary
continues to reverify raw bytes independently. No native request-to-stage
handoff is introduced and `managed_update_ready()` remains false.
