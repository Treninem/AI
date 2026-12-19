# Windows generation transition: preserve the bootable predecessor
Scope: design only. No commit, launcher or startup grant is enabled here.

## Blocker reproduced by the installed-startup smoke

The Windows export's startup guard rejects any install-root entry named
`.tq-generations`, `owner.lease` or `active`, and all secondary exports.
It does not parse pending or active contents. The existing first-bridge
cache-to-stage method requires the first two names in the previous install
root. Interruption after creating either can therefore leave the previous
executable byte-identical but unable to restart (exit 78). Do not invoke that
method in a live install. The regression uses actual exports and verifies
these cases independently, with no profile files in either held case. It
also demonstrates that equivalent residue outside the legacy executable's
root does not disturb an otherwise unchanged legacy launch.

`RunInertJournaled` authorizes only an owned signed child with a process
identity and fresh local handshake, then requires production HOLD exit 78
and no profile writes. `prepared` and `inert-observed` can only recover into
a freshly authorized inert run. This is not product readiness, a committed
record, or authority to run Main.

## Required native contract, phased

1. **Prepare outside the bootable root.** Keep the legacy root byte-for-byte
   unchanged, including its names. A trusted native owner opens/validates
   fixed local NTFS handles for a private sibling workspace, its exclusive
   owner lease, and exact legacy predecessor image. Keep the workspace,
   staging, pending, and cache outside the legacy executable's parent.
   Choose the supported location in installer/bootstrap configuration
   verified by the native owner, not argv, env, GDScript path tests or mutable
   file contents. A scanner/stager needs a distinct sibling-workspace
   capability, not a bypass around its current in-root checks. Prepared
   residue is not authority. If preparation stops, the legacy root still boots.
2. **Trial only under a distinct native capability.** After signed payload
   verification and optionally the current inert HOLD proof, a trusted
   launcher proves fresh exact target, previous state, signed generation
   inventory, private state and pinned handles. Launch an owned candidate
   with a single-use native handoff bound to exact process/image/creation
   time, generation, manifest and startup phase; a nonce/readiness file
   alone does not grant Main. Only this separate, production-audited path
   could enter actual Main in an isolated trial profile. Legacy and inert
   launch gates are unchanged. Trial health must be emitted after real
   Main initialization through the native-backed startup path, not by a
   suspended process or inert Boot. Measure continuity, required runtime
   services and process survival. Failure kills only the owned child,
   leaves predecessor selected, and does not migrate/write user data.
3. **Commit one whole generation, not files.** Only actual trial health and
   the same still-held predecessor binding can authorize a native commit.
   Write a bounded new selector record in the protected workspace, durably
   flush, and atomically replace the single selector on the same NTFS
   volume. Validate old and new exact identities and the pending binding
   under the exclusive lease, retaining both immutable generations.
   Candidate code/paths, manifests, scratch logs and inert receipts cannot
   choose a pointer. The trusted launcher must validate selector authority
   and signed inventory as part of normal boot. Prove behavior on power
   loss and real restart; do not assume replacement guarantees durability.
4. **Recover without weakening startup.** No commit or ambiguous record
   leaves previous working installation selected. A confirmed rollback is
   an atomic native move back to the separately verified previous binding;
   never replace model/profile or delete previous binaries while recovery
   can reference them. Fail closed on ambiguous or unverified state rather
   than letting GDScript infer an executable. A signed installer/bootstrap
   must actually install the native launcher for every normal entrypoint
   before a selector can affect launch; existing stock legacy shortcuts and
   exe do not read a new pointer. Do not promise this from an inert test.

## Windows release gates (not passed by an inert marker)

Use genuine isolated Windows exports and install-shaped root. From known
legacy version prove restart after preparation, full download, stage
interruption, inert timeout and simulated crash (including abrupt owner
death). Prove wrong identity, signed-but-stale offer, direct Main overrides
and replay all fail closed. For an authorized trial, hold source snapshot
and require actual Main health with isolated profile; prove failed health
leaves predecessor intact. Test commit edge before/after durable selector
replacement, next startup using selected whole generation, verified rollback
to previous, and zero unexpected model/profile writes. Neither this design
nor the current test enables a live updater grant.
