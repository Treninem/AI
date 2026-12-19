# Optional combined Windows bridge + diagnostic RCDATA fixture

The one-shot pilot push with the exact reviewed commit message
`Prove static bridge RCDATA once` opts in, after the default real-source
05 receipt baseline has completed. Other normal pushes do not build,
retain, or inject the diagnostic helper. The job checks out the exact
triggering commit.
The opt-in run uses a separate concurrency group and therefore does not
cancel a default long template job. The opt-in job builds the long static
Godot template **once**, not in a second companion job.

The opt-in step installs pinned .NET SDK 10.0.405, restores/publishes the
supported self-contained Windows x64 diagnostic using runtime request
10.0.16, and requires exact patched NativeAOT ILCompiler pack 10.0.16 from
the actual restore receipt. Existing warning/audit policy is unchanged.
The resulting executable is the exact read/no-write/no-delete pinned image
run directly through the existing foreign signature and malformed, oversize,
trailing and truncated binary frame negative controls. Only after those
and portable isolated grammar controls pass is an identical single EXE
copied into a new same-job RUNNER_TEMP custody folder. The JSON names the
exact checkout SHA, toolchain pins, fixed executable name and SHA-256. It
does not claim owner provisioning/activation or production signing. This
opt-in test mode does not repeat external provisioning/round-trip tests;
their default explicit NativeAOT job remains unchanged.

The next step checks the custody folder is a regular direct child of the
same runner scratch, rechecks JSON and digest/commit, and passes the exact
path/hash into the optional static template/RCDATA proof. The helper is
never invoked from the final bridge. A SHA match and the existing actual
1.5.0.5 same-PID runtime receipt + typed native denial + no external
network for the disposable candidate are all required. The exact RCDATA
type/id/lang, same helper hash and native FileVersion must additionally
survive PCK packaging. The original signed inventory/package, stock04 apply
and activation are not part of this test.

This requires the first real product bridge patch, the optional RCDATA
writer companion, and the production resource-reader backend on the
same checkout. No cross-run artifact, publication, upload, signer or
credential is involved. Optional custody is removed after the job; the
tested source stays in temporary storage only until the run ends.

Only the disposable export opts out of Godot's later `application/modify_resources`
pass, which replaces the complete resource table; the scratch template already
has the fixed PE version and RCDATA. The production preset is unchanged. Before
production packaging, apply approved branding/version ahead of RCDATA insertion
and verify both in the final single EXE.
