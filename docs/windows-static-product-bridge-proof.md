# Actual-source 1.5.0.5 static bridge proof (disposable Windows Actions)

The isolated static workflow first builds Godot 4.7.1 at
a13da4feb8d8aefc283c3763d33a2f170a18d541 and exercises the minimal
embedded-PCK image, then passes that exact SHA-256-pinned direct debug
template to the existing packaging/legacy receipt proof. No second
engine build, sidecar DLL or wrapper. The scratch export archives the actual
product HEAD with only test observers and resource inclusion/fixture-template
selection added to a scratch copy. It still runs the original Windows
production Boot, Main, and legacy receipt code with no shipped provider
feature. The managed provider remains false/empty.

The runtime case launches the exact single AuroraFox.exe directly and checks
two independent signals from the same Windows PID:

* Existing candidate-side 05 receipt file for the synthetic stock04-shaped
  prepared row, nonce and chosen exe digest.
* A diagnostic observer that verifies scriptless ClassDB/Engine singleton
  registration and typed calls, including a rejecting verification probe.
  It cannot make the app ready or write a legacy receipt.

AppData and LocalAppData are disposable, update auto-check and promotion
remote paths are off, and the candidate gets an exact-path outbound block in
Windows Firewall, where all profiles must be enabled. Failure to establish the
block is a prelaunch failure; no global firewall policy is changed. The rule
is removed in teardown. This is separate from network access needed by CI to
fetch pinned build tools. No user profile, configured secret, model download,
stable asset, or signed release is used.

Expected markers: TRENVOQ_STATIC_NATIVE_EXE_ONLY_OK,
TRENVOQ_STATIC_PRODUCT_PROVIDER_OK, and TRENVOQ_STATIC_PRODUCT_BRIDGE_OK.
The synthetic predecessor row verifies the real 05 writer, not a real stock04
signed apply or rollback, and the built app is never a ship artifact. Godot
4.7.1 debug template and app project version 1.5.0.5 are separate facts;
native PE version stamping and fixed helper RCDATA packaging have separate
verification. Do not equate typed methods or in-process registration with
enabled managed updates.

## Optional fixed-resource exercise (diagnostic image only)

After an independently built/checked Windows NativeAOT diagnostic PE is
available on the same disposable runner, pass it to the static runner as
\`--native-helper <TrenvoqManagedDispatcher.exe> --native-helper-sha256 <pinned digest>\`
together with \`--product-bridge-proof\`. The current long workflow does not
download or build the helper merely for the default static proof. If the
template was already retained in the same disposable run, the existing
PowerShell bridge test accepts \`-StaticTemplate\` and
\`-StaticTemplateSha256\`, together with \`-NativeHelperExe\` and
\`-NativeHelperSha256\` for the extra case.

The test holds a read-only/no-write/no-delete image pin, checks the exact
bounded x64 diagnostic helper bytes and hash, then embeds only into the
already verified *scratch copy* of the static template. RCDATA type 10,
ID 21585 and language 0x0409 match the native production provisioning parser.
Before the export, this fixture copy also receives fixed PE file/product
version 1.5.0.5. After Godot appends the PCK, the production resource-reader
logic (compiled into a separate test tool) must find precisely those
resource bytes, and native FileVersion must still be 1.5.0.5. The same
stock04-shaped same-process receipt and typed provider-denial tests still run.
Expected extra marker: TRENVOQ_STATIC_PRODUCT_RCDATA_OK. The actual diagnostic
PE is never launched or extracted from the candidate. A preserved resource
is not itself a signed bundle, packaging approval or installer acceptance.

This optional case requires the owned provisioning backend source to be
available in the checked-out revision. The test tools do not sign, publish,
or attempt a real stock04 apply, do not use a private release key, and do
not leave a shipping artifact.
