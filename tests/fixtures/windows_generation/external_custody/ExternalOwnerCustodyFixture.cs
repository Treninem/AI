// Linked only into a separately built disposable Windows fixture, not the product.
using System;
using System.Collections.Generic;
using System.IO;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed class ExternalOwnerCustodyFixture : IDisposable {
            readonly AuthenticatedLiveOwnerPipe owner;
            readonly SiblingPreparation.PreparedLayout.ReceivedOwnerLease custody;
            readonly List<SafeFileHandle> imagePins;
            private ExternalOwnerCustodyFixture(AuthenticatedLiveOwnerPipe owner,
                    SiblingPreparation.PreparedLayout.ReceivedOwnerLease custody,List<SafeFileHandle> imagePins) {
                this.owner=owner;this.custody=custody;this.imagePins=imagePins;
            }

            // The disposable harness must hand over its actual connected server
            // and independently held install/image/peer/original lease objects.
            // No CLI, raw remote IDs, path locators, local signing or grants.
            internal static ExternalOwnerCustodyFixture ExercisePositiveAndIdentityNegatives(
                    SafePipeHandle server,uint pid,ulong birth,SafeFileHandle install,SafeFileHandle installedImage,
                    SafeFileHandle externalPeer,SafeFileHandle inheritedLease,SafeFileHandle nativeHeldHelper,
                    byte[] bridge,byte[] bridgeSig,byte[] next,byte[] nextSig,Version nextVersion,
                    byte[] helper,byte[] helperSig) {
                if(!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
                var prior=Inventory.ReadSignedBridge05(bridge,bridgeSig);
                var target=Inventory.ReadSignedManagedTransferCatalog(next,nextSig,nextVersion).Target;
                // v2 validates exact diagnostic/helper bytes for this proof only.
                // This intentionally grants no retained-cache protocol capability.
                var expected=Inventory.ReadSignedExternalDispatcherBundle(helper,helperSig,prior,target);
                var pins=new List<SafeFileHandle>();
                AuthenticatedLiveOwnerPipe owner=null;
                SiblingPreparation.PreparedLayout.ReceivedOwnerLease lease=null;
                try {
                    var held=Retain(pins,nativeHeldHelper);
                    var id=Inspect(held,false);
                    var shell=Environment.ProcessPath??throw new IOException("Fixture has no own process image");
                    if(!shell.StartsWith(@"\\?\",StringComparison.Ordinal)) shell=@"\\?\"+shell;
                    if(Path.GetFileName(id.Path)!=Inventory.DispatcherLeaf||DosPath(held)!=shell)
                        throw new IOException("Fixture process is not the exact pinned signed helper image");
                    var actual=KeepAt(pins,id.Path,false);
                    if(!id.Same(Inspect(actual,false)))
                        throw new IOException("Fixture helper image changed");
                    RequireOnlyUnnamedSourceStream(actual);
                    RequireContent(actual,id,expected);
                    using var parent=SiblingPreparation.OpenTrusted(install,installedImage,externalPeer,
                        bridge,bridgeSig,existingOnly:true);
                    lease=SiblingPreparation.PreparedLayout.VerifyOriginalReceivedLease(parent,inheritedLease);
                    owner=AuthenticatedLiveOwnerPipe.Verify(server,pid,birth,install,installedImage,prior);
                    owner.RequireAlive(); lease.RequireStillHeld();

                    // Wrong/stale inputs use the same real verified connected pipe.
                    // Exactly one suspect field changes; verify real identity again
                    // after the failures to rule out a disconnected positive peer.
                    MustReject(()=>AuthenticatedLiveOwnerPipe.Verify(server,pid==1?2u:1u,birth,install,installedImage,prior));
                    MustReject(()=>AuthenticatedLiveOwnerPipe.Verify(server,pid,birth==1?2ul:1ul,install,installedImage,prior));
                    owner.RequireAlive(); lease.RequireStillHeld();
                    var result=new ExternalOwnerCustodyFixture(owner,lease,pins);
                    owner=null;lease=null;pins=null;
                    return result;
                } finally {
                    try { owner?.Dispose(); } finally {
                        try { lease?.Dispose(); } finally { if(pins!=null) Close(pins); }
                    }
                }
            }

            private static void MustReject(Func<AuthenticatedLiveOwnerPipe> attempt) {
                try { using var unexpected=attempt(); }
                catch(IOException) { return; }
                throw new IOException("Fixture accepted a wrong or stale live owner identity");
            }

            // External driver stops only its retained test owner (or waits for
            // orderly exit). This verifier must be in the driver's separate
            // test Job so it remains alive to observe actual owner departure.
            internal void AssertStoppedOwnerDenied() {
                try { owner.RequireAlive(); }
                catch(IOException) { custody.RequireStillHeld(); return; }
                throw new IOException("Fixture still sees a live authenticated owner after expected stop");
            }

            public void Dispose() {
                try { owner.Dispose(); } finally { try { custody.Dispose(); } finally { Close(imagePins); } }
            }
        }
    }
}
