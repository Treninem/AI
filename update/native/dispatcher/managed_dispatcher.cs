using System;
using System.Buffers.Binary;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using Trenvoq.Update.Native;

namespace Trenvoq.Update.Dispatcher {
    // Diagnostic inventory-only dispatcher. Never opens a path from the wire,
    // makes an update decision, or starts a process. Not wired to the product.
    public static class ManagedDispatcher {
        private const int HeaderBytes = 32;
        private const int MaxManifest = 8 * 1024 * 1024;
        private const int SignatureBytes = 512;
        private static readonly byte[] RequestMagic = Encoding.ASCII.GetBytes("TQD1");
        private static readonly byte[] ReplyMagic = Encoding.ASCII.GetBytes("TQR1");

        private enum Verdict : uint {
            Malformed = 1,
            InventoryRejected = 2,
            SignedInventoryParsedOnly = 3,
        }

#if TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
        // Separate disposable apphost compilation unit only. No argv,
        // environment, fallback protocol, product activation or readiness.
        public static int Main() {
            try {
                using var lifetime=new System.Threading.CancellationTokenSource(TimeSpan.FromSeconds(15));
                using var input=Console.OpenStandardInput();
                using var verified=WindowsGenerationStagedAdmission.VerifiedRetainedCachePeer
                    .CompleteOwnedBootstrapFromControl(input,lifetime.Token).GetAwaiter().GetResult();
                // Do not race the parent's post-ACK liveness check. The
                // owner Job is the primary kill/cleanup boundary; this
                // diagnostic child also has a strict independent limit.
                while(!lifetime.IsCancellationRequested) {
                    verified.RequireIssuedAndStillLive();
                    System.Threading.Thread.Sleep(25);
                }
                return 0;
            } catch(IOException) { return 1; }
              catch(UnauthorizedAccessException) { return 1; }
              catch(OperationCanceledException) { return 1; }
        }
#else
        public static int Main() => RunOwnedEntry(Console.OpenStandardInput(), Console.OpenStandardOutput());
#endif

        public static int RunOwnedEntry(Stream request,Stream response) {
            Span<byte> magic=stackalloc byte[4];
            try { request.ReadExactly(magic); }
            catch(IOException) { return EmitOne(response,Verdict.Malformed); }
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
            if(magic.SequenceEqual("TQLG"u8)) return WindowsGenerationStagedAdmission.ServeOwnedReviewLease(request,response,true);
            if(magic.SequenceEqual("TQL0"u8)) return WindowsGenerationStagedAdmission.ServeOwnedReviewLease(request,response);
#endif
            if(magic.SequenceEqual("TQP2"u8)) return ServePrivateSession(request,response);
            return EmitOne(response,ReadRequest(request,magic));
        }

        // Diagnostic transport only. No path, cache operation or grant.
        private static int ServePrivateSession(Stream input,Stream output) {
            try {
                Span<byte> bootstrap=stackalloc byte[36];
                input.ReadExactly(bootstrap);
                int length=BinaryPrimitives.ReadInt32LittleEndian(bootstrap);
                var nonce=bootstrap.Slice(4);
                if(length<HeaderBytes+2+SignatureBytes || length>HeaderBytes+MaxManifest+SignatureBytes)
                    return 1;
                byte[] original=new byte[length];
                input.ReadExactly(original);
                if(Word(original,4)!=2) return 1;
                byte[] binding=SHA256.HashData(original);
                Verdict verdict;
                using(var exact=new MemoryStream(original,false)) verdict=ReadRequest(exact);
                SessionReply(output,0,0,(uint)verdict,nonce,binding);
                if(verdict!=Verdict.SignedInventoryParsedOnly) return 0;
                Span<byte> command=stackalloc byte[76];
                for(uint sequence=1;sequence<=4;++sequence) {
                    input.ReadExactly(command);
                    uint operation=Word(command,8);
                    if(!command.Slice(0,4).SequenceEqual("TQC2"u8) || Word(command,4)!=sequence ||
                            !CryptographicOperations.FixedTimeEquals(command.Slice(12,32),nonce) ||
                            !CryptographicOperations.FixedTimeEquals(command.Slice(44,32),binding))
                        return 1;
                    if(operation==2 && sequence>=2) {
                        if(input.ReadByte()!=-1) return 1;
                        SessionReply(output,sequence,2,3,nonce,binding);
                        return 0;
                    }
                    if(operation!=1 || sequence==4) return 1;
                    SessionReply(output,sequence,1,3,nonce,binding);
                }
                return 1;
            } catch(IOException) { return 1; }
        }

        private static void SessionReply(Stream output,uint sequence,uint operation,uint status,
                ReadOnlySpan<byte> nonce,ReadOnlySpan<byte> binding) {
            Span<byte> message=stackalloc byte[80];
            "TQA2"u8.CopyTo(message);
            BinaryPrimitives.WriteUInt32LittleEndian(message.Slice(4,4),sequence);
            BinaryPrimitives.WriteUInt32LittleEndian(message.Slice(8,4),operation);
            BinaryPrimitives.WriteUInt32LittleEndian(message.Slice(12,4),status);
            nonce.CopyTo(message.Slice(16,32));
            binding.CopyTo(message.Slice(48,32));
            output.Write(message);
            output.Flush();
        }

        // Exactly one request; the authorized parent must close its input pipe
        // and enforce a bounded child lifetime. No persistent state or retries.
        public static int RunOne(Stream request, Stream response) {
            return EmitOne(response,ReadRequest(request));
        }

        private static int EmitOne(Stream response,Verdict verdict) {
            try {
                Span<byte> reply = stackalloc byte[8];
                ReplyMagic.AsSpan().CopyTo(reply);
                BinaryPrimitives.WriteUInt32LittleEndian(reply.Slice(4), (uint)verdict);
                response.Write(reply);
                response.Flush();
                return 0; // It means only that a framed response was emitted.
            } catch (IOException) {
                return 1;
            }
        }

        private static Verdict ReadRequest(Stream request,ReadOnlySpan<byte> prefix=default) {
            Span<byte> header = stackalloc byte[HeaderBytes];
            try {
                prefix.CopyTo(header);
                request.ReadExactly(header.Slice(prefix.Length));
                if (!header.Slice(0,4).SequenceEqual(RequestMagic))
                    return Verdict.Malformed;

                uint operation = Word(header, 4);
                uint rawLength = Word(header, 8);
                uint sigLength = Word(header, 12);
                uint major = Word(header, 16), minor = Word(header, 20);
                uint build = Word(header, 24), revision = Word(header, 28);
                if (rawLength < 2 || rawLength > MaxManifest || sigLength != SignatureBytes)
                    return Verdict.Malformed;

                Version requested = null;
                if (operation == 1) {
                    if ((major | minor | build | revision) != 0)
                        return Verdict.Malformed;
                } else if (operation == 2) {
                    if ((major | minor | build | revision) > 65535)
                        return Verdict.Malformed;
                    requested = new Version((int)major, (int)minor, (int)build, (int)revision);
                } else {
                    return Verdict.Malformed;
                }

                var raw = new byte[(int)rawLength];
                var sig = new byte[SignatureBytes];
                request.ReadExactly(raw);
                request.ReadExactly(sig);
                if (request.ReadByte() != -1) // no appended requests/instructions
                    return Verdict.Malformed;

                try {
                    if (operation == 1)
                        WindowsGenerationSignedInventory.ReadSignedBridge05(raw, sig);
                    else
                        // A request version is a format-consistency input, NOT
                        // trusted latest or authorization. No object escapes.
                        WindowsGenerationSignedInventory.ReadSignedManagedTarget(raw, sig, requested);
                    return Verdict.SignedInventoryParsedOnly;
                } catch (Exception) {
                    // Never propagate manifest paths or backend exception text
                    // across this boundary. All other outcomes are rejection.
                    return Verdict.InventoryRejected;
                }
            } catch (IOException) {
                return Verdict.Malformed;
            }
        }

        private static uint Word(ReadOnlySpan<byte> header, int offset) =>
            BinaryPrimitives.ReadUInt32LittleEndian(header.Slice(offset,4));
    }
}
