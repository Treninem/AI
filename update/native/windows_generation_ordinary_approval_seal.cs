using System;
using System.Buffers.Binary;
using System.IO;
using System.Security.Cryptography;

namespace Trenvoq.Update.Native {
    // Comparison only. A matching byte record is not a native owner. The
    // consumer must obtain this independent record from a protected owned
    // transfer, never from TQB3 or from an environment/argv/IPC argument.
    internal static class WindowsGenerationOrdinaryApprovalSeal {
        internal const int ExchangeBytes=132;
        internal static byte[] ReadAuthenticatedFrame(ReadOnlySpan<byte> frame,ReadOnlySpan<byte> expectedNonce) {
            if(frame.Length!=ExchangeBytes||expectedNonce.Length!=32||
                !frame.Slice(0,4).SequenceEqual("TQEP"u8)||
                !CryptographicOperations.FixedTimeEquals(frame.Slice(4,32),expectedNonce)||
                !frame.Slice(36,4).SequenceEqual("TQE3"u8))
                throw new IOException("Wrong ordinary approval channel frame or nonce");
            return frame.Slice(36,96).ToArray();
        }
        internal static byte[] Confirmation(ReadOnlySpan<byte> approval,ReadOnlySpan<byte> nonce) {
            if(approval.Length!=96||nonce.Length!=32||!approval.Slice(0,4).SequenceEqual("TQE3"u8))
                throw new IOException("Invalid ordinary approval confirmation inputs");
            var answer=new byte[68];
            "TQEA"u8.CopyTo(answer);
            nonce.CopyTo(answer.AsSpan(4,32));
            approval.Slice(64,32).CopyTo(answer.AsSpan(36,32));
            return answer;
        }

        internal static void RequireMatches(ReadOnlySpan<byte> approval,
                WindowsGenerationRetainedMetadataIntake.ExactCatalog catalog) {
            if(catalog==null||approval.Length!=96||!approval.Slice(0,4).SequenceEqual("TQE3"u8))
                throw new IOException("Missing independent ordinary approval seal");
            var version=new Version(BinaryPrimitives.ReadUInt16LittleEndian(approval.Slice(4)),
                    BinaryPrimitives.ReadUInt16LittleEndian(approval.Slice(6)),
                    BinaryPrimitives.ReadUInt16LittleEndian(approval.Slice(8)),
                    BinaryPrimitives.ReadUInt16LittleEndian(approval.Slice(10)));
            if(version!=catalog.TargetVersion||
                    !CryptographicOperations.FixedTimeEquals(approval.Slice(12,20),Convert.FromHexString(catalog.TargetCommit))||
                    !CryptographicOperations.FixedTimeEquals(approval.Slice(32,32),Convert.FromHexString(catalog.TargetManifestSha256))||
                    !CryptographicOperations.FixedTimeEquals(approval.Slice(64,32),HashExactEnvelopes(catalog.SnapshotEnvelopes())))
                throw new IOException("Independent ordinary approval differs from authorized offer");
        }
        internal static byte[] HashExactEnvelopes(byte[][] fields) {
            if(fields==null||fields.Length!=6)throw new IOException("Expected six exact signed metadata fields");
            using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            hash.AppendData("TRENVOQ-ORDINARY-EXPECTED-ENVELOPES-1"u8);
            Span<byte> size=stackalloc byte[4];
            for(int i=0;i<fields.Length;i++) {
                byte[] field=fields[i];
                int limit=i==4?16384:8*1024*1024;
                if(field==null||((i&1)!=0?field.Length!=512:field.Length<2||field.Length>limit))
                    throw new IOException("Approved metadata field is missing or oversized");
                BinaryPrimitives.WriteUInt32LittleEndian(size,(uint)field.Length);
                hash.AppendData(size);
                hash.AppendData(field);
            }
            return hash.GetHashAndReset();
        }
    }
}
