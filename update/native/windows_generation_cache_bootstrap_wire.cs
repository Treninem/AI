using System;
using System.Buffers.Binary;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace Trenvoq.Update.Native {
    // Syntax only: PID, birth, and remote-handle values are locators, not
    // authority. Never construct or close a SafeHandle based on this type.
    internal sealed class OwnedCacheBootstrapWire {
        internal const int HeaderBytes=112,SignatureBytes=512;
        internal enum Slot { Install, Image, Peer, ReadOnlyWorkspace, HelperParent, HelperImage, OriginalLease, Count }
        internal readonly uint OwnerPid;
        internal readonly ulong OwnerBirth;
        internal readonly string IssuanceLeaf;
        internal readonly ulong[] Locators;
        internal readonly byte[][] Envelopes,Signatures;
        private OwnedCacheBootstrapWire(uint pid,ulong birth,string leaf,ulong[] locators,byte[][] env,byte[][] sig) {
            OwnerPid=pid;OwnerBirth=birth;IssuanceLeaf=leaf;Locators=locators;Envelopes=env;Signatures=sig;
        }
        internal static async Task<OwnedCacheBootstrapWire> ReadOne(Stream input,CancellationToken cancel) {
            if(input==null||!input.CanRead)throw new IOException("Missing private control input");
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
            timeout.CancelAfter(TimeSpan.FromSeconds(10));
            var h=new byte[HeaderBytes];
            await input.ReadExactlyAsync(h,timeout.Token).ConfigureAwait(false);
            if(!h.AsSpan(0,4).SequenceEqual("TQB3"u8)||U32(h,4)!=0||U32(h,12)!=0||U32(h,92)!=0)
                throw new IOException("Unexpected control type or reserved field");
            uint pid=U32(h,8);
            ulong birth=U64(h,16);
            if(pid==0||birth==0)throw new IOException("Missing owner locator");
            var locators=new ulong[(int)Slot.Count];
            for(int i=0;i<locators.Length;i++) {
                ulong x=U64(h,24+8*i);
                if(x<4||x>long.MaxValue||(x&3)!=0||Array.IndexOf(locators,x)>=0)
                    throw new IOException("Invalid fixed handle locator");
                locators[i]=x;
            }
            var lengths=new int[3];
            for(int i=0;i<lengths.Length;i++) {
                uint x=U32(h,80+4*i);
                if(x<2||x>(i==2?16384u:8u*1024u*1024u))
                    throw new IOException("Control envelope exceeds bound");
                lengths[i]=(int)x;
            }
            var route=Convert.ToHexString(h.AsSpan(96,16)).ToLowerInvariant();
            if(route=="00000000000000000000000000000000")
                throw new IOException("Missing control route");
            var env=new byte[3][];
            var sig=new byte[3][];
            for(int i=0;i<env.Length;i++) {
                env[i]=new byte[lengths[i]];
                await input.ReadExactlyAsync(env[i],timeout.Token).ConfigureAwait(false);
                sig[i]=new byte[SignatureBytes];
                await input.ReadExactlyAsync(sig[i],timeout.Token).ConfigureAwait(false);
            }
            if(await input.ReadAsync(new byte[1],timeout.Token).ConfigureAwait(false)!=0)
                throw new IOException("Unexpected trailing control fields");
            timeout.Token.ThrowIfCancellationRequested();
            return new OwnedCacheBootstrapWire(pid,birth,"trenvoq-owned-cache-"+route,locators,env,sig);
        }
        private static uint U32(byte[] h,int i)=>BinaryPrimitives.ReadUInt32LittleEndian(h.AsSpan(i));
        private static ulong U64(byte[] h,int i)=>BinaryPrimitives.ReadUInt64LittleEndian(h.AsSpan(i));
    }
}
