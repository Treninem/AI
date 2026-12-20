#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                internal ReviewOwnedPointerTrial OpenReviewPrivatePointer(ReviewOwnerPipePeer owner,byte[] nativeNonce) {
                    lock(phaseGate) {
                        if(owner==null||!ValidName(GenerationName)||!canonicalReviewOfferIssued||
                                nativeNonce==null||nativeNonce.Length!=32||materializedBinding==null)
                            throw new IOException("No canonical sealed review stage for private pointer");
                        owner.RequireAlive();CheckExternalPhase(Catalog.Target.ManifestSha256);
                        return new ReviewOwnedPointerTrial(this,owner,nativeNonce);
                    }
                }
                // Review-only exact previous/commit/rollback built on the
                // Windows-proven private Main fixture pointer implementation.
                // This lease-sibling namespace is not an active selector.
                internal sealed class ReviewOwnedPointerTrial : IDisposable {
                    readonly PreparedLayout layout;
                    readonly ReviewOwnerPipePeer owner;
                    readonly byte[] nonce,target;
                    readonly List<SafeFileHandle> pins=new List<SafeFileHandle>();
                    readonly WindowsGenerationTrialContainment.ReviewMainFixturePointer pointer;
                    SafeProcessHandle process;
                    uint pid;
                    ulong born;
                    bool requested, committed, restored;
                    internal ReviewOwnedPointerTrial(PreparedLayout layout,ReviewOwnerPipePeer owner,byte[] nonce) {
                        this.layout=layout;this.owner=owner;this.nonce=(byte[])nonce.Clone();
                        target=Convert.FromHexString(layout.Catalog.Target.ManifestSha256);
                        try {
                            var workspace=Inspect(layout.workspace,true);
                            string leaf="tq-main-scratch-"+Convert.ToHexString(nonce.AsSpan(0,16)).ToLowerInvariant()+"-pointer";
                            SafeFileHandle dir=OpenPreparationChild(layout.workspace,leaf,true,true,out int status);
                            if(dir==null)throw new Win32Exception((int)SiblingNtToDos(status));
                            pins.Add(dir);
                            var id=Inspect(dir,true);
                            if(id.Path!=workspace.Path+"\\"+leaf||id.Volume!=workspace.Volume)
                                throw new IOException("Review pointer escaped owned workspace");
                            WindowsManagedCacheStorage.RequirePrivateStageParent(dir);
                            RequireExactEntries(id.Path);
                            var lease=Retain(pins,layout.exclusiveLease);
                            pointer=new WindowsGenerationTrialContainment.ReviewMainFixturePointer(dir,lease,
                                    layout.predecessor.Sha256,layout.GenerationName,layout.Catalog.Target.ManifestSha256,
                                    layout.Catalog.Target.At(0).Sha256,RequireOwner);
                            pointer.ExpectUnchanged();
                        } catch { Close(pins);throw; }
                    }
                    private void RequireOwner() {
                        owner.RequireAlive();layout.CheckExternalPhase(layout.Catalog.Target.ManifestSha256);
                    }
                    private void Bind(byte[] message,string operation,bool requireExisting) {
                        if(message==null||message.Length!=88||
                            !message.AsSpan(0,4).SequenceEqual(Encoding.ASCII.GetBytes(operation))||
                            !message.AsSpan(24,32).SequenceEqual(nonce)||!message.AsSpan(56,32).SequenceEqual(target))
                            throw new IOException("Invalid private review pointer control");
                        uint seen=BinaryPrimitives.ReadUInt32LittleEndian(message.AsSpan(4,4));
                        ulong birth=BinaryPrimitives.ReadUInt64LittleEndian(message.AsSpan(8,8));
                        ulong handle=BinaryPrimitives.ReadUInt64LittleEndian(message.AsSpan(16,8));
                        if(seen==0||birth==0||handle==0||handle>0x7ffffffcu||(handle&3u)!=0)
                            throw new IOException("Invalid exact trial process identity");
                        RequireOwner();
                        if(requireExisting) {
                            if(process==null||process.IsInvalid||process.IsClosed||pid!=seen||born!=birth||
                                    unchecked((ulong)process.DangerousGetHandle().ToInt64())!=handle)
                                throw new IOException("Review pointer control changed process identity");
                            return;
                        }
                        // Reached only through the already authenticated and
                        // still-live owner pipe. Parent duplicates query+sync
                        // rights from its exact held candidate process.
                        process=new SafeProcessHandle(new IntPtr((long)handle),true);
                        pid=seen;born=birth;
                    }
                    private void VerifyCandidate(bool live) {
                        RequireOwner();
                        if(process==null||process.IsInvalid||process.IsClosed||GetProcessId(process)!=pid||
                                !GetProcessTimes(process,out long time,out _,out _,out _)||unchecked((ulong)time)!=born||
                                WaitForSingleObject(process,0)!=(live?0x102u:0u))
                            throw new IOException("Foreign or stopped generation trial");
                        if(!live)return; // same retained process now signaled, never reopen a raw PID.
                        var map=new StringBuilder(32768);
                        uint cap=(uint)map.Capacity;
                        if(!QueryFullProcessImageNameW(process,0,map,ref cap)||cap==0||cap>=map.Capacity)
                            throw new IOException("Cannot inspect live review candidate image");
                        string path=map.ToString();
                        if(!path.StartsWith(@"\\?\",StringComparison.Ordinal))path=@"\\?\"+path;
                        var root=Inspect(layout.slot,true);
                        var expected=layout.Catalog.Target.At(0);
                        var verify=new List<SafeFileHandle>();
                        try {
                            var exact=KeepAt(verify,PathFor(root.Path,expected.Path),false);
                            var id=Inspect(exact,false);
                            if(path!=DosPath(exact)||!id.Same(layout.materializedBinding[0]))
                                throw new IOException("Live review image differs from the original staged file");
                            RequireContent(exact,id,expected);
                            RequirePeVersion(DosPath(exact),layout.Catalog.Target.Version);
                        } finally { Close(verify); }
                    }
                    internal void RejectStoppedBeforeFirstSwitch(byte[] message) {
                        if(requested)throw new IOException("Private pointer negative replay");
                        requested=true;
                        Bind(message,"TQMX",false);
                        VerifyCandidate(false);
                        pointer.ExpectStaleChildRejected(()=>VerifyCandidate(true));
                    }
                    internal void CommitAfterNativeObservedMain(byte[] message) {
                        if(requested)throw new IOException("Private pointer commit replay");
                        requested=true;
                        Bind(message,"TQMC",false);
                        VerifyCandidate(true);
                        pointer.ExerciseFailedAndCommit(()=>VerifyCandidate(true));
                        committed=true;
                    }
                    internal void RestoreAfterOwnedProcessStopped(byte[] message) {
                        if(!committed||restored)throw new IOException("No live private fixture commit to restore");
                        Bind(message,"TQMB",true);
                        VerifyCandidate(false);
                        pointer.RollbackAfterStoppedChild();
                        restored=true;
                    }
                    public void Dispose() {
                        try {
                            if(!committed) pointer.ExpectUnchanged();
                            else if(!restored) {
                                // No caller process kill. Unexpected loss after
                                // private commit does not touch the live
                                // selector; the whole disposable workspace is
                                // quarantined. No ACK/success is emitted.
                                VerifyCandidate(false);
                                pointer.RollbackAfterStoppedChild();
                            }
                        } finally { process?.Dispose();Close(pins); }
                    }
                    [DllImport("kernel32.dll",SetLastError=true)] static extern uint GetProcessId(SafeProcessHandle process);
                    [DllImport("kernel32.dll",SetLastError=true)] static extern uint WaitForSingleObject(SafeProcessHandle process,uint milliseconds);
                    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
                    static extern bool GetProcessTimes(SafeProcessHandle process,out long birth,out long exit,out long kernel,out long user);
                    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)] [return:MarshalAs(UnmanagedType.Bool)]
                    static extern bool QueryFullProcessImageNameW(SafeProcessHandle process,uint flags,StringBuilder name,ref uint length);
                }
            }
        }
    }
}
#endif
