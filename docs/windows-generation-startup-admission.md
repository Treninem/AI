# Windows installed startup admission (first production step)

The Windows export enters an inert scene before instantiating the actual Main
scene. Voice, updater and Core candidate autoloads call the same read-only
startup decision before starting services. The existing Main entry also
detaches service children on a hold, defensively handling a direct Main scene
argument. The Windows-only engine file-log setting prevents early writes to
the product profile for held startups; admitted runtime updater logging is
unchanged.

A normal legacy root with no reserved v2 state still enters the original Main
scene in the same process, with the original user arguments. All v1 receipt
decoding, canonical receipt-path checks, nonce checks and native helper files
remain untouched. Android and Linux keep the original startup scene.

The product does not positively admit a v2 secondary yet. The compiled export
feature trenvoq_generation_secondary always holds, even if a copy is relocated.
Named .tq-generations ancestry or a reserved .tq-generations, active or owner.lease
entry in a legacy root also holds: these markers can only bar startup, never
grant it. The launcher must not create those entries in a deployed root until
the native signed-generation dispatcher can continue or recover the transaction.

The future in-process dispatcher must supply trusted signed inventory, exact
image/ancestor handles, retained installer lease and genuine readiness policy.
An inert diagnostics signal, namespace/filename, printed marker, command-line
receipt or environment variable is not approval. These changes do not enable
the native trial to resume, do not implement a production pointer switch, and
do not by themselves prove the real stock-04 signed handoff.

Run the production debug-export smoke in a disposable Windows job *without*
the previous opt-in fixture overlay. It exercises normal startup, a blocked
root with v2 state, reserved generation path, a relocated secondary, and an
attempted direct Main invocation with a fake v1 receipt. It requires the
official Windows debug console companion and isolated synthetic profiles.
