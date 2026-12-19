using System;
using System.IO;
using Microsoft.Win32.SafeHandles;
namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        // This owns a cache writer phase, never an installer/stage lease.
        internal sealed class ManagedCacheSession : IDisposable {
            readonly object gate=new object();
            readonly ManagedTransferSelection plan;
            readonly WindowsManagedCacheStorage store;
            readonly SafeFileHandle installLease;
            WindowsManagedCacheStorage.IncrementalPart part;
            int nextBlob,nextPart;
            bool failed,closed;

            internal static ManagedCacheSession Begin(SafeFileHandle nativeInstallRoot,SafeFileHandle nativeInstalledImage,
                    SafeFileHandle nativeOwnedLease,SafeFileHandle nativeProvisionedCacheAnchor,byte[] previous,byte[] previousSig,
                    byte[] raw,byte[] sig,string digest,Version checkedLatest) {
                if(Environment.OSVersion.Platform!=PlatformID.Win32NT) throw new PlatformNotSupportedException("Managed cache requires Windows NTFS");
                var owned=new System.Collections.Generic.List<SafeFileHandle>(1);
                try {
                    var lease=Retain(owned,nativeOwnedLease);
                    var plan=SelectTransferFromBridge(nativeInstallRoot,nativeInstalledImage,lease,previous,previousSig,raw,sig,checkedLatest);
                    if(!String.Equals(digest,plan.Catalog.Target.ManifestSha256,StringComparison.Ordinal))
                        throw new IOException("Cache expectation differs from authenticated latest");
                    var store=new WindowsManagedCacheStorage(nativeProvisionedCacheAnchor);
                    try {
                        var session=new ManagedCacheSession(plan,store,lease);
                        owned.Clear();
                        return session;
                    } catch { store.Dispose(); throw; }
                } finally { WindowsGenerationStagedAdmission.Close(owned); }
            }

            internal static ManagedCacheSession BeginSibling(SiblingPreparation.PreparedLayout prepared,string expectedManifest) {
                if(prepared==null) throw new IOException("Verified sibling preparation layout required");
                var owned=prepared.DuplicateLeasePin();
                try {
                    var plan=prepared.SelectForTransfer(expectedManifest);
                    using(var anchor=prepared.DuplicateWorkspacePin()) {
                        var storage=new WindowsManagedCacheStorage(anchor);
                        try {
                            var session=new ManagedCacheSession(plan,storage,owned);
                            owned=null;
                            return session;
                        } catch { storage.Dispose(); throw; }
                    }
                } finally { if(owned!=null) owned.Dispose(); }
            }

            private ManagedCacheSession(ManagedTransferSelection selection,WindowsManagedCacheStorage storage,SafeFileHandle lease) {
                plan=selection; store=storage; installLease=lease;
            }

            void RequireExpected(string digest,int index) {
                if(closed || failed || installLease.IsClosed || nextBlob>=plan.NeededCount ||
                    plan.NeededAt(nextBlob).Sha256!=digest || nextPart!=index)
                    throw new IOException("Cache call does not name next independently selected part");
            }

            internal long Offset(string digest,int index) {
                lock(gate) {
                    try {
                        RequireExpected(digest,index);
                        if(part==null) {
                            if(index==0) store.EnsureContentDirectory(digest);
                            var want=plan.NeededAt(nextBlob).At(index);
                            part=store.OpenIncrementalPart(digest,index,want.Length,want.Sha256);
                        }
                        return part.Offset();
                    } catch { failed=true; throw; }
                }
            }

            internal void Append(string digest,int index,long offset,byte[] data) {
                lock(gate) {
                    try {
                        RequireExpected(digest,index);
                        if(part==null) throw new IOException("Cache offset was not opened");
                        part.Append(offset,data);
                    } catch { failed=true; throw; }
                }
            }

            internal void Finish(string digest,int index) {
                lock(gate) {
                    try {
                        RequireExpected(digest,index);
                        if(part==null) throw new IOException("Cache offset was not opened");
                        part.Finish();
                        part.Dispose();
                        part=null;
                        nextPart++;
                        if(nextPart==plan.NeededAt(nextBlob).Count) { nextBlob++; nextPart=0; }
                    } catch { failed=true; throw; }
                }
            }

            internal bool Close(bool completed) {
                lock(gate) {
                    if(closed) return false;
                    try {
                        if(!completed || failed || installLease.IsClosed || part!=null || nextBlob!=plan.NeededCount)
                            return false;
                        for(int i=0;i<plan.NeededCount;i++) store.VerifyWhole(plan.NeededAt(i));
                        return true; // Cache integrity only, NOT staging or activation authority.
                    } finally {
                        closed=true;
                        try { store.Dispose(); }
                        finally { installLease.Dispose(); }
                    }
                }
            }

            public void Dispose() { Close(false); }
        }
    }
}
