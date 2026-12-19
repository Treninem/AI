# Windows transition: direct full installer, then a component update

The first transition from 1.5.0.3 is **direct GitHub download of the full setup**, with the model and approved chat design. The existing 1.5.0.3 update button is intentionally out of scope. The native Windows system frame remains outside the approved TRENVOQ client surface; actual installed visual evidence is still required. Setup-only dispatch is separate from the stable release publisher and skips creating or uploading the redundant portable ZIP.

The next built-in update must download only the signed overlay; the first supported scope is replacement of an existing AuroraFox.exe (embedded PCK) without writes or downloads to the unchanged model, profile, or Inno files. The candidate manifest/installed proof/cached chunks and the bound startup receipt are implemented separately. The Windows component candidate feature stays disabled until application handoff and recovery are integrated. The native library is not an updater entry point and is not launched based on an untrusted file.

## Evidence and limits

- Windows Package CI 50417629096 on e89f966b passed the native scanner, synthetic component staging, and previously integrated disposable replacement/rollback tests.
- Godot 4.8 loopback resumed interrupted downloads across 1–99% and rejected malformed ranges; the feature-guard test assembled a checked component from scoped cached parts and made no legacy download. This was not an installed app update.
- Production signing, publication and native restart of two exact installed builds have not been performed. The new native replacement library has a separate synthetic gate, not evidence that the actual installer/launcher applies a delta.

## Remaining release gate

1. Link the authenticated, bounded native replacement to the built-in button, under a single exclusive lease. Preserve the verified baseline, old binary and journal; classify incomplete states before any write, preserve evidence on uncertainty, and implement safe terminal retirement so subsequent deltas can run.
2. On native isolated Windows, install the full setup, verify GUI and genuine offline model, then offer a signed successor with changed app content. Observe transferred bytes, 0 model bytes, retained model hash and unchanged profile; verify interruption, restart with actual main and saved mode, rollback on failure, and uninstall behavior. Do not equate any synthetic test with this gate.
3. Attach only the verified complete setup for direct GitHub download. No stable endpoint change or user-PC writes are authorized by this draft checkpoint.
