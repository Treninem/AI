// Ordinary same-object lease handoff. No public dispatcher route or activation.
using System;
using System.Buffers.Binary;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;
using Preparation=Trenvoq.Update.Native.WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout;

namespace Trenvoq.Update.Native {
    internal static class RetainedCacheHandoffWire {
        internal const int NonceBytes=32, FrameBytes=76, AckBytes=68;
        internal static byte[] Encode(ulong handle,ReadOnlySpan<byte> nonce,ReadOnlySpan<byte> target) {
            if(handle==0||handle>uint.MaxValue||(handle&3)!=0||nonce.Length!=NonceBytes||target.Length!=32)
                throw new IOException("Malformed native cache lease receipt");
            byte[] frame=new byte[FrameBytes];
            "TQH3"u8.CopyTo(frame);
            BinaryPrimitives.WriteUInt64LittleEndian(frame.AsSpan(4,8),handle);
            nonce.CopyTo(frame.AsSpan(12,32));target.CopyTo(frame.AsSpan(44,32));
            return frame;
        }
        internal static byte[] Ack(ReadOnlySpan<byte> nonce,ReadOnlySpan<byte> target) {
            if(nonce.Length!=NonceBytes||target.Length!=32)throw new IOException("Malformed cache handoff acknowledgement");
            byte[] result=new byte[AckBytes];
            "TQHA"u8.CopyTo(result);nonce.CopyTo(result.AsSpan(4,32));target.CopyTo(result.AsSpan(36,32));
            return result;
        }
        internal static void RequireAck(ReadOnlySpan<byte> wire,ReadOnlySpan<byte> nonce,ReadOnlySpan<byte> target) {
            if(wire.Length!=AckBytes||!wire.SequenceEqual(Ack(nonce,target)))
                throw new IOException("No exact verified acknowledgement of cache lease custody");
        }
        internal static ulong Decode(ReadOnlySpan<byte> frame,ReadOnlySpan<byte> nonce,ReadOnlySpan<byte> target) {
            if(frame.Length!=FrameBytes||nonce.Length!=NonceBytes||target.Length!=32||
                    !frame.Slice(0,4).SequenceEqual("TQH3"u8)||!frame.Slice(12,32).SequenceEqual(nonce)||
                    !frame.Slice(44,32).SequenceEqual(target))
                throw new IOException("Cache lease receipt belongs to a different exchange");
            ulong handle=BinaryPrimitives.ReadUInt64LittleEndian(frame.Slice(4,8));
            if(handle==0||handle>uint.MaxValue||(handle&3)!=0)
                throw new IOException("Malformed native cache lease receipt");
            return handle;
        }
    }

    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                int cacheHandoffUsed;

                // Only an already-authenticated normal layout may expose the
                // exact original object to the job-owned issuer, never to wire.
                internal SafeFileHandle HoldCacheHandoffOriginalOnce(Inventory.RetainedCacheLaunchDescriptor role,
                        string helperCanonical) {
                    lock(phaseGate) {
                        if(Interlocked.Exchange(ref cacheHandoffUsed,1)!=0||role==null||
                                role.Owner.Path!=predecessor.Path||role.Owner.Length!=predecessor.Length||
                                role.Owner.Sha256!=predecessor.Sha256||
                                role.Target.ManifestSha256!=Catalog.Target.ManifestSha256)
                            throw new IOException("Stale or substituted native cache lease issuer");
                        CheckExternalPhase(role.Target.ManifestSha256);
                        var home=Inspect(workspace,true);
                        if(helperCanonical!=home.Path+"\\.tq-dispatcher\\"+Inventory.DispatcherLeaf)
                            throw new IOException("Cache lease issue helper is outside the scoped workspace");
                        RequireExclusive(home.Path+"\\owner.lease");
                        return DuplicateLeasePin();
                    }
                }
            }
        }
    }

    internal sealed partial class WindowsGenerationTrialContainment {
        int nativeCacheIssueAttemptUsed;
        private void RequireExactCacheReceiver(NamedPipeServerStream server,Inventory.Row helper) {
            if(!OperatingSystem.IsWindows()||server==null||!server.IsConnected||helper==null||
                    helper.Path!=Inventory.DispatcherLeaf||Path.GetFileName(CanonicalImage)!=Inventory.DispatcherLeaf||
                    job.IsClosed||process.IsClosed||GetProcessId(process)!=ProcessId||
                    WaitForSingleObject(process,0)!=WaitTimeout||
                    !CacheHandoffClientPid(server.SafePipeHandle,out var peerPid)||peerPid!=ProcessId||
                    !IsProcessInJob(process,job,out bool inside)||!inside||
                    !GetProcessTimes(process,out long born,out _,out _,out _)||born!=CreationFileTime)
                throw new IOException("Native cache handoff receiver differs from owned helper");
            var mapped=new StringBuilder(32768);
            var n=(uint)mapped.Capacity;
            if(!QueryFullProcessImageNameW(process,0,mapped,ref n)||n==0||n>=mapped.Capacity)
                throw new IOException("Cannot verify owned cache helper process image");
            var pin=CheckPlain(ownedPins[0],false);
            using(var observed=Reopen(mapped.ToString())) {
                Match(ownedPins[0],pin,CanonicalImage,observed);
                if(((long)pin.SizeHigh<<32|pin.SizeLow)!=helper.Length)
                    throw new IOException("Cache helper signed image size changed");
                RequireCacheReceiverPositionalHash(ownedPins[0],helper.Length,helper.Sha256);
            }
        }

        // Multiple checks on the same held Windows FILE_OBJECT must never
        // hash from a previous reader's file pointer.
        internal static void RequireCacheReceiverPositionalHash(SafeFileHandle image,long length,string digest) {
            if(image==null||image.IsInvalid||image.IsClosed||length<=0||length>32L*1024*1024||
                    RandomAccess.GetLength(image)!=length)
                throw new IOException("Cache helper image is not an exact bounded pin");
            using var sha=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            byte[] data=new byte[65536];
            for(long offset=0;offset<length;) {
                int count=RandomAccess.Read(image,data.AsSpan(0,(int)Math.Min(data.Length,length-offset)),offset);
                if(count<=0)throw new IOException("Cache helper file could not be fully read");
                sha.AppendData(data,0,count);
                offset+=count;
            }
            if(RandomAccess.GetLength(image)!=length||Inventory.Hex(sha.GetHashAndReset())!=digest)
                throw new IOException("Cache helper positional proof differs from signed image");
        }

        // Job containment, actual child PID/birth/image and private kernel
        // pipe client are all verified before duplication. No caller path,
        // frame or local handle locator defines the original.
        internal async Task IssueOwnedCacheLeaseOnce(Preparation preparation,Inventory.RetainedCacheLaunchDescriptor role,
                NamedPipeServerStream dedicatedServer,CancellationToken cancel) {
            if(Interlocked.Exchange(ref nativeCacheIssueAttemptUsed,1)!=0||preparation==null||role==null)
                throw new IOException("No unused native cache lease issuer");
            RequireExactCacheReceiver(dedicatedServer,role.Helper);
            SafeFileHandle original=null;
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
            timeout.CancelAfter(TimeSpan.FromSeconds(10));
            try {
                original=preparation.HoldCacheHandoffOriginalOnce(role,CanonicalImage);
                byte[] nonce=new byte[RetainedCacheHandoffWire.NonceBytes];
                await dedicatedServer.ReadExactlyAsync(nonce,timeout.Token).ConfigureAwait(false);
                RequireExactCacheReceiver(dedicatedServer,role.Helper);
                timeout.Token.ThrowIfCancellationRequested();
                if(!CacheHandoffDuplicate(GetCurrentProcess(),original,process,out var remote,0,false,2))
                    ThrowLast();
                byte[] target=Convert.FromHexString(role.Target.ManifestSha256);
                var frame=RetainedCacheHandoffWire.Encode(unchecked((ulong)remote.ToInt64()),nonce,target);
                await dedicatedServer.WriteAsync(frame,timeout.Token).ConfigureAwait(false);
                await dedicatedServer.FlushAsync(timeout.Token).ConfigureAwait(false);
                byte[] ack=new byte[RetainedCacheHandoffWire.AckBytes];
                await dedicatedServer.ReadExactlyAsync(ack,timeout.Token).ConfigureAwait(false);
                RequireExactCacheReceiver(dedicatedServer,role.Helper);
                RetainedCacheHandoffWire.RequireAck(ack,nonce,target);
            } catch {
                // Drops only the exact already-owned Job; on failed or
                // partial transfer child-owned duplicates die before return.
                Dispose();
                throw;
            } finally {original?.Dispose();}
        }

        [DllImport("kernel32.dll",EntryPoint="GetNamedPipeClientProcessId",ExactSpelling=true,SetLastError=true)]
        [return:MarshalAs(UnmanagedType.Bool)]
        static extern bool CacheHandoffClientPid(SafePipeHandle pipe,out uint processId);
        [DllImport("kernel32.dll",EntryPoint="DuplicateHandle",ExactSpelling=true,SetLastError=true)]
        [return:MarshalAs(UnmanagedType.Bool)]
        static extern bool CacheHandoffDuplicate(IntPtr source,SafeFileHandle original,SafeFileHandle target,
                out IntPtr duplicate,uint desired,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint flags);
    }
}
