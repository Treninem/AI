using System;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Threading;
using System.ComponentModel;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Identity = TrenvoqGenerationImageFixtureNative;

public sealed class TrenvoqNativeReadinessFixture : IDisposable {
    private readonly string name = "trenvoq-ready-" + RandomHex();
    private readonly string nonce = RandomHex();
    private readonly NamedPipeServerStream pipe;
    private readonly Identity.SuspendedProbe intended;
    private readonly Identity.PathPin image;
    private readonly Identity.FileVersionPin version;
    private bool used;

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetNamedPipeClientProcessId(SafePipeHandle handle, out uint pid);

    [StructLayout(LayoutKind.Sequential)]
    private struct SecurityAttributes {
        public uint Size;
        public IntPtr Descriptor;
        public int Inherit;
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string text, uint revision,
        out IntPtr descriptor, out uint size);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafePipeHandle CreateNamedPipeW(string name, uint openMode, uint pipeMode,
        uint maxInstances, uint outBuffer, uint inBuffer, uint timeout, ref SecurityAttributes attributes);

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern IntPtr LocalFree(IntPtr pointer);

    private static NamedPipeServerStream OpenLocalOnly(string pipeName) {
        string sid;
        using (var user = WindowsIdentity.GetCurrent()) sid = user.User.Value;
        IntPtr descriptor; uint size;
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorW("D:P(A;;GA;;;" + sid + ")", 1, out descriptor, out size))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            var sa = new SecurityAttributes { Size = (uint)Marshal.SizeOf(typeof(SecurityAttributes)), Descriptor = descriptor };
            // PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED | FIRST_PIPE_INSTANCE,
            // PIPE_REJECT_REMOTE_CLIENTS; an explicit DACL for this user.
            var h = CreateNamedPipeW(@"\\.\pipe\" + pipeName, 0x40080001, 8, 1, 0, 256, 0, ref sa);
            if (h.IsInvalid) {
                var error = Marshal.GetLastWin32Error();
                h.Dispose();
                throw new Win32Exception(error);
            }
            try { return new NamedPipeServerStream(PipeDirection.In, true, false, h); }
            catch { h.Dispose(); throw; }
        } finally { LocalFree(descriptor); }
    }

    internal TrenvoqNativeReadinessFixture(string path, Identity.PathPin held, Identity.FileVersionPin pin, bool quiet, bool wrongNonce) {
        image = held;
        version = pin;
        // Byte stream, local unique current-user test listener. Its OS-reported
        // client identity, not secrecy of name/nonce, supplies peer binding.
        pipe = OpenLocalOnly(name);
        try {
            var challenge = !wrongNonce ? nonce : (nonce[0] == '0' ? "1" : "0") + nonce.Substring(1);
            intended = Identity.CreateReadinessFixtureProbe(path, held, pin, name, challenge, quiet);
            intended.Attest(held, pin, intended.ProcessId, intended.CreationFileTime);
            intended.ResumeReadinessFixtureOnce();
        } catch { pipe.Dispose(); if (intended != null) intended.Dispose(); throw; }
    }

    internal Identity.SuspendedProbe Intended { get { return intended; } }

    // Negative test only: give the same routing fields and nonce to another
    // owned instance of the same byte-identical image. It still cannot attest.
    public Identity.SuspendedProbe StartWrongFixturePeer(string path, Identity.PathPin held, Identity.FileVersionPin pin) {
        var wrong = Identity.CreateReadinessFixtureProbe(path, held, pin, name, nonce, false);
        try {
            wrong.Attest(held, pin, wrong.ProcessId, wrong.CreationFileTime);
            wrong.ResumeReadinessFixtureOnce();
            return wrong;
        } catch { wrong.Dispose(); throw; }
    }

    internal Identity.ImageEvidence ObserveOnce(int timeoutMs) {
        if (used || timeoutMs < 100 || timeoutMs > 12000) throw new IOException("Invalid or repeated readiness observation");
        used = true;
        using (var timeout = new CancellationTokenSource(timeoutMs)) {
            try {
                pipe.WaitForConnectionAsync(timeout.Token).GetAwaiter().GetResult();
                uint peer;
                if (!GetNamedPipeClientProcessId(pipe.SafePipeHandle, out peer))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if (peer != intended.ProcessId) throw new IOException("Wrong native pipe peer");
                // Validate the retained process instance both before and after the
                // message. A PID-only claim from the child is never accepted.
                var birth = intended.CreationFileTime;
                intended.Attest(image, version, peer, birth);
                var expected = Encoding.ASCII.GetBytes("TQ_READY_1\n" + nonce + "\n" + version.ArtifactVersion + "\n");
                var buf = new byte[expected.Length];  // Fixed single-use frame.
                int off = 0;
                while (off < buf.Length) {
                    var n = pipe.ReadAsync(buf, off, buf.Length - off, timeout.Token).GetAwaiter().GetResult();
                    if (n == 0) break;
                    off += n;
                }
                if (off != expected.Length) throw new IOException("Invalid readiness frame size");
                for (int i = 0; i < expected.Length; ++i)
                    if (buf[i] != expected[i]) throw new IOException("Wrong readiness nonce or version");
                return intended.Attest(image, version, peer, birth);
            } catch (OperationCanceledException) {
                throw new TimeoutException("Fixture child did not report readiness");
            }
        }
    }

    public void Dispose() {
        try { pipe.Dispose(); } finally { intended.Dispose(); }
    }

    private static string RandomHex() {
        var bytes = new byte[16];
        using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(bytes);
        return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
    }
}
