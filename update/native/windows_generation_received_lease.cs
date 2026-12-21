// Deliberately inactive until the native child session can prove inherited
// handle provenance, ordered one-shot transfer and safe EOF cleanup. This leaf
// does not allocate a stage, write a manifest, start a process or commit.
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                internal sealed class ReceivedOwnerLease : IDisposable {
                    readonly SafeFileHandle workspace, lease;
                    readonly SiblingPreparation issuer;
                    readonly FileIdentity root, expected;
                    readonly long creation;
                    private ReceivedOwnerLease(SiblingPreparation issuer,SafeFileHandle workspace,SafeFileHandle lease,FileIdentity root,
                            FileIdentity expected,long creation) {
                        this.issuer=issuer; this.workspace=workspace; this.lease=lease; this.root=root; this.expected=expected; this.creation=creation;
                    }
                    // Called by the enclosing trusted leaf, never from a wire or GDScript.
                    internal static ReceivedOwnerLease Verify(SiblingPreparation parent,SafeFileHandle received) {
                        if(!OperatingSystem.IsWindows() || parent==null || parent.workspace.IsClosed ||
                                received==null || received.IsInvalid || received.IsClosed)
                            throw new IOException("Missing pre-authorized retained owner lease");
                        List<SafeFileHandle> pins=new List<SafeFileHandle>();
                        try {
                            var workspace=Retain(pins,parent.workspace);
                            var root=Inspect(workspace,true);
                            RequireSourceDirectory(workspace,root.Volume);
                            WindowsManagedCacheStorage.RequirePrivateStageParent(workspace);
                            if(Path.GetFileName(root.Path)!=parent.InstallNamespace)
                                throw new IOException("Received workspace does not match signed predecessor namespace");
                            var before=Inspect(received,false);
                            var birth=ReceivedCreation(received);
                            if(before.Path!=root.Path+"\\owner.lease"||before.Volume!=root.Volume)
                                throw new IOException("Received original lease is not the fixed workspace object");
                            var lease=Retain(pins,received); // duplicate, NEVER reopen
                            if(!CompareObjectHandles(received,lease)||!before.Same(Inspect(lease,false))||
                                    birth!=ReceivedCreation(lease))
                                throw new IOException("Received owner lease duplicate differs from original");
                            WindowsManagedCacheStorage.RequirePrivatePreparationLease(lease);
                            var result=new ReceivedOwnerLease(parent,workspace,lease,root,before,birth);
                            result.RequireStillHeld();
                            pins=null;
                            return result;
                        } finally { if(pins!=null) Close(pins); }
                    }

                    // Shared custody mechanics, not an origin verifier. A caller must separately
                    // authenticate its peer and the signed target before creating a handoff.
                    private sealed class CustodyHandoff {
                        readonly ReceivedOwnerLease witness;
                        readonly string signedTarget;
                        int unused=1;
                        internal CustodyHandoff(ReceivedOwnerLease witness,string signedTarget) {
                            this.witness=witness;this.signedTarget=signedTarget;
                        }
                        internal SafeFileHandle Consume(List<SafeFileHandle> pins,SiblingPreparation parent,
                                SafeFileHandle workspace,string target) {
                            if(System.Threading.Interlocked.Exchange(ref unused,0)!=1||parent==null||
                                    parent!=witness.issuer||parent.Created||target!=signedTarget||
                                    !Inspect(workspace,true).SameDirectoryAnchor(witness.root))
                                throw new IOException("Received original lease origin is stale or mismatched");
                            witness.RequireStillHeld();
                            var resumed=Retain(pins,witness.lease);
                            if(!CompareObjectHandles(resumed,witness.lease)||
                                    !witness.expected.Same(Inspect(resumed,false))||
                                    witness.creation!=ReceivedCreation(resumed))
                                throw new IOException("Resumed owner object differs from original");
                            return resumed;
                        }
                    }

#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                    // Review fixture authority comes from the actual original
                    // owning PreparedLayout, never a count, ACK, CLI, or file path.
                    // Production must replace issuance with provenance independently
                    // established by the app-owned native parent/contained helper.
                    internal sealed class ReviewOrigin {
                        readonly CustodyHandoff custody;
                        private ReviewOrigin(ReceivedOwnerLease witness,string signedTarget) {
                            custody=new CustodyHandoff(witness,signedTarget);
                        }
                        internal static ReviewOrigin ObserveOriginalForReview(SiblingPreparation issuer,
                                PreparedLayout originalOwner,ReceivedOwnerLease witness) {
                            if(issuer==null||originalOwner==null||witness==null||witness.issuer!=issuer)
                                throw new IOException("Missing review original held lease");
                            using var original=originalOwner.DuplicateLeasePin();
                            witness.RequireStillHeld();
                            if(!CompareObjectHandles(original,witness.lease))
                                throw new IOException("Received handle differs from independently held original FILE_OBJECT");
                            return new ReviewOrigin(witness,originalOwner.Catalog.Target.ManifestSha256);
                        }

                        // Native review receiver only, after independently verifying the kernel
                        // pipe client and its exact signed installed image. No pipe/handle numbers
                        // become authority without that independently verified typed peer.
                        internal static ReviewOrigin ObserveNativePeerForReview(SiblingPreparation issuer,
                                ReceivedOwnerLease witness,ReviewOwnerPipePeer peer,string signedTarget) {
                            if(issuer==null||witness==null||peer==null||witness.issuer!=issuer)
                                throw new IOException("Missing independently verified native owner");
                            peer.Consume(signedTarget);
                            witness.RequireStillHeld();
                            return new ReviewOrigin(witness,signedTarget);
                        }
                        internal SafeFileHandle Consume(List<SafeFileHandle> pins,SiblingPreparation parent,
                                SafeFileHandle workspace,string target) => custody.Consume(pins,parent,workspace,target);
                    }
#endif

                    internal SafeFileHandle RetainForVerifiedOrdinaryPeer(List<SafeFileHandle> pins,
                            SiblingPreparation parent,SafeFileHandle workspace,string target) =>
                        new CustodyHandoff(this,target).Consume(pins,parent,workspace,target);

                    // No raw-handle export and no PreparedLayout constructors
                    // accessible through this object.
                    internal void RequireStillHeld() {
                        if(workspace.IsClosed || lease.IsClosed ||
                                !root.SameDirectoryAnchor(Inspect(workspace,true)) ||
                                !expected.Same(Inspect(lease,false)) || creation!=ReceivedCreation(lease))
                            throw new IOException("Received owner lease identity changed");
                        RequireReceivedExclusive(lease,expected.Path);
                    }
                    // Receiver has already authenticated the connected issuer
                    // and bound the frame nonce/target. A handle value cannot
                    // stand in for same FILE_OBJECT proof or grant alone.
                    internal void VerifyIssuedDuplicate(SafeFileHandle candidate) {
                        RequireStillHeld();
                        if(candidate==null||candidate.IsInvalid||candidate.IsClosed||
                                candidate.DangerousGetHandle()==lease.DangerousGetHandle()||
                                !CompareObjectHandles(candidate,lease)||
                                !expected.Same(Inspect(candidate,false))||creation!=ReceivedCreation(candidate))
                            throw new IOException("Native cache issuer did not transfer the exact held lease");
                        RequireReceivedExclusive(candidate,expected.Path);
                    }
                    public void Dispose() {
                        lease.Dispose();
                        workspace.Dispose();
                    }
                }

                // Parent was issued by the trusted predecessor/peer opener.
                // Future caller must authenticate inherited process/handle provenance
                // independently; proving exclusivity here does not prove that origin.
                internal static ReceivedOwnerLease VerifyOriginalReceivedLease(SiblingPreparation parent,SafeFileHandle received)
                    => ReceivedOwnerLease.Verify(parent,received);

                private static long ReceivedCreation(SafeFileHandle handle) {
                    if(!GetFileInformationByHandle(handle,out var info))
                        throw Win32();
                    long value=((long)info.Created.dwHighDateTime<<32)|(uint)info.Created.dwLowDateTime;
                    if(value<=0) throw new IOException("No original lease creation identity");
                    return value;
                }

                private static void RequireReceivedExclusive(SafeFileHandle lease,string expected) {
                    // FileAccessInformation gives the actual granted access on
                    // this open file object. Native issuance grants both data bits.
                    const uint bothData=0x3, readControl=0x20000, synchronize=0x100000;
                    int status=QueryReceivedAccess(lease,out var io,out uint granted,4,8);
                    if(status!=0 || io.Information.ToUInt64()!=4 ||
                            (granted&(bothData|readControl|synchronize))!=(bothData|readControl|synchronize))
                        throw new IOException("Received lease does not have granted read+write custody");
                    // Ask separately for read and write, sharing everything in
                    // both probes. Both must encounter a sharing conflict.
                    // Another denying opener cannot coexist with an already
                    // held read+write handle; do not confuse ACL denial with ownership.
                    foreach(uint dataAccess in new[]{1u,2u}) {
                        using var probe=CreateFileW(expected,dataAccess,7,IntPtr.Zero,3,0x00200000,IntPtr.Zero);
                        int error=Marshal.GetLastWin32Error();
                        if(!probe.IsInvalid || error!=32)
                            throw new IOException("Received owner lease did not prove exclusive sharing");
                    }
                }

                [DllImport("kernelbase.dll",ExactSpelling=true)]
                [return: MarshalAs(UnmanagedType.Bool)]
                private static extern bool CompareObjectHandles(SafeFileHandle original,SafeFileHandle duplicate);
                [DllImport("ntdll.dll",EntryPoint="NtQueryInformationFile",ExactSpelling=true)]
                private static extern int QueryReceivedAccess(SafeFileHandle file,out SourceIoStatus status,
                        out uint access,uint length,uint informationClass);
            }
        }
    }
}
