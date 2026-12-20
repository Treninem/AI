using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
        // One authenticated transport -> same held lease -> exact PreparedLayout.
        // This review route stops at stage-owner allocation. It does not start,
        // activate, publish, or commit a generation. Existing callers stay off.
        internal sealed class ReviewRetainedStage : IDisposable {
            readonly ReviewOwnerPipePeer owner;
            readonly SiblingPreparation.PreparedLayout stage;
            readonly bool canonical;
            internal ReviewRetainedStage(ReviewOwnerPipePeer owner,SiblingPreparation.PreparedLayout stage,bool canonical) {
                this.owner=owner;this.stage=stage;this.canonical=canonical;
            }
            internal byte[] MaterializeCanonical(byte[] raw,byte[] signature,ReadOnlySpan<byte> nonce,
                    ReadReviewPart readPart,System.Threading.CancellationToken stop) {
                if(!canonical) throw new IOException("Quarantine reservations cannot materialize");
                owner.RequireAlive();
                return stage.MaterializeAuthenticatedCanonicalReview(owner,raw,signature,nonce,readPart,stop);
            }
            internal SiblingPreparation.PreparedLayout.ReviewOwnedPointerTrial OpenPrivatePointer(byte[] nativeNonce) {
                if(!canonical)throw new IOException("Quarantine reservation cannot make a fixture pointer");
                return stage.OpenReviewPrivatePointer(owner,nativeNonce);
            }
            // No raw PreparedLayout or active-pointer capability escapes.
            internal void CheckLiveOwnerForNextPhase() => owner.RequireAlive();
            public void Dispose() {
                try { if(!canonical) stage.ReapOwnedEmptyReviewSlot(); }
                finally {
                    try { stage.Dispose(); }
                    finally { owner.Dispose(); }
                }
            }
        }

        internal static ReviewRetainedStage AcceptReviewOwnerLeaseForStage(
                SafePipeHandle privateServer,ReadOnlySpan<byte> wire,SafeFileHandle install,SafeFileHandle image,
                SafeFileHandle peer,SafeFileHandle originalLease,byte[] bridge,byte[] bridgeSig,
                byte[] target,byte[] targetSig,Version checkedLatest,bool canonicalMaterialization=false) {
            var transport=ReviewOwnerPipePeer.Verify(privateServer,wire,install,image,peer,originalLease,
                bridge,bridgeSig,target,targetSig,checkedLatest);
            SiblingPreparation.PreparedLayout prepared=null;
            try {
                using var parent=SiblingPreparation.OpenTrusted(install,image,peer,bridge,bridgeSig,existingOnly:true);
                using var held=SiblingPreparation.PreparedLayout.VerifyOriginalReceivedLease(parent,originalLease);
                var expected=Inventory.ReadSignedManagedTransferCatalog(target,targetSig,checkedLatest).Target.ManifestSha256;
                var origin=SiblingPreparation.PreparedLayout.ReceivedOwnerLease.ReviewOrigin.ObserveNativePeerForReview(
                    parent,held,transport,expected);
                prepared=SiblingPreparation.PreparedLayout.OpenFromReceivedOriginalForReview(
                    parent,target,targetSig,checkedLatest,origin,canonicalMaterialization);
                transport.RequireAlive();
                var result=new ReviewRetainedStage(transport,prepared,canonicalMaterialization);
                prepared=null; transport=null;
                return result;
            } finally {
                try {
                    if(prepared!=null) {
                        try { if(!canonicalMaterialization) prepared.ReapOwnedEmptyReviewSlot(); }
                        finally { prepared.Dispose(); }
                    }
                } finally { transport?.Dispose(); }
            }
        }

        // One instance per helper-created server, bounded by the parent's
        // existing hard Job deadline. Timeout/EOF never yields a stage owner.
        internal sealed class ReviewLeaseIngress {
            readonly SafePipeHandle ownedServer;
            int once;
            internal ReviewLeaseIngress(SafePipeHandle ownedServer) {
                this.ownedServer=ownedServer??throw new ArgumentNullException(nameof(ownedServer));
            }
            internal ReviewRetainedStage AcceptOnce(SafeFileHandle install,SafeFileHandle image,
                    SafeFileHandle peer,SafeFileHandle lease,byte[] oldRaw,byte[] oldSig,byte[] newRaw,byte[] newSig,
                    Version checkedLatest) {
                if(System.Threading.Interlocked.Exchange(ref once,1)!=0)
                    throw new IOException("Review lease ingress replay");
                if(!GetNamedPipeInfo(ownedServer,out uint flags,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero) || (flags&5u)!=5u ||
                   !GetNamedPipeHandleStateW(ownedServer,out uint mode,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,0) ||
                   (mode&3u)!=2u) // blocking, message read mode
                    throw new IOException("Review ingress requires the owned blocking message server");
                var frame=new byte[96];
                // Broken pipe, truncated message, or ERROR_MORE_DATA are all
                // terminal and consumed; a second read is never attempted.
                if(!ReadFile(ownedServer,frame,(uint)frame.Length,out uint bytes,IntPtr.Zero)||bytes!=frame.Length)
                    throw new IOException("Review lease ingress message incomplete or oversized");
                return AcceptReviewOwnerLeaseForStage(ownedServer,frame,install,image,peer,lease,
                    oldRaw,oldSig,newRaw,newSig,checkedLatest);
            }
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetNamedPipeInfo(SafePipeHandle pipe,out uint flags,IntPtr send,IntPtr receive,IntPtr maxInstances);
            [DllImport("kernel32.dll",SetLastError=true,ExactSpelling=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetNamedPipeHandleStateW(SafePipeHandle pipe,out uint mode,IntPtr instances,
                    IntPtr maxCollection,IntPtr timeout,IntPtr username,uint size);
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool ReadFile(SafePipeHandle pipe,[Out] byte[] bytes,uint size,out uint read,IntPtr overlapped);
        }

        internal sealed class ReviewOwnerPipePeer : IDisposable {
            readonly AuthenticatedLiveOwnerPipe liveOwner;
            readonly string manifest;
            int once;
            private ReviewOwnerPipePeer(AuthenticatedLiveOwnerPipe liveOwner,string manifest) {
                this.liveOwner=liveOwner;this.manifest=manifest;
            }
            // Only from a helper-owned connected server handle. The helper
            // creates the fixed-scope private server itself; a claimed PID
            // is never authority.
            internal static ReviewOwnerPipePeer Verify(SafePipeHandle ownedServer,ReadOnlySpan<byte> wire,
                    SafeFileHandle retainedInstall,SafeFileHandle retainedImage,SafeFileHandle retainedPeer,SafeFileHandle retainedOriginalLease,
                    byte[] signedBridge,byte[] bridgeSignature,byte[] signedTarget,byte[] targetSignature,Version checkedLatest) {
                if(!OperatingSystem.IsWindows()||ownedServer==null||ownedServer.IsInvalid||ownedServer.IsClosed||
                    wire.Length!=96||!wire.Slice(0,4).SequenceEqual("TQL1"u8))
                    throw new IOException("Missing review owner endpoint/frame");
                for(int i=80;i<wire.Length;i++) if(wire[i]!=0) throw new IOException("Reserved review frame bytes");
                uint claimed=BinaryPrimitives.ReadUInt32LittleEndian(wire.Slice(4,4));
                ulong born=BinaryPrimitives.ReadUInt64LittleEndian(wire.Slice(8,8));
                if(claimed==0||born==0) throw new IOException("Missing review process identity");
                var caps=new[] {retainedInstall,retainedImage,retainedPeer,retainedOriginalLease};
                // Numerics are cross-checked locators, not opened as OS handles here.
                for(int i=0;i<4;i++) {
                    ulong cap=BinaryPrimitives.ReadUInt64LittleEndian(wire.Slice(16+i*8,8));
                    if(cap==0||cap>uint.MaxValue||(cap&3)!=0) throw new IOException("Malformed review capability locator");
                    for(int j=0;j<i;j++)
                        if(cap==BinaryPrimitives.ReadUInt64LittleEndian(wire.Slice(16+j*8,8)))
                            throw new IOException("Duplicate review capability locator");
                    if(i<caps.Length&&(caps[i]==null||caps[i].IsClosed||caps[i].IsInvalid||
                            unchecked((ulong)caps[i].DangerousGetHandle().ToInt64())!=cap))
                        throw new IOException("Review capability was not received from this transport");
                }

                // Verify both byte-exact catalogs independently and before any
                // staging. No file/profile operations occur in this class.
                var prior=Inventory.ReadSignedBridge05(signedBridge,bridgeSignature);
                var target=Inventory.ReadSignedManagedTransferCatalog(signedTarget,targetSignature,checkedLatest);
                if(!Convert.FromHexString(target.Target.ManifestSha256).AsSpan().SequenceEqual(wire.Slice(48,32)))
                    throw new IOException("Review process target differs from independently signed catalog");

                return new ReviewOwnerPipePeer(AuthenticatedLiveOwnerPipe.Verify(ownedServer,
                    claimed,born,retainedInstall,retainedImage,prior),target.Target.ManifestSha256);
            }
            internal void Consume(string exactVerifiedTarget) {
                if(System.Threading.Interlocked.Exchange(ref once,1)!=0 || exactVerifiedTarget!=manifest)
                    throw new IOException("Review owner pipe grant stale or target substituted");
                RequireAlive();
            }
            internal void RequireAlive() => liveOwner.RequireAlive();
            public void Dispose() => liveOwner.Dispose();
        }
#endif

        // Review-independent Win32 identity leaf. This verifies a PE mapped by
        // the live kernel peer; no target, helper, lease or launch grant escapes.
        // Only callers that independently authenticate prior may reach Verify.
        private sealed class AuthenticatedLiveOwnerPipe : IDisposable {
            readonly SafePipeHandle server;
            readonly SafeProcessHandle client;
            readonly uint pid;
            readonly ulong birth;
            private AuthenticatedLiveOwnerPipe(SafePipeHandle server,SafeProcessHandle client,uint pid,ulong birth) {
                this.server=server;this.client=client;this.pid=pid;this.birth=birth;
            }
            internal static AuthenticatedLiveOwnerPipe Verify(SafePipeHandle server,uint claimed,ulong born,
                    SafeFileHandle retainedInstall,SafeFileHandle retainedImage,Inventory.Row prior) {
                if(!OperatingSystem.IsWindows()||server==null||server.IsInvalid||server.IsClosed||
                    claimed==0||born==0||prior==null||prior.Path!=Inventory.App)
                    throw new IOException("Missing independently authenticated owner inputs");
                if(!GetNamedPipeInfo(server,out uint flags,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero) || (flags&1u)==0 ||
                        !GetNamedPipeClientProcessId(server,out uint live)||live!=claimed)
                    throw new IOException("Owner pipe client PID differs from the kernel endpoint");
                var process=OpenProcess(0x00101000u,false,live); // synchronize + query limited; no DUP_HANDLE/VM access
                if(process.IsInvalid) { process.Dispose(); throw new IOException("Cannot retain owner pipe client"); }
                try {
                    var anchored=Inspect(retainedInstall,true);
                    var exact=Inspect(retainedImage,false);
                    if(exact.Volume!=anchored.Volume||exact.Path!=PathFor(anchored.Path,Inventory.App))
                        throw new IOException("Owner client image is not the fixed installed image");
                    var mapped=new StringBuilder(32768);
                    uint chars=(uint)mapped.Capacity;
                    if(!QueryFullProcessImageNameW(process,0,mapped,ref chars)||chars==0||chars>=mapped.Capacity)
                        throw new IOException("Cannot inspect the exact owner client mapped image");
                    var mappedName=mapped.ToString();
                    if(!mappedName.StartsWith(@"\\?\",StringComparison.Ordinal)) mappedName=@"\\?\"+mappedName;
                    if(!string.Equals(mappedName,DosPath(retainedImage),StringComparison.Ordinal))
                        throw new IOException("Owner client mapped image differs from the pinned predecessor");
                    List<SafeFileHandle> pins=new List<SafeFileHandle>();
                    try {
                        var reopened=KeepAt(pins,exact.Path,false);
                        if(!exact.Same(Inspect(reopened,false)))
                            throw new IOException("Owner client predecessor object changed");
                        RequireOnlyUnnamedSourceStream(reopened);
                        RequireContent(reopened,exact,prior);
                        RequirePeVersion(DosPath(reopened),new Version(1,5,0,5));
                    } finally { Close(pins); }
                    var result=new AuthenticatedLiveOwnerPipe(server,process,claimed,born);
                    result.RequireAlive();
                    process=null;
                    return result;
                } finally { process?.Dispose(); }
            }
            internal void RequireAlive() {
                if(!GetNamedPipeClientProcessId(server,out uint live)||live!=pid||
                    GetProcessId(client)!=pid||WaitForSingleObject(client,0)!=0x102||
                    !GetProcessTimes(client,out long created,out _,out _,out _)||unchecked((ulong)created)!=birth)
                    throw new IOException("Owner pipe client left or changed");
            }
            internal void RequireSameOwnerServer(SafePipeHandle dedicatedClient) {
                RequireAlive();
                if(dedicatedClient==null||dedicatedClient.IsClosed||dedicatedClient.IsInvalid||
                    !GetNamedPipeInfo(dedicatedClient,out uint flags,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero)||
                    (flags&1u)!=0||!GetNamedPipeServerProcessId(dedicatedClient,out uint live)||live!=pid)
                    throw new IOException("Cache transfer peer is not the same authenticated application");
                RequireAlive();
            }
            public void Dispose() => client.Dispose();

            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe,out uint pid);
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetNamedPipeInfo(SafePipeHandle pipe,out uint flags,IntPtr send,IntPtr receive,IntPtr maxInstances);
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint pid);
            [DllImport("kernel32.dll",SetLastError=true)]
            static extern SafeProcessHandle OpenProcess(uint access,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint pid);
            [DllImport("kernel32.dll",SetLastError=true)]
            static extern uint GetProcessId(SafeProcessHandle process);
            [DllImport("kernel32.dll",SetLastError=true)]
            static extern uint WaitForSingleObject(SafeProcessHandle process,uint milliseconds);
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetProcessTimes(SafeProcessHandle process,out long creation,out long exit,out long kernel,out long user);
            [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool QueryFullProcessImageNameW(SafeProcessHandle process,uint flags,StringBuilder name,ref uint length);
        }
    }
}
