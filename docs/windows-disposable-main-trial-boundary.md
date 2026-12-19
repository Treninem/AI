# Disposable second-trial Main boundary, not enabled in the product

The files under tests/fixtures are inert text. There is no new product
feature, project/autoload registration or startup source change.
Hash-check both base startup files, then apply the zero-context fixture overlay with git apply --unidiff-zero **only to a disposable Windows export copy**,
copy fixture_main_admission.gd.txt to test_only/fixture_main_admission.gd,
and bake that run's ephemeral RSA public key into the marker. The private
key stays in the test controller's memory, not in the PE, PCK, environment,
CLI, journal or repo. Both Windows secondary and fixture features are needed.
Never use a customer profile or a shipping export.

Exact 4598ad50 overlay bases, SHA-256:
- startup/windows_generation_boot.gd: 5465f5c4945a41f024b57e8b4abf790eb191531a74f159843fdf7622f372c924
- startup/windows_generation_startup_admission.gd: 6483a61f652a21ba253c0e81d24ecef40be23130c5d1d349b62d01196df22654


The Boot boundary will enter the real main.tscn after a verified one-shot
proof. A CLI argument selects only a loopback port and cannot grant anything.
The child generates a new 256-bit challenge, measures its own direct PID,
version, Windows PE digest and normalized disposable profile path digest,
and sends a bounded challenge line. A signature authorizes only the exact
claim including the random challenge, PID, image, version and profile.
No signature or failed signature leaves Boot held, with no route fallback.
The actual Main-ready answer is emitted only after real scene change,
current_scene verification, ready and a process frame, on the same connection.
This is scene health in a disposable profile, not an installed version switch.

## Exact controller integration that remains

Use a Windows runner process with the imported PostInertOwnership fence
and existing retained Job+child image handle rather than a standalone
signing socket. The existing WindowsGenerationInertPreflight native
GetExtendedTcpTable identity check is the authority for accepting only a
server connection owned by this exact retained PID and birth/file identity.
Reuse/generalize that accepted-peer check, **not** the INERT ready response.
Use a dedicated local listener and new second-trial Job/protocol, with no
virtualized or command-line bypass. The controller must independently
measure the intended restricted scratch AppData and candidate exe hash,
check live process and expected identity just before signing, and only
then sign this once:

    TQFM_GRANT_V1|<pid>|<version>|<image_sha256>|<profile_sha256>|<challenge>

Send the raw 512-byte signature as standard base64 in
TQFM_SIGNED_V1|<base64> plus one LF. Exact profile input is the full Windows
Godot user:// result with slashes normalized to '/', retaining its trailing
slash. The parent must derive the expected profile independently from the
protected scratch and actual product app name. Bind the reply
TQFM_MAIN_READY_V1|<pid>|<sha256_of_exact_grant_claim> to the same live peer,
without accepting stdout, ciphertext, mutable files or the challenge
request as proof. Retain the native ownership fence through readback,
then stop the owned fixture child. Negative cases for same-launch
untrusted peer, no answer, replay and wrong image/profile are required
before a disposable Main-ready run can be claimed. Containment and
external network/profile isolation are controller obligations.

The native controller-side signing/containment attachment and Windows
round trip are **not implemented in this patch**. Do not start a system
or customer executable to stand in for them. Do not promote, write an
active pointer, or treat a signed fixture grant as a product capability.

Portable verification takes an empty disposable Godot project: copy the
gate text to test_only/fixture_main_admission.gd and the smoke text to
smoke.gd; start pinned Godot headless with scratch HOME/AppData. It verifies
a valid simulated signature and independently rejects missing or foreign
signature, wrong PID/image/profile, replayed challenge, and lack of
Windows gate. It cannot verify the real Windows second trial or Main.
