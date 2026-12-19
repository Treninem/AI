using System;
using System.Buffers.Binary;
using System.IO;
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

        public static int Main() => RunOne(Console.OpenStandardInput(), Console.OpenStandardOutput());

        // Exactly one request; the authorized parent must close its input pipe
        // and enforce a bounded child lifetime. No persistent state or retries.
        public static int RunOne(Stream request, Stream response) {
            var verdict = ReadRequest(request);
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

        private static Verdict ReadRequest(Stream request) {
            Span<byte> header = stackalloc byte[HeaderBytes];
            try {
                request.ReadExactly(header);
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
