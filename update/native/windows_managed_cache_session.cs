using System;
using System.Buffers.Binary;
using System.ComponentModel;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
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

                // Not callable from an EXE/OS argument or Godot. A future host
                // has to hand this exact parent-held, release-admitted layout a
                // private authenticated duplex pipe. The transport is not trust.
                bool cacheWireOwned,cacheWireSettled;
                RetainedCacheEndpoint cacheEndpoint;
                internal RetainedCacheEndpoint OpenRetainedCacheEndpoint() {
                    lock(phaseGate) {
                        var port=OpenRetainedCachePort();
                        cacheWireOwned=true;
                        cacheEndpoint=new RetainedCacheEndpoint(this,port,cachePortConstructorKey);
                        return cacheEndpoint;
                    }
                }

#if TRENVOQ_NATIVE_ORDINARY_CACHE
                private OrdinaryStagedLaunchWitness MaterializeAndPinOrdinaryClose(CancellationToken stop) {
                    lock(phaseGate) {
                        stop.ThrowIfCancellationRequested();
                        if(cacheEndpoint==null||cachePort==null||!cachePort.VerifiedClosed)
                            throw new IOException("Ordinary stage requires an exact completed cache");
                        cacheWireSettled=true;
                        try {
                            var manifest=Catalog.Target.ManifestSha256;
                            MaterializeSealed(manifest);
                            stop.ThrowIfCancellationRequested();
                            return OrdinaryStagedLaunchWitness.Pin(this);
                        } catch {
                            cacheWireSettled=false;
                            throw;
                        }
                    }
                }
#endif

                internal sealed class RetainedCacheEndpoint : IDisposable {
                    readonly PreparedLayout owner;
                    readonly RetainedCachePort port;
                    readonly byte[] nonce=RandomNumberGenerator.GetBytes(32);
                    readonly CancellationTokenSource lifetime=new CancellationTokenSource();
                    int used,disposed;

                    internal RetainedCacheEndpoint(PreparedLayout layout,RetainedCachePort nativePort,object key) {
                        if(layout==null || !ReferenceEquals(key,layout.cachePortConstructorKey) ||
                                !ReferenceEquals(nativePort,layout.cachePort) || !layout.cacheWireOwned)
                            throw new IOException("Cache endpoint lacks native preparation ownership");
                        owner=layout;
                        port=nativePort;
                    }

                    // For exact owner-to-owned-peer challenge binding. This is
                    // never a token that can construct an endpoint or a lease.
                    internal byte[] CopyNonce() => (byte[])nonce.Clone();

                    internal async Task<bool> ServeAsync(Stream request,Stream reply,CancellationToken cancel) {
                        if(Interlocked.Exchange(ref used,1)!=0 || Volatile.Read(ref disposed)!=0) return false;
                        // The caller must also own/close the actual peer/pipe on
                        // cancellation: cancellation is not an OS sandbox.
                        using(var deadline=CancellationTokenSource.CreateLinkedTokenSource(cancel,lifetime.Token)) {
                            deadline.CancelAfter(TimeSpan.FromMinutes(45));
                            var stop=deadline.Token;
                            bool clean=false;
                            try {
                                if(request==null || reply==null || !request.CanRead || !reply.CanWrite)
                                    return false;
                                for(uint sequence=1;sequence<=65536;++sequence) {
                                    stop.ThrowIfCancellationRequested();
                                    var f=await CacheWireFrame.ReadAsync(request,nonce,sequence,stop).ConfigureAwait(false);
                                    if(f==null || ((sequence==1)!=(f.Operation==1))) return false;
                                    long value=0;
                                    switch(f.Operation) {
                                        case 1:
                                            var chosen=owner.Catalog.Target;
                                            var raw=f.Body.AsSpan(4,f.Body.Length-516).ToArray();
                                            var signature=f.Body.AsSpan(f.Body.Length-512,512).ToArray();
                                            if(!port.BeginManagedCache(raw,signature,chosen.ManifestSha256,chosen.Version.ToString(4)))
                                                return false;
                                            break;
                                        case 2:
                                            value=port.ManagedPartOffset(f.Digest,f.Index);
                                            if(value<0) return false;
                                            break;
                                        case 3:
                                            if(!port.AppendManagedPart(f.Digest,f.Index,f.FileOffset,f.Body.AsSpan(76).ToArray()))
                                                return false;
                                            break;
                                        case 4:
                                            if(!port.FinishManagedPart(f.Digest,f.Index)) return false;
                                            break;
                                        case 5: {
                                            // EOF after Close is mandatory. Early EOF, trailing
                                            // bytes or cancellation cannot confer verified closure.
                                            if(!await CacheWireFrame.AtEofAsync(request,stop).ConfigureAwait(false))
                                                return false;
                                            var verified=port.CloseManagedCache(f.Body[0]==1);
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                                            if(Volatile.Read(ref disposed)!=0)return false;
                                            using var launchWitness=owner.ordinaryPeer!=null&&verified
                                                ? owner.MaterializeAndPinOrdinaryClose(stop) : null;
#endif
                                            await CacheWireFrame.ReplyAsync(reply,nonce,sequence,f.Operation,verified?0:1,0,stop).ConfigureAwait(false);
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                                            if(launchWitness!=null) {
                                                await reply.WriteAsync(launchWitness.CopyParentOffer(),stop).ConfigureAwait(false);
                                                await reply.FlushAsync(stop).ConfigureAwait(false);
                                            }
#endif
                                            lock(owner.phaseGate) {
                                                stop.ThrowIfCancellationRequested();
                                                if(Volatile.Read(ref disposed)!=0 || !verified || !port.VerifiedClosed)
                                                    return false;
                                                owner.cacheWireSettled=true;
                                                clean=true;
                                            }
                                            return true;
                                        }
                                        default: return false;
                                    }
                                    await CacheWireFrame.ReplyAsync(reply,nonce,sequence,f.Operation,0,value,stop).ConfigureAwait(false);
                                }
                                return false;
                            } catch(Exception error) when(error is IOException || error is Win32Exception ||
                                    error is UnauthorizedAccessException || error is ObjectDisposedException ||
                                    error is CryptographicException || error is JsonException || error is OperationCanceledException) {
                                return false;
                            } finally {
                                if(!clean) Dispose();
                            }
                        }
                    }

                    public void Dispose() {
                        lock(owner.phaseGate) {
                            if(Interlocked.Exchange(ref disposed,1)==0) {
                                _=lifetime.CancelAsync();
                                port.Dispose();
                            }
                        }
                    }
                }

                // Fixed LE frame: 48-byte header, new distinct domain, exact
                // sequence/nonce, length bounded *before* allocation.
                // Begin is len+manifest+512-byte sig. Other commands contain
                // only digest/index/offset/content or one Close decision byte.
                internal sealed class CacheWireFrame {
                    internal readonly uint Operation;
                    internal readonly byte[] Body;
                    internal string Digest => Encoding.ASCII.GetString(Body,0,64);
                    internal int Index => BinaryPrimitives.ReadInt32LittleEndian(Body.AsSpan(64,4));
                    internal long FileOffset => BinaryPrimitives.ReadInt64LittleEndian(Body.AsSpan(68,8));
                    CacheWireFrame(uint op,byte[] body) { Operation=op; Body=body; }

                    internal static async Task<CacheWireFrame> ReadAsync(Stream input,byte[] nonce,uint sequence,CancellationToken cancel) {
                        var h=new byte[48];
                        try {
                            await input.ReadExactlyAsync(h.AsMemory(),cancel).ConfigureAwait(false);
                            uint op=Read(h,8);
                            uint size=Read(h,12);
                            if(!h.AsSpan(0,4).SequenceEqual("TQW2"u8) || sequence==0 || Read(h,4)!=sequence ||
                                    nonce==null || nonce.Length!=32 || !CryptographicOperations.FixedTimeEquals(h.AsSpan(16),nonce) ||
                                    !LengthOK(op,size)) return null;
                            var b=new byte[(int)size];
                            await input.ReadExactlyAsync(b.AsMemory(),cancel).ConfigureAwait(false);
                            if((op==1 && Read(b,0)!=b.Length-516) || (op==5 && b[0]>1)) return null;
                            if(op>=2 && op<=4) {
                                for(int i=0;i<64;++i) {
                                    int c=b[i];
                                    if(!(c>='0'&&c<='9') && !(c>='a'&&c<='f')) return null;
                                }
                                if(Read(b,64)>255 || op==3 && BinaryPrimitives.ReadInt64LittleEndian(b.AsSpan(68,8))<0)
                                    return null;
                            }
                            return new CacheWireFrame(op,b);
                        } catch(EndOfStreamException) { return null; }
                    }

                    private static bool LengthOK(uint op,uint n) {
                        switch(op) {
                            case 1: return n>=518 && n<=8*1024*1024+516;
                            case 2:
                            case 4: return n==68;
                            case 3: return n>=77 && n<=76+65536;
                            case 5: return n==1;
                            default: return false;
                        }
                    }

                    private static uint Read(byte[] b,int at) => BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan(at,4));

                    internal static async Task<bool> AtEofAsync(Stream input,CancellationToken cancel) =>
                        await input.ReadAsync(new byte[1].AsMemory(),cancel).ConfigureAwait(false)==0;

                    internal static async Task ReplyAsync(Stream output,byte[] nonce,uint sequence,uint op,int status,long value,CancellationToken cancel) {
                        var response=new byte[56];
                        "TQS2"u8.CopyTo(response);
                        BinaryPrimitives.WriteUInt32LittleEndian(response.AsSpan(4,4),sequence);
                        BinaryPrimitives.WriteUInt32LittleEndian(response.AsSpan(8,4),op);
                        BinaryPrimitives.WriteInt32LittleEndian(response.AsSpan(12,4),status);
                        nonce.CopyTo(response,16);
                        BinaryPrimitives.WriteInt64LittleEndian(response.AsSpan(48,8),value);
                        await output.WriteAsync(response.AsMemory(),cancel).ConfigureAwait(false);
                        await output.FlushAsync(cancel).ConfigureAwait(false);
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
                        owner.RequireOrdinaryPeerLive();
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
