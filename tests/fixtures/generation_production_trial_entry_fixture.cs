using System;
using System.IO;
using Trenvoq.Update.Native;
using Identity = TrenvoqGenerationImageFixtureNative;

public static class TrenvoqProductionTrialEntryFixture {
    public static void Check(string root, string source) {
        var old = Path.Combine(root, ".tq-generations", "generation-0000000000000005");
        var target = Path.Combine(root, ".tq-generations", "generation-0000000000000009");
        Directory.CreateDirectory(old); Directory.CreateDirectory(target);
        var intended = Path.Combine(target, "AuroraFox.exe");
        var sibling = Path.Combine(old, "AuroraFox.exe");
        var leasePath = Path.Combine(root,"owner.lease");
        var otherLeasePath = Path.Combine(root,"not-the-update.lease");
        using (var controller = Identity.Open(source, false, true, true)) {
            File.Copy(source, intended); File.Copy(source, sibling);
            using (var targetDir = Identity.Open(target, true, false))
            using (var image = Identity.Open(intended, false, true))
            using (var otherImage = Identity.Open(sibling, false, true))
            using (var unrelated = new FileStream(otherLeasePath,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None))
            using (var lease = new FileStream(leasePath,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)) {
                if (controller.Hash != image.Hash || image.Hash != otherImage.Hash || image.FileId == otherImage.FileId)
                    throw new IOException("Invalid test artifact scope");
                ExpectDenied(delegate {
                    using (var bad = WindowsGenerationTrialContainment.OpenSuspended(sibling,image.Handle,targetDir.Handle,lease.SafeFileHandle)) {}
                }, "Process image did not match held canonical artifact");
                ExpectDenied(delegate {
                    using (var bad = WindowsGenerationTrialContainment.OpenSuspended(intended,image.Handle,targetDir.Handle,unrelated.SafeFileHandle)) {}
                }, "Image, generation directory and lease do not share the canonical install root");
                using (var route = new WindowsGenerationInertPreflight())
                using (var routed = WindowsGenerationTrialContainment.OpenInertPreflightSuspended(
                        intended, image.Handle, targetDir.Handle, lease.SafeFileHandle, route))
                using (var waitRouted = routed.DuplicateWaitHandle()) {
                    try {
                        route.Observe(new Version(1,5,0,5), 250);
                        throw new IOException("Suspended generation unexpectedly produced preflight readiness");
                    } catch (TimeoutException) { }
                    if (WindowsGenerationTrialContainment.WaitForExit(waitRouted,0))
                        throw new IOException("Routed fixture exited before controlled stop");
                    route.Dispose();
                    if (!WindowsGenerationTrialContainment.WaitForExit(waitRouted,5000))
                        throw new IOException("Routed fixture survived route closure");
                }
                using (var trial = WindowsGenerationTrialContainment.OpenSuspended(
                        intended, image.Handle, targetDir.Handle, lease.SafeFileHandle))
                using (var observer = trial.DuplicateWaitHandle()) {
                    if (trial.ProcessId == 0 || trial.CreationFileTime <= 0 ||
                            !trial.CanonicalImage.EndsWith(@"generation-0000000000000009\AuroraFox.exe", StringComparison.Ordinal) ||
                            WindowsGenerationTrialContainment.WaitForExit(observer,0))
                        throw new IOException("Native trial identity or liveness missing");
                    lease.Dispose(); // The production boundary must hold its duplicate.
                    bool denied = false;
                    try { using (var rival = new FileStream(leasePath,FileMode.Open,FileAccess.ReadWrite,FileShare.None)) {} }
                    catch (IOException) { denied = true; }
                    if (!denied) throw new IOException("Trial did not retain the exclusive lease");
                    // Production owns one anonymous job handle. The observer has
                    // only SYNCHRONIZE to the already pinned child, not that job.
                    trial.Dispose();
                    if (!WindowsGenerationTrialContainment.WaitForExit(observer,5000))
                        throw new IOException("Exact suspended child survived dedicated job shutdown");
                    using (var next = new FileStream(leasePath,FileMode.Open,FileAccess.ReadWrite,FileShare.None)) {}
                }
            }
        }
    }

    private static void ExpectDenied(Action action,string expected) {
        try { action(); }
        catch (IOException e) { if (e.Message == expected) return; throw; }
        throw new IOException("Expected exact containment denial: " + expected);
    }
}
