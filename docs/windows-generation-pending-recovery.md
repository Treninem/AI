# Native first-bridge pending recovery

The native signed and handle-bound staged admission can now persist intent
before running an inert trial. It writes one bounded pending.v2 record inside
the private generation store. It never writes, selects, replaces or clears an
active pointer. If active already exists or becomes unexpectedly present, this
first-bridge operation stops without interpreting its contents.

A checkpoint identifies the current install, exact .05 root image, staged
directory and three signed file identities, signed envelope digest/commit and
target version, and a fresh random attempt id. Native code stably verifies
those objects and reuses the already-owned exclusive update lease. A local
digest binds identity; it does not authenticate a writable phase flag.

The writer compares the prior canonical record and file id only under that
owned lease, writes a new scratch file in the same directory, flushes it,
then uses MoveFileExW write-through with no cross-volume copy fallback. First
creation will not overwrite a racing file. Replacement serializes trusted
participants through their common lease. A stale scratch file is never read
as a candidate or promoted.

Recovery is explicitly non-authoritative:
- no record: no pending intent;
- exact intact record, opened with a fresh genuine signed admission: require a
  **fresh** inert run, whether its phase is prepared or inert-observed;
- corruption, mismatching pins, reparse/read failure, or any active pointer:
  hold; do not promote, repair, roll back, or delete local files.

Only the observed actual inert run may write an inert-observed diagnostic
phase in normal code. A foreign file with the same phase cannot grant product
readiness, selector privilege or pointer mutation. A trusted future authority
must independently reverify authentic signed envelopes to reopen the stage;
this journal stores their hash and never recovers authorization from text.
It is not a substitute for slot commit authorization, crash-safe product
readiness, or committed predecessor rollback.

Native smoke: run the existing signed-admission test with -Native on a
disposable Windows runner. It checks same-directory NTFS write-through intent
and replacement, a fresh re-admission, corrupt/phase mutation, orphan temp
nonselection, existing active pointer unchanged, and silent run leaving
prepared intent. Add -ActualInert and the Godot console path to exercise the
real inert observation checkpoint. These are check-point/handle recovery
tests, not an assurance of arbitrary physical power-loss durability or
hostile same-user writes outside the protected installer ACL.
