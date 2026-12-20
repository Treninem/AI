// Test-only adapter, linked by external fixture factory.
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
using F=Trenvoq.Tests.ExternalCustodyFixtureChannels;
using J=Trenvoq.Update.Native.WindowsGenerationTrialContainment.ExternalCustodyJobsFixture;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal static async Task ExerciseExternalCustodyFixture(SafeFileHandle pinnedInstall,
                SafeFileHandle pinnedOwner,SafeFileHandle pinnedPeer,SafeFileHandle originalLease,
                SafeFileHandle pinnedHelper,SafeFileHandle idleProfile,byte[][] envelopes,Version targetVersion,
                CancellationToken cancel) {
            if(!OperatingSystem.IsWindows())throw new PlatformNotSupportedException();
            if(envelopes==null||envelopes.Length!=6)throw new IOException("Missing reviewed fixture envelopes");
            // Authenticate copied, bounded structure independently at both ends.
            var e=new byte[6][];
            for(int i=0;i<e.Length;i++){
                var a=envelopes[i];
                if(a==null||a.Length==0||a.Length>(i%2==1?512:i==4?16384:8*1024*1024))
                    throw new IOException("Unexpected fixture input length");
                e[i]=(byte[])a.Clone();
            }
            var prev=Inventory.ReadSignedBridge05(e[0],e[1]);
            var target=Inventory.ReadSignedManagedTransferCatalog(e[2],e[3],targetVersion).Target;
            var helper=Inventory.ReadSignedExternalDispatcherBundle(e[4],e[5],prev,target);
            var held=new List<SafeFileHandle>();
            try {
                var root=Retain(held,pinnedInstall);
                var owner=Retain(held,pinnedOwner);
                var peer=Retain(held,pinnedPeer);
                var lease=Retain(held,originalLease);
                var child=Retain(held,pinnedHelper);
                var profile=Retain(held,idleProfile);
                var ownerId=Inspect(owner,false);
                var childId=Inspect(child,false);
                var privateId=Inspect(profile,true);
                WindowsManagedCacheStorage.RequirePrivateStageParent(profile);
                string scratch=DosPath(profile);
                string ownerPath=DosPath(owner),helperPath=DosPath(child);
                if(ownerId.Path!=PathFor(Inspect(root,true).Path,Inventory.App)||
                        Path.GetFileName(childId.Path)!=Inventory.DispatcherLeaf||
                        ownerId.Volume!=childId.Volume||ownerId.Volume!=privateId.Volume)
                    throw new IOException("Fixture roots or signed image roles differ");
                var ownerRead=KeepAt(held,ownerId.Path,false);
                var helperRead=KeepAt(held,childId.Path,false);
                if(!ownerId.Same(Inspect(ownerRead,false))||!childId.Same(Inspect(helperRead,false)))
                    throw new IOException("Controller file pin differed from authenticated images");
                RequireOnlyUnnamedSourceStream(ownerRead);
                RequireOnlyUnnamedSourceStream(helperRead);
                RequireContent(ownerRead,ownerId,prev);
                RequireContent(helperRead,childId,helper);
                RequirePeVersion(ownerPath,new Version(1,5,0,5));
                using var prep=SiblingPreparation.OpenTrusted(root,owner,peer,e[0],e[1],existingOnly:true);
                using var custody=SiblingPreparation.PreparedLayout.VerifyOriginalReceivedLease(prep,lease);
                string nonce=Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();
                string system=Environment.GetEnvironmentVariable("SystemRoot");
                if(string.IsNullOrEmpty(system)||!Path.IsPathFullyQualified(system))
                    throw new IOException("Missing bounded fixture SystemRoot");
                // Only local routing and scratch temp. No inherited tokens or
                // product app settings. Extended DOS syntax remains pinned.
                if(system.Contains('\0')||scratch.Contains('\0'))throw new IOException("Invalid fixture environment");
                string environment=string.Join("\0",new[]{"SystemRoot="+system,"TEMP="+scratch,"TMP="+scratch,
                    "TQ_EXT_FIXTURE_CONTROLLER="+Environment.ProcessId.ToString(System.Globalization.CultureInfo.InvariantCulture),
                    "TQ_EXT_FIXTURE_NONCE="+nonce})+"\0\0";
                using var control=F.NewServer(nonce,"control");
                using var jobs=J.Create(owner,ownerPath,child,helperPath,lease,environment,environment);
                var grant=new F.Bootstrap(jobs.OwnerPid,jobs.OwnerBirth,
                    jobs.GiveHeldPinsToExactVerifierOnce(root,owner,peer,child),e,targetVersion);
                uint verifierPid=jobs.VerifierPid;
                await jobs.RunBoundedAsync(async stop=>{
                    await control.WaitForConnectionAsync(stop).ConfigureAwait(false);
                    F.RequireExactClient(control,verifierPid);
                    await F.Send(control,grant,stop).ConfigureAwait(false);
                    await F.Expect(control,F.HelloAccepted,stop).ConfigureAwait(false);
                    F.RequireExactClient(control,verifierPid);
                },async stop=>{
                    await control.WriteAsync(new byte[]{F.QueryAfterStop},stop).ConfigureAwait(false);
                    await F.Expect(control,F.OwnerStoppedDenied,stop).ConfigureAwait(false);
                },cancel).ConfigureAwait(false);
                custody.RequireStillHeld();
                if(!privateId.SameDirectoryAnchor(Inspect(profile,true)))
                    throw new IOException("Fixture scratch root changed");
            } finally { Close(held); }
        }
    }
}
