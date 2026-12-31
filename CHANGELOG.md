# AuroraFox Changelog

## V1.6.0.2 - 2026-12-31

- Isolated Windows qualification candidate 1.6.0.2: owner UI and update/mutation fixes. No public release or production update.

## V1.6.0.1 - 2026-12-28

- Unsigned isolated Windows candidate 1.6.0.1: corrective maintenance; not an installation, signed update or public release.

## V1.6.0.0 - 2026-12-24

- Windows 1.6 UI candidate: initial self-reflow of top panel with bounded native fallback, unified caption geometry, settings redesign and transparent profile/folder icons. Model and production release unchanged; unsigned hosted build, not for release.

## V1.5.0.4 - 2026-12-19

- TRENVOQ Windows transition candidate: direct full installer and tested component-update groundwork, not a published release

## V1.5.0.3 - 2026-12-18 (Windows preview candidate)

- Windows preview candidate: TRENVOQ visual and installer icon, Knowledge deduplication, idle resource improvements, resumable downloads and guarded automatic-update hand-off. Not a signed stable release.

## V1.5.0.2 - 2026-10-12

- Fixed the Windows updater install-directory lock and bounded retry (PR #117).
- Preserve local runtime before switching installations; stop safely if disk or copy fails, and reuse identical packaged files (PR #118).
- Owner approved this linked pair in one BUILD; Android versionCode advances to 100010 for signed update continuity.

## V1.5.0.1 — 2026-10-12

- Skip unnecessary Knowledge injection for simple arithmetic requests (PR #113); explicit Knowledge requests retain their source path.
- Require opt-in for all spoken startup greetings and prevent replay on voice reconnect (PR #114); separate microphone admission gate remains from main.
- Windows/Android shipped together with signed update continuity; Android `versionCode` advanced to `100009`.
- Owner authorized publishing first and running installed Windows/Android acceptance afterward (`OWNER_WAIVED_NOT_EXECUTED`); long Core/file-answer latency, broad UI and delta updater remain known unresolved follow-up tasks.

## V1.5.0.0 — 2026-10-08

- Stabilized the bundled local AuroraFox Core and normal offline chat path, with bounded recovery and verified Windows/Android packages.
- Kept genuine production Knowledge external to Git, with verified full import and installed Windows restart/retrieval evidence.
- Hardened File Intelligence, Work, Voice, owner-controlled resource limits and signed update/release checks.
- Advanced Android `versionCode` to `100008` while preserving the pinned signing identity.

## V1.4.1.1 — 2026-09-28

- Added controlled Evolution Engine lifecycle with bounded 3–10 candidate tournaments, session permission controls, evidence gates and existing release authority separation.
- Fixed stalled ordinary Windows chat with a single bounded local Core call and responsive greeting during warmup.
- Fixed windowed VoiceBackend startup without a console, removed synchronous repeated Core request, and clarified runtime status.
- Reduced default context and parallelism for 8 GiB Windows machines; Android `versionCode` is `100007`.


## V1.4.0.0 — 2026-09-23

- Established the permanent signed updater and Android release identities and verified all four private GitHub signing secrets against their committed public fingerprints.
- Promoted the verified packaged AuroraFox Core as the primary local runtime with bounded automatic recovery and non-technical user-facing failure handling.
- Applied the approved AuroraFox owner icon to the project and Windows export identity.
- Preserved the complete offline-first Core, Knowledge, Memory, OCR, Voice, Work and Computer Agent release train with signed Windows and Android packaging gates.
- Kept legacy V1.2/V1.3 clients on the explicit one-time repair path while making V1.4.0.0 the permanent signed automatic-update floor.
- Bumped Android `versionCode` to `100006`.

## V1.3.0.0 — 2026-09-15

- Made AuroraFox Core local-first on Windows and Android. Ollama remains an optional compatibility fallback and is not required for startup or normal local operation.
- Added verified Windows Core Engine bootstrap around llama.cpp with SHA-256 verification, executable smoke testing, authenticated GitHub metadata requests when available and bounded retry handling for API rate limits.
- Added local GGUF model management and failure recovery: broken preferred models can be quarantined with backoff, alternate local models can be selected, and replaced files are automatically reconsidered.
- Expanded Core Knowledge import to arbitrary filenames and many structured/document formats, including JSON/JSONL/NDJSON, text/code/data files and rich documents. Large JSONL/CSV/text sources are streamed and large monolithic JSON uses bounded parsing rather than loading the complete database into memory.
- Added source fingerprinting, aliases, re-import transactions, rollback and duplicate prevention so renamed or changed learning files do not silently duplicate or corrupt Core Knowledge.
- Added local semantic memory with the AuroraFox local-vector backend, no network/Ollama dependency, deterministic retrieval tests and lexical fallback.
- Added Android offline PDF text extraction and final APK dependency packaging, with bounded file/page/text limits and safe handling of image-only PDFs.
- Hardened autonomous Core improvement: narrow mutation allowlists, isolated candidates, deterministic regression tests, comparative quality gates, independent verification and SHA-256 checked promotion bundles.
- Added scoped VPS/API candidate submission boundaries so ordinary chat/API credentials cannot promote Core code and clients never receive release-signing authority.
- Preserved the direct-update compatibility floor from V1.0.0.0, legacy update.json fields, Windows full-ZIP replacement layout and Android package identity `com.aurorafox.ai`.
- Fixed updater trust-key packaging so the pinned public update key is explicitly included in Windows and Android exports once the owner initializes the production trust root.
- Added production release-readiness tooling plus a one-time local signing bootstrap for the persistent Android keystore and RSA update key; private keys remain outside source control.
- Strengthened Windows CI to parse release helpers, build the package and installer, perform silent installation, launch the installed application, uninstall it and publish hashes/artifacts.
- Strengthened Android CI to build, sign a test APK, validate package metadata, install it and launch it on an Android 35 emulator.
- Bumped AuroraFox to `V1.3.0.0` and Android `versionCode` to `100005`.

## V1.2.0.0 — 2026-08-20

- Replaced the single-mutation self-improvement path with an automatic evolutionary tournament that creates 3–10 distinct mutation candidates for the same goal.
- Each mutation is generated with a different strategy, receives its own isolated workspace copy, and must pass Godot 4.7.1 verification before it can enter the competition.
- The tournament requires at least three independently verified survivors; otherwise AuroraFox rejects the evolution cycle and applies nothing.
- Verified candidates are scored by deterministic quality signals plus a zero-temperature comparative judge; the strongest candidate wins, then is tested again from a fresh sandbox immediately before staging.
- The winning mutation is activated automatically through RuntimeExtensionManager without a user confirmation step, with SHA-256 integrity checks and persistent activation metadata.
- Autonomous research now writes sourced findings into shared long-term knowledge instead of only episodic memory/logs.
- AuroraFox now starts its first autonomous learning/evolution cycle shortly after bootstrap instead of waiting for the first long timer interval.
- Default evolution cadence changed to a 5-minute observation cycle, 5-minute research cooldown and 15-minute mutation cooldown; default competition population is five and can adapt up to ten after repeated failures.
- Stable signed releases are checked hourly by default, downloaded automatically and applied automatically after signature and SHA-256 verification. Android opens the platform package installer automatically where Android requires OS-level installation permission.
- Added regression contracts and Godot smoke tests that reject builds where the 3–10 tournament, startup evolution, independent testing, winner retest, automatic activation or automatic update path disappears.
- Fixed Android release-emulator validation so the exact APK contains both production arm64-v8a and CI x86_64 ABIs instead of trying to install an arm64-only package on an x86_64 emulator.
- Bumped AuroraFox to `V1.2.0.0` and Android `versionCode` to `100004`.

## V1.1.1.2 — 2026-08-19

- Re-enabled Android as an actively validated release target instead of leaving only the mobile foundation in the repository.
- Fixed the broken Android APK artifact workflow: `-AllowUnsignedRelease` is now implemented by the build script and the signed export preset is restored after CI export.
- Removed the stale hard-coded `V1.0.0.0` Android artifact name; APK artifacts now derive the canonical four-part AuroraFox version.
- Added Android release-contract checks for package id, versionName/versionCode, SDK levels, arm64, permissions, updater manifest, native plugin and routing invariants.
- Added APK signature, package metadata and SHA-256 validation.
- Added an Android 35 emulator smoke that installs the generated APK, launches `com.aurorafox.ai`, verifies the running process/version and rejects launch-time fatal crashes.
- Fixed Android AI routing so a missing native runtime never falls through to desktop Ollama on `127.0.0.1:11434`.
- Removed misleading first-run text that claimed the whole AuroraFox application was ready merely because a GGUF model finished installing.
- Bumped Android `versionCode` to `100003` for the V1.1.1.2 update path.

## V1.1.1.1 — 2026-08-19

- Fixed Ollama fallback after HTTP 404: a stale/broken chat model is blacklisted for the retry and AuroraFox selects another installed compatible chat model instead of repeating the same failed request.
- Removed the corrupted desktop button/avatar JPG assets from the active theme until the final per-element AuroraFox PNG asset pack is imported.
- Added an opaque, high-contrast settings panel so chat content no longer bleeds through the settings window.
- Added the first persistent AuroraFox Work mode: projects, project instructions, linked files, long-running tasks, visible progress and saved result artifacts, all routed through the existing AgentCore and long-term memory.
- Added Work/Ollama/settings regression smoke tests for Godot 4.7.1.
- Kept Android build disabled for this Windows bugfix cycle while synchronizing Android versionCode/versionName for the next APK.

## V1.1.0.0 — 2026-08-19

- Added external AuroraFox API Gateway for Telegram, VK, websites, applications and OpenAI-compatible clients.
- API conversations, feedback and corrected answers now feed the same long-term MemoryStore and ExperienceStore used by AgentCore.
- Added scoped API keys, conversation isolation, WebSocket, file/model/tool endpoints and durable learning replay when AgentCore is temporarily offline.
- Reused already installed system Ollama models instead of requiring hardcoded `qwen3:8b`.
- Finalized responsive Windows desktop UI with AuroraFox fox artwork, neon code background, textured buttons and non-overlapping startup/menu layout.
- Preserved the existing Android foundation without running Android builds during this release cycle.

## V1.0.0.0 — 2026-08-19

- Major migration to the autonomous evolution architecture.
- Added compatibility-aware autonomous coordinator over existing AgentCore, SelfImprover, RuntimeExtensionManager, File Intelligence, voice and updater.
- Added canonical four-part versioning `V<Major>.<Minor>.<Patch>.<Build>`.
- Added self-audit, release progress tracking, autonomous learning collection and visible evolution status.
- Kept existing sandbox and signed updater as the canonical test/apply mechanisms instead of duplicating them.
