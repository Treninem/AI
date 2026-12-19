using System;
using System.IO;
using Microsoft.Win32.SafeHandles;
namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                RetainedCachePort cachePort;
                readonly object cachePortConstructorKey=new object();

                // The exact native source, signed target and external lease
                // belong to this layout; consumers do not nominate paths.
                internal RetainedCachePort OpenRetainedCachePort() {
                    lock(phaseGate) {
                        CheckExternalPhase(Catalog.Target.ManifestSha256);
                        if(cachePort!=null || materializeAttempted)
                            throw new IOException("Retained managed cache port already issued or stage started");
                        cachePort=new RetainedCachePort(this,cachePortConstructorKey);
                        return cachePort;
                    }
                }

                internal sealed class RetainedCachePort : IDisposable {
                    readonly PreparedLayout owner;
                    readonly string manifest;
                    readonly Version version;
                    ManagedCacheSession session;
                    bool attempted,closed;
                    long started;
                    const long TimeoutMs=45*60*1000;
                    internal bool VerifiedClosed { get; private set; }

                    internal RetainedCachePort(PreparedLayout layout,object key) {
                        if(layout==null || !ReferenceEquals(key,layout.cachePortConstructorKey))
                            throw new IOException("Retained managed cache port needs layout-owned construction");
                        owner=layout;
                        manifest=owner.Catalog.Target.ManifestSha256;
                        version=owner.Catalog.Target.Version;
                    }

                    internal bool BeginManagedCache(byte[] raw,byte[] signature,string expectedManifest,string latest) {
                        lock(owner.phaseGate) {
                            if(closed || attempted) throw new IOException("Retained managed cache begin is one-shot");
                            attempted=true;
                            try {
                                VerifyExactManagedCacheRequest(raw,signature,expectedManifest,latest,manifest,version);
                                owner.CheckExternalPhase(manifest);
                                session=ManagedCacheSession.BeginSibling(owner,manifest);
                                started=Environment.TickCount64;
                                return true;
                            } catch { CloseCore(false); throw; }
                        }
                    }

                    private ManagedCacheSession Current() {
                        if(closed || session==null || owner.exclusiveLease.IsClosed || owner.workspace.IsClosed ||
                                owner.installRoot.IsClosed || owner.installedImage.IsClosed || owner.slot.IsClosed ||
                                Environment.TickCount64-started>=TimeoutMs)
                            throw new IOException("Retained managed cache session is absent, released or expired");
                        return session;
                    }

                    internal long ManagedPartOffset(string digest,int index) {
                        lock(owner.phaseGate) {
                            try { return Current().Offset(digest,index); }
                            catch { CloseCore(false); throw; }
                        }
                    }

                    internal bool AppendManagedPart(string digest,int index,long offset,byte[] bytes) {
                        lock(owner.phaseGate) {
                            try {
                                var current=Current();
                                if(bytes==null || bytes.Length==0 || bytes.Length>65536)
                                    throw new IOException("Retained managed cache append bounds");
                                current.Append(digest,index,offset,(byte[])bytes.Clone());
                                return true;
                            } catch { CloseCore(false); throw; }
                        }
                    }

                    internal bool FinishManagedPart(string digest,int index) {
                        lock(owner.phaseGate) {
                            try { Current().Finish(digest,index); return true; }
                            catch { CloseCore(false); throw; }
                        }
                    }

                    internal bool CloseManagedCache(bool complete) {
                        lock(owner.phaseGate) {
                            if(!complete) return CloseCore(false);
                            try {
                                Current();
                                owner.CheckExternalPhase(manifest);
                                return CloseCore(true);
                            } catch { CloseCore(false); throw; }
                        }
                    }

                    private bool CloseCore(bool complete) {
                        if(closed) return false;
                        closed=true;
                        var previous=session;
                        session=null;
                        VerifiedClosed=previous!=null && previous.Close(complete);
                        return VerifiedClosed;
                    }

                    public void Dispose() {
                        lock(owner.phaseGate) { CloseCore(false); }
                    }
                }
            }
        }

        // Independently verify the exact bytes against native prepared latest.
        internal static void VerifyExactManagedCacheRequest(byte[] raw,byte[] signature,string claimedDigest,
                string claimedLatest,string nativeDigest,Version nativeLatest) {
            if(nativeLatest==null || nativeLatest.ToString(4)!=claimedLatest || nativeDigest!=claimedDigest)
                throw new IOException("Managed cache request differs from the native selected target");
            var verified=WindowsGenerationSignedInventory.ReadSignedManagedTransferCatalog(raw,signature,nativeLatest);
            if(verified.Target.ManifestSha256!=nativeDigest)
                throw new IOException("Managed cache signed bytes differ from the native selected target");
        }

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
