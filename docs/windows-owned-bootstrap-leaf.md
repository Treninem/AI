# Windows owned bootstrap read-only leaf

This review-only leaf is private C++ and is not registered with Godot ClassDB. Running Windows still reports managed_update_ready() == false. No launch, network, file creation, release, or installation operation is present.

## What is actually bound

ParentPins::open_read_only in managed_inventory.cpp accepts only exact signed bytes for a bounded external v2 dispatcher bundle and separately signed target manifest. The same compiled release verifier authenticates both. The strict bundle schema parser rejects unknown and duplicate fields, aliases, out-of-range values and arbitrary helper names. The manifest's exact bytes must hash to the target digest in the bundle. This is not a trusted latest cross-check or complete target catalog parsing; existing C# signed inventory and native source authorization must do those independently before launching a helper or staging.

There are no input paths. The current kernel process name and mapped PE version are checked against the exact default Windows Known Folder install. Its default root and fixed sibling updater parent must already exist, be canonical local NTFS on one volume, and be pinned through the read-only capability. The peer must have a protected current-user/SYSTEM ACL: no other ACE, inheritance from ancestors, or broad rights. The present code deliberately does not create, repair or infer a peer. Paths outside the existing default Inno install, including another drive, fail closed. No check assumes GDScript inventory is authority.

The exact pinned named executable digest is checked against the signed bridge descriptor. Separately, the resource read directly from the running executable must be the fixed type 10/id 21585/US English and match the signed helper size/digest. These are read-only facts; neither a path nor these facts substitute for native exact inherited process identity, predecessor authorization, target freshness, or the eventual launch contract.

## Compile/fixture plan (no new CI)

1. Compile portable strict parser using repository root:
   g++ -std=c++17 -Wall -Wextra -Werror -pedantic -I native/godot_modules/trenvoq_windows_managed_native tests/fixtures/detached_dispatcher_descriptor_smoke.cpp -o descriptor-test
   ./descriptor-test
2. Reuse the repository's existing VS x64 + SCons recipe in .github/workflows/trenvoq-static-managed-native-probe.yml (pinned official Godot 4.7.1, commit a13da4feb8d8aefc283c3763d33a2f170a18d541). This build compiles managed_inventory.cpp, including the new Windows leaf, even though no runtime factory is exposed. Verify expected existing static provider false-ready and same-PID v1 receipt markers. The pinned Windows platform SCons link list already includes shell32, ole32, and advapi32 for the direct Known Folder and ACL APIs. No new dependency is required.
3. For an isolated **future runtime fixture**, use a throwaway static template compiled with separate fixture-only ephemeral public trust. The exact final disposable EXE must be stamped as 05 and include the actual pinned test helper payload in resource 10/21585/0x0409 before embedding PCK. Compute its SHA only after embedding, create detached signed target and bundle with the matching fixture signer, and place the candidate only in a dedicated Windows runner test account's native Known Folder layout plus explicitly protected pre-existing peer. Never provision the real product profile, stable slot, or production verification key for this test. Call the factory from a native fixture entry compiled only in this throwaway template; never wire test inputs into the shipping singleton. Assert positive pins remain alive, and drop/reject under wrong signer, absent/malformed bundle, wrong target bytes, wrong resource language/content, arbitrary executable path/case alias, foreign/weak peer DACL, reparse and different volume. No helper process should start in any case. Step 3 requires a dedicated disposable Windows runner and protected test inputs; not executed here.

Do not package these code changes for a release until the real Windows compile/native proof and independent signed start/recovery checks pass.
