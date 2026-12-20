#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        // This is the disposable helper's actual entry. Enabling the build
        // symbol does NOT enable any activation or product availability.
        internal static int ServeOwnedReviewLease(Stream control,Stream report,bool canonicalMaterialization=false) {
            if(!OperatingSystem.IsWindows()) return 1;
            int phase=10;
            int Denied()=>canonicalMaterialization?phase:1;
            try {
                // Initial stdin framing only selects this ephemeral review server.
                // No handle/file authority can enter from stdin or a command line.
                if(control.ReadByte()!=-1) return Denied();
                phase=11;
                byte[] nonce=RandomNumberGenerator.GetBytes(16);
                string name=Convert.ToHexString(nonce).ToLowerInvariant();
                using var server=CreateReviewServer(name);
                using var time=new CancellationTokenSource(canonicalMaterialization?15000:7000);
                Span<byte> hello=stackalloc byte[36];
                "TQLS"u8.CopyTo(hello);
                Encoding.ASCII.GetBytes(name.AsSpan(),hello.Slice(4));
                report.Write(hello); report.Flush();
                server.WaitForConnectionAsync(time.Token).GetAwaiter().GetResult();
                // Imported SafePipeHandle starts with a cached Byte mode in
                // PipeStream. Query the kernel mode before IsMessageComplete.
                if(server.ReadMode!=PipeTransmissionMode.Message) throw new IOException("Wrong review server read mode");

                // Private server's kernel peer is pinned before any numerical
                // capability values are wrapped or any path is chosen by input.
                phase=12;
                using var client=ReviewPipeClientProbe.Open(server.SafePipeHandle);
                phase=13;
                byte[] intro=ReadReviewMessage(server,28,time.Token);
                if(!intro.AsSpan(0,4).SequenceEqual("TQLP"u8))return Denied();
                int priorLength=ManifestLength(intro,4),nextLength=ManifestLength(intro,8);
                var version=new Version(Part(intro,12),Part(intro,16),Part(intro,20),Part(intro,24));
                byte[] prior=ReadReviewMessage(server,priorLength,time.Token);
                byte[] priorSig=ReadReviewMessage(server,512,time.Token);
                phase=14;
                client.VerifySignedMappedPredecessor(prior,priorSig);
                phase=15;
                byte[] successor=ReadReviewMessage(server,nextLength,time.Token);
                byte[] nextSig=ReadReviewMessage(server,512,time.Token);
                _=Inventory.ReadSignedManagedTransferCatalog(successor,nextSig,version);

                phase=16;
                byte[] claim=ReadReviewMessage(server,96,time.Token);
                if(!claim.AsSpan(0,4).SequenceEqual("TQL1"u8)||
                   BinaryPrimitives.ReadUInt32LittleEndian(claim.AsSpan(4,4))!=client.Pid)
                    return Denied();
                phase=17;
                client.RequireStillAlive();
                using var fixedCaps=ReviewFixedReceivedHandles.TakeFromVerifiedPeer(claim);
                phase=18;
                using(var stage=AcceptReviewOwnerLeaseForStage(server.SafePipeHandle,claim,
                        fixedCaps.All[0],fixedCaps.All[1],fixedCaps.All[2],fixedCaps.All[3],
                        prior,priorSig,successor,nextSig,version,canonicalMaterialization)) {
                    phase=19;
                    stage.CheckLiveOwnerForNextPhase();
                    using var boundedClose=canonicalMaterialization?new CancellationTokenSource(33000):null;
                    if(canonicalMaterialization) {
                        phase=20;
                        var command=ReadReviewMessage(server,37,time.Token);
                        if(!command.AsSpan(0,4).SequenceEqual("TQCN"u8)||command[36]>1)return Denied();
                        var nativeNonce=command.AsSpan(4,32).ToArray();
                        phase=21;
                        var offer=stage.MaterializeCanonical(successor,nextSig,nativeNonce,
                            (digest,index,offset,count)=>RequestCanonicalPart(report,server,digest,index,offset,count,time.Token),
                            time.Token);
                        if(offer.Length!=96||!offer.AsSpan(0,4).SequenceEqual("TQSO"u8))return Denied();
                        // Initial original-pointer snapshot before native parent
                        // resumes the separately owned actual Main candidate.
                        phase=22;
                        using var pointer=command[36]==1?stage.OpenPrivatePointer(nativeNonce):null;
                        phase=23;
                        report.Write(offer);report.Flush();
                        if(pointer!=null) {
                            phase=24;
                            byte[] pointerCommand=ReadReviewMessage(server,88,boundedClose.Token);
                            if(pointerCommand.AsSpan(0,4).SequenceEqual("TQMX"u8)) {
                                pointer.RejectStoppedBeforeFirstSwitch(pointerCommand);
                                report.Write("TQNX"u8);report.Flush();
                            } else {
                                pointer.CommitAfterNativeObservedMain(pointerCommand);
                                report.Write("TQMP"u8);report.Flush();
                                phase=25;
                                pointer.RestoreAfterOwnedProcessStopped(ReadReviewMessage(server,88,boundedClose.Token));
                                report.Write("TQMD"u8);report.Flush();
                            }
                        }
                    } else {
                        report.Write("TQLA"u8);report.Flush(); // empty quarantine only.
                    }
                    phase=26;
                    var closeToken=boundedClose==null?time.Token:boundedClose.Token;
                    if(!ReadReviewMessage(server,4,closeToken).AsSpan().SequenceEqual("TQLC"u8)) return Denied();
                    stage.CheckLiveOwnerForNextPhase();
                } // owner pins and stage capability end before the final ACK
                fixedCaps.Dispose();
                report.Write("TQLE"u8); report.Flush();
                return 0;
            } catch(Exception error) when(error is IOException||error is OperationCanceledException||
                    error is ArgumentException||error is FormatException||error is System.ComponentModel.Win32Exception||
                    error is UnauthorizedAccessException) { return Denied(); }
        }

        private static byte[] RequestCanonicalPart(Stream report,NamedPipeServerStream server,string digest,
                int index,long offset,int count,CancellationToken cancel) {
            if(digest==null||digest.Length!=64||index<0||index>255||offset<0||count<1||count>65536)
                throw new IOException("Malformed owned canonical part demand");
            cancel.ThrowIfCancellationRequested();
            Span<byte> command=stackalloc byte[84];
            "TQDR"u8.CopyTo(command);
            Encoding.ASCII.GetBytes(digest.AsSpan(),command.Slice(4,64));
            BinaryPrimitives.WriteInt32LittleEndian(command.Slice(68,4),index);
            BinaryPrimitives.WriteInt64LittleEndian(command.Slice(72,8),offset);
            BinaryPrimitives.WriteInt32LittleEndian(command.Slice(80,4),count);
            report.Write(command);report.Flush();
            // The parent answers one exact message only; the signed cache
            // port re-verifies complete part and full blob before staging.
            return ReadReviewMessage(server,count,cancel);
        }

        private static int Part(byte[] b,int at) => BinaryPrimitives.ReadInt32LittleEndian(b.AsSpan(at,4));
        private static int ManifestLength(byte[] b,int at) {
            int length=Part(b,at);
            if(length<2||length>8*1024*1024) throw new IOException("Malformed review manifest length");
            return length;
        }
        private static byte[] ReadReviewMessage(NamedPipeServerStream server,int length,CancellationToken cancel) {
            var bytes=new byte[length];
            int offset=0;
            do {
                int got=server.ReadAsync(bytes.AsMemory(offset),cancel).AsTask().GetAwaiter().GetResult();
                if(got<=0) throw new IOException("Review local server EOF");
                offset+=got;
            } while(offset<length&&!server.IsMessageComplete);
            if(offset!=length||!server.IsMessageComplete) throw new IOException("Wrong review message size");
            return bytes;
        }

        private static NamedPipeServerStream CreateReviewServer(string uniqueName) {
            // Fixed inert local basename, first instance only, no remote access,
            // explicit protected DACL current owner + SYSTEM. Never inherit
            // this server handle, and never retry with less isolation.
            IntPtr desc=WindowsManagedCacheStorage.AllocatePrivateWorkspaceDescriptor(false);
            SafePipeHandle pipe=null;
            try {
                var attrs=new ReviewPipeSecurity { Length=Marshal.SizeOf<ReviewPipeSecurity>(),Descriptor=desc,Inherit=0 };
                pipe=CreateNamedPipeW(@"\\.\pipe\trenvoq-owned-lease-review-"+uniqueName,
                    0x40080001u, // FILE_FLAG_OVERLAPPED | FIRST_PIPE_INSTANCE | PIPE_ACCESS_INBOUND
                    0x0eu,       // MESSAGE | READMODE_MESSAGE | REJECT_REMOTE_CLIENTS
                    1,4096,65536,0,ref attrs);
                if(pipe.IsInvalid) throw new IOException("Cannot create private review server");
                var owned=new NamedPipeServerStream(PipeDirection.In,true,false,pipe);
                pipe=null;
                return owned;
            } finally { pipe?.Dispose(); WindowsManagedCacheStorage.FreePrivateWorkspaceDescriptor(desc); }
        }
        [StructLayout(LayoutKind.Sequential)] private struct ReviewPipeSecurity {
            public int Length; public IntPtr Descriptor; public int Inherit;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)]
        private static extern SafePipeHandle CreateNamedPipeW(string name,uint flags,uint mode,uint max,
            uint outSize,uint inSize,uint timeout,ref ReviewPipeSecurity security);

        private sealed class ReviewFixedReceivedHandles : IDisposable {
            internal readonly SafeFileHandle[] All;
            private ReviewFixedReceivedHandles(SafeFileHandle[] all) { All=all; }
            internal static ReviewFixedReceivedHandles TakeFromVerifiedPeer(byte[] claim) {
                var fixedValues=new ulong[4];
                for(int i=0;i<4;i++) {
                    ulong cap=BinaryPrimitives.ReadUInt64LittleEndian(claim.AsSpan(16+i*8,8));
                    if(cap==0||cap>0x7ffffffcu||(cap&3)!=0)throw new IOException("Malformed review handle locator");
                    for(int j=0;j<i;j++)if(cap==fixedValues[j])throw new IOException("Duplicate review handle locator");
                    fixedValues[i]=cap;
                }
                for(int i=80;i<96;i++)if(claim[i]!=0)throw new IOException("Reserved review handle bytes");
                var all=new SafeFileHandle[4];
                // Locator ownership is permitted here only after authenticating
                // the pipe peer's exact mapped, signed executable while live.
                for(int i=0;i<4;i++)all[i]=new SafeFileHandle(new IntPtr((long)fixedValues[i]),true);
                return new ReviewFixedReceivedHandles(all);
            }
            int disposed;
            public void Dispose() {
                if(Interlocked.Exchange(ref disposed,1)==0) Close(new List<SafeFileHandle>(All));
            }
        }

        private sealed class ReviewPipeClientProbe : IDisposable {
            readonly SafePipeHandle endpoint;
            readonly SafeProcessHandle process;
            readonly long birth;
            internal readonly uint Pid;
            private ReviewPipeClientProbe(SafePipeHandle endpoint,SafeProcessHandle process,uint pid,long birth) {
                this.endpoint=endpoint;this.process=process;Pid=pid;this.birth=birth;
            }
            internal static ReviewPipeClientProbe Open(SafePipeHandle server) {
                if(!GetNamedPipeClientProcessId(server,out uint pid)||pid==0)throw new IOException("No review native peer");
                var held=OpenProcess(0x00101000u,false,pid);
                try {
                    if(held.IsInvalid||!GetProcessTimes(held,out long birth,out _,out _,out _)||birth<=0)
                        throw new IOException("Cannot retain native review parent");
                    var result=new ReviewPipeClientProbe(server,held,pid,birth);
                    result.RequireStillAlive();held=null;return result;
                } finally { held?.Dispose(); }
            }
            internal void VerifySignedMappedPredecessor(byte[] raw,byte[] sig) {
                var prior=Inventory.ReadSignedBridge05(raw,sig);
                var mapped=new StringBuilder(32768);
                uint length=(uint)mapped.Capacity;
                if(!QueryFullProcessImageNameW(process,0,mapped,ref length)||length==0||length>=mapped.Capacity)
                    throw new IOException("Cannot pin review parent mapped image");
                string path=mapped.ToString();
                if(!path.StartsWith(@"\\?\",StringComparison.Ordinal))path=@"\\?\"+path;
                if(!path.EndsWith(@"\AuroraFox.exe",StringComparison.Ordinal))
                    throw new IOException("Review parent is not the fixed app image");
                var pins=new List<SafeFileHandle>();
                try {
                    // KeepAt accepts a volume-GUID path. This witness comes from
                    // QueryFullProcessImageNameW and is a DOS path; compare the
                    // retained handle in that same namespace after Inspect.
                    var held=WindowsGenerationStagedAdmission.Open(path,false);
                    pins.Add(held);
                    var id=Inspect(held,false);
                    if(!String.Equals(DosPath(held),path,StringComparison.Ordinal))
                        throw new IOException("Noncanonical review parent image");
                    RequireOnlyUnnamedSourceStream(held);
                    RequireContent(held,id,prior);
                    RequirePeVersion(DosPath(held),new Version(1,5,0,5));
                    RequireStillAlive();
                } finally { Close(pins); }
            }
            internal void RequireStillAlive() {
                if(!GetNamedPipeClientProcessId(endpoint,out uint pid)||pid!=Pid||GetProcessId(process)!=Pid||
                   WaitForSingleObject(process,0)!=0x102||!GetProcessTimes(process,out long now,out _,out _,out _)||now!=birth)
                    throw new IOException("Review native peer left or changed");
            }
            public void Dispose()=>process.Dispose();
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint id);
            [DllImport("kernel32.dll",SetLastError=true)] static extern SafeProcessHandle OpenProcess(uint access,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint id);
            [DllImport("kernel32.dll",SetLastError=true)] static extern uint GetProcessId(SafeProcessHandle process);
            [DllImport("kernel32.dll",SetLastError=true)] static extern uint WaitForSingleObject(SafeProcessHandle process,uint ms);
            [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetProcessTimes(SafeProcessHandle process,out long birth,out long exit,out long kernel,out long user);
            [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)] [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool QueryFullProcessImageNameW(SafeProcessHandle process,uint flags,StringBuilder name,ref uint length);
        }
    }
}
#endif
