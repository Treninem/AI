// Link into external disposable fixture apphosts only, never product.
using System;
using System.Buffers.Binary;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;

namespace Trenvoq.Tests {
    internal static class ExternalCustodyFixtureChannels {
        const int SigLength=512, TargetLimit=8*1024*1024, BundleLimit=16384;
        const int HeaderSize=64;
        static readonly string Prefix="tq-custody-";
        internal const byte HelloAccepted=0x31, OwnerStoppedDenied=0x32, QueryAfterStop=0x33;

        // A random routing name only; no owner or release authority.
        internal static string Name(string nonce,string purpose) {
            if(nonce==null||nonce.Length!=32||(purpose!="owner"&&purpose!="control"))
                throw new IOException("Malformed fixture channel");
            foreach(var ch in nonce) if(!(ch>='0'&&ch<='9'||ch>='a'&&ch<='f'))
                throw new IOException("Malformed fixture nonce");
            return Prefix+nonce+"-"+purpose;
        }

        internal static NamedPipeServerStream NewServer(string nonce,string purpose) =>
            new NamedPipeServerStream(Name(nonce,purpose),PipeDirection.InOut,1,PipeTransmissionMode.Byte,
                PipeOptions.Asynchronous|PipeOptions.CurrentUserOnly);

        internal static NamedPipeClientStream NewClient(string nonce,string purpose) =>
            new NamedPipeClientStream(".",Name(nonce,purpose),PipeDirection.InOut,
                PipeOptions.Asynchronous|PipeOptions.CurrentUserOnly);

        internal static void RequireExactClient(NamedPipeServerStream server,uint expectedPid) {
            if(!OperatingSystem.IsWindows()||expectedPid==0||!server.IsConnected||
                    !GetNamedPipeClientProcessId(server.SafePipeHandle,out uint pid)||pid!=expectedPid)
                throw new IOException("Unverified fixture control peer");
        }
        internal static void RequireExactServer(NamedPipeClientStream client,uint expectedPid) {
            if(!OperatingSystem.IsWindows()||expectedPid==0||!client.IsConnected||
                    !GetNamedPipeServerProcessId(client.SafePipeHandle,out uint pid)||pid!=expectedPid)
                throw new IOException("Unverified fixture control server");
        }

        internal sealed record Bootstrap(uint Owner,ulong Born,ulong[] Pins,byte[][] Envelopes,Version Target);
        // BRIDGE, TARGET, BUNDLE with signatures interleaved. Handle numbers
        // are locators sent after actual DuplicateHandle into exact verifier.
        private static void Validate(Bootstrap b) {
            if(b==null||b.Owner==0||b.Born==0||b.Pins==null||b.Pins.Length!=5||
                    b.Envelopes==null||b.Envelopes.Length!=6||b.Target==null||b.Target<=new Version(1,5,0,5)||
                    b.Target.Revision<0)
                throw new IOException("Invalid fixture bootstrap");
            for(int i=0;i<5;i++){
                ulong p=b.Pins[i];
                if(p==0||p>uint.MaxValue||(p&3)!=0) throw new IOException("Malformed fixture locator");
                for(int j=0;j<i;j++) if(p==b.Pins[j]) throw new IOException("Duplicate fixture locator");
            }
            for(int i=0;i<6;i++) DemandLength(i,b.Envelopes[i]?.Length??0);
        }
        static void DemandLength(int i,int length) {
            if((i&1)==1?length!=SigLength:length<1||length>(i==4?BundleLimit:TargetLimit))
                throw new IOException("Malformed fixture envelope bounds");
        }
        internal static async Task Send(Stream stream,Bootstrap b,CancellationToken cancel) {
            Validate(b);
            byte[] h=new byte[HeaderSize];
            "TQHF"u8.CopyTo(h);
            BinaryPrimitives.WriteUInt32LittleEndian(h.AsSpan(4),b.Owner);
            BinaryPrimitives.WriteUInt64LittleEndian(h.AsSpan(8),b.Born);
            for(int i=0;i<5;i++) BinaryPrimitives.WriteUInt64LittleEndian(h.AsSpan(16+8*i),b.Pins[i]);
            // Fixed fixture release shape 1.5.x.y (no variable text).
            if(b.Target.Major!=1||b.Target.Minor!=5)throw new IOException("Unexpected fixture proof series");
            BinaryPrimitives.WriteInt32LittleEndian(h.AsSpan(56),b.Target.Build);
            BinaryPrimitives.WriteInt32LittleEndian(h.AsSpan(60),b.Target.Revision);
            await stream.WriteAsync(h,cancel).ConfigureAwait(false);
            byte[] n=new byte[4];
            for(int i=0;i<6;i++){
                BinaryPrimitives.WriteInt32LittleEndian(n,b.Envelopes[i].Length);
                await stream.WriteAsync(n,cancel).ConfigureAwait(false);
                await stream.WriteAsync(b.Envelopes[i],cancel).ConfigureAwait(false);
            }
            await stream.FlushAsync(cancel).ConfigureAwait(false);
        }
        internal static async Task<Bootstrap> Receive(Stream stream,CancellationToken cancel) {
            byte[] h=new byte[HeaderSize];
            await stream.ReadExactlyAsync(h,cancel).ConfigureAwait(false);
            if(!h.AsSpan(0,4).SequenceEqual("TQHF"u8)) throw new IOException("Unrecognized fixture frame");
            int build=BinaryPrimitives.ReadInt32LittleEndian(h.AsSpan(56)), rev=BinaryPrimitives.ReadInt32LittleEndian(h.AsSpan(60));
            if(build<0||rev<0) throw new IOException("Invalid fixture version");
            ulong[] p=new ulong[5];
            for(int i=0;i<p.Length;i++) p[i]=BinaryPrimitives.ReadUInt64LittleEndian(h.AsSpan(16+8*i));
            byte[] n=new byte[4]; byte[][] envelopes=new byte[6][];
            for(int i=0;i<6;i++){
                await stream.ReadExactlyAsync(n,cancel).ConfigureAwait(false);
                int length=BinaryPrimitives.ReadInt32LittleEndian(n);
                DemandLength(i,length);
                envelopes[i]=new byte[length];
                await stream.ReadExactlyAsync(envelopes[i],cancel).ConfigureAwait(false);
            }
            var b=new Bootstrap(BinaryPrimitives.ReadUInt32LittleEndian(h.AsSpan(4)),
                BinaryPrimitives.ReadUInt64LittleEndian(h.AsSpan(8)),p,envelopes,new Version(1,5,build,rev));
            Validate(b);
            return b;
        }

        internal static async Task Expect(Stream stream,byte expected,CancellationToken stop) {
            byte[] b=new byte[1];
            await stream.ReadExactlyAsync(b,stop).ConfigureAwait(false);
            if(b[0]!=expected) throw new IOException("Unexpected fixture phase");
        }

        [DllImport("kernel32.dll", ExactSpelling=true,SetLastError=true)]
        [return:MarshalAs(UnmanagedType.Bool)]
        static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint pid);
        [DllImport("kernel32.dll", ExactSpelling=true,SetLastError=true)]
        [return:MarshalAs(UnmanagedType.Bool)]
        static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe,out uint pid);
    }
}
