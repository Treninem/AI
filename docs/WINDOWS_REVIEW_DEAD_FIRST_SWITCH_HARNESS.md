# Disposable Windows: stopped before first selector switch

No installer or release is produced. Run only inside the existing manually reviewed one-shot Windows integration workflow, using its same-job helper, pinned template/editors, fake fixture signer and disposable OS account.

In the existing controller entry use the same fixed flags `-SameKeyOwnedResumeFixture -OwnedStageReviewFixture -OwnedMainRollbackReviewFixture`. It builds the owner and candidate once, signs two independently nonce-bound tickets before either launch, and runs two sequential fresh installed/peer scopes.

1. `dead_first`: actual signed staged candidate reaches MAIN_READY under the same one-PID Job and WFP rules; terminate only that exact process before requesting the first pointer write. The helper independently verifies the retained process has stopped and refuses the exact first switch using its normal live-candidate gate. Require TQNX, unchanged previous pointer bytes / NTFS identity and no temporary record.
2. `commit_rollback`: recreate fixed install/peer with a different native namespace, reuse verified PE bytes, and run busy denial plus actual commit and rollback through the existing TQMC/TQMB/TQMP/TQMD messages.

Do not count fake receipts, bare executable launch, offline protocol tests or this private pointer as installed production behavior.

The historical Golden04 path instead uses .github/workflows/trenvoq-static-managed-native-probe.yml (its exact setup archive/installer/stock helper pins), tests/windows_generation_static_managed_native_smoke.py, tests/windows_generation_embedded_dispatcher_spike.ps1 and tests/windows_installed_component_handoff_smoke.ps1. Historical run 50486394578 proves installed stock helpers and same-PID receipt/restoration for that version's exact bytes only. A future release needs a newly pinned candidate artifact; this draft signs no production payload and says nothing about a live feed or installer Authenticode.
