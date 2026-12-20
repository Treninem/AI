// Same source built as two different, independently pinned disposable apphosts.
// This source is never linked into product releases or installed.
using System;
using System.Globalization;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
using F=Trenvoq.Tests.ExternalCustodyFixtureChannels;
using V=Trenvoq.Update.Native.WindowsGenerationStagedAdmission.ExternalOwnerCustodyFixture;

namespace Trenvoq.Tests {
    internal static class ExternalCustodyApphost {
        internal static async Task<int> Main(string[] args) {
            if(!OperatingSystem.IsWindows()||args.Length!=0)return 21;
            try {
                string nonce=Environment.GetEnvironmentVariable("TQ_EXT_FIXTURE_NONCE");
                if(!uint.TryParse(Environment.GetEnvironmentVariable("TQ_EXT_FIXTURE_CONTROLLER"),
                        NumberStyles.None,CultureInfo.InvariantCulture,out uint controller)||controller==0)return 22;
                using var lifetime=new CancellationTokenSource(TimeSpan.FromSeconds(20));
                var stop=lifetime.Token;
                string leaf=Path.GetFileName(Environment.ProcessPath);
                if(leaf=="AuroraFox.exe"){
                    using var owner=F.NewClient(nonce,"owner");
                    await owner.ConnectAsync(stop).ConfigureAwait(false);
                    // The owner sends no claimed identity and awaits the
                    // controller's exact Job stop. Peer PID is read by verifier.
                    byte[] ignored=new byte[1];
                    await owner.ReadAsync(ignored,stop).ConfigureAwait(false);
                    return 23; // unexpected closure before controller stop
                }
                if(leaf!="TrenvoqManagedDispatcher.exe") return 24;
                using var verify=F.NewServer(nonce,"owner");
                using var control=F.NewClient(nonce,"control");
                await control.ConnectAsync(stop).ConfigureAwait(false);
                F.RequireExactServer(control,controller); // routing hint only
                var grant=await F.Receive(control,stop).ConfigureAwait(false);
                var pins=new SafeFileHandle[5];
                try {
                    // SafeFileHandles are the originals already duplicated
                    // into our exact process by the independent fixture driver.
                    // Numeric values alone cannot pass retained OS and signatures.
                    for(int i=0;i<5;i++)pins[i]=new SafeFileHandle((IntPtr)checked((long)grant.Pins[i]),true);
                    await verify.WaitForConnectionAsync(stop).ConfigureAwait(false);
                    var e=grant.Envelopes;
                    using var custody=V.ExercisePositiveAndIdentityNegatives(verify.SafePipeHandle,
                        grant.Owner,grant.Born,pins[0],pins[1],pins[2],pins[3],pins[4],
                        e[0],e[1],e[2],e[3],grant.Target,e[4],e[5]);
                    await control.WriteAsync(new byte[]{F.HelloAccepted},stop).ConfigureAwait(false);
                    await F.Expect(control,F.QueryAfterStop,stop).ConfigureAwait(false);
                    custody.AssertStoppedOwnerDenied();
                    await control.WriteAsync(new byte[]{F.OwnerStoppedDenied},stop).ConfigureAwait(false);
                    return 0;
                } finally { foreach(var p in pins) p?.Dispose(); }
            } catch(OperationCanceledException) { return 25; }
            catch(Exception) { return 26; } // bounded fixture-only status, no private paths
        }
    }
}
