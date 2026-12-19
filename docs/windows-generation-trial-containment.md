# Windows v2 generation trial containment

This internal native boundary is not called by current releases. The v1
1.5.0.4→1.5.0.5 updater and same-process receipt remain unchanged.

OpenSuspended is for the in-process v2 admission adapter, which must already
have authenticated the signed generation inventory, verified its digests,
protected its ACL/ancestry against substitution, and acquired the exclusive
durable transaction lease. Do not construct these inputs from IPC claims or a
command line. The primitive duplicates and retains the pins, compares the
canonical generation and lease paths and image object identity, and passes the
job as a process-creation attribute. It returns a process that has never been
resumed; it does not expose a primary thread or a resumable execution API.
Failure does not fall back to ordinary CreateProcess, shell launch, or
post-creation job assignment.

This boundary alone is not a sandbox and does not authorize user profile,
model, or network access. The production selector still needs composition with
the actual signed inventory, OS-validated admission and readiness endpoint, a
trial-specific process token/profile policy, durable active-pointer journal,
and real installed v1→v2 acceptance. Never accept an inert-test marker as
product health. Windows documents job membership and last-job-handle closure;
it does not document arbitrary kernel rollback if the controller dies during
the CreateProcessW call itself.

The disposable Windows smoke invokes the actual production primitive on its own
copied system image, still suspended; verifies exact sibling/lease rejections,
pins retained after caller drops the lease, and exact process termination when
the only job handle is closed. It does not launch installed TRENVOQ, commit any
pointer, emulate hard power loss, or validate a production update signature.
