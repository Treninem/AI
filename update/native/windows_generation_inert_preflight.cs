// Production native preflight transport. No publisher, profile, pointer, or
// permission changes. A healthy inert observation is not permission to run.
using System;
using System.IO;
using System.Text;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Globalization;
using System.Security.Cryptography;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Trenvoq.Update.Native {
    internal sealed class WindowsGenerationInertPreflight : IDisposable {
        private const string Route = "trenvoq-v2-inert-preflight";
        private const string Protocol = "TQ_INERT_RELEASE_PREFLIGHT_1\n";

        private readonly object sync = new object();
        private readonly TcpListener listener;
        private readonly string nonce;
        private readonly int port;
        private WindowsGenerationTrialContainment trial;
        private bool occupied, observed, disposed;

        internal sealed class InertReadiness {
            internal readonly WindowsGenerationTrialContainment ExactTrial;
            internal readonly uint ProcessId;
            internal readonly long CreationFileTime;
            internal readonly string CanonicalImage;
            internal readonly Version ReleaseVersion;
            internal InertReadiness(WindowsGenerationTrialContainment instance, Version version) {
                ExactTrial = instance; ProcessId = instance.ProcessId; CreationFileTime = instance.CreationFileTime;
                CanonicalImage = instance.CanonicalImage; ReleaseVersion = version;
            }
        }

        internal WindowsGenerationInertPreflight() {
            if (Environment.OSVersion.Platform != PlatformID.Win32NT)
                throw new PlatformNotSupportedException("Windows native generation peer ownership required");
            var bytes = new byte[16];
            using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(bytes);
            nonce = BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
            listener = new TcpListener(IPAddress.Loopback,0);
            try {
                listener.ExclusiveAddressUse = true;
                listener.Start(1);
                port = ((IPEndPoint)listener.LocalEndpoint).Port;
                if (port < 1024) throw new IOException("Unexpected loopback port");
            } catch { listener.Stop(); throw; }
        }

        internal StringBuilder CommandFor(string verifiedPath) {
            lock (sync) {
                if (disposed || occupied) throw new IOException("Inert preflight channel already used");
                occupied = true;
                // Private bounded route only. Command-line knowledge does not
                // prove caller/worker authority. No app/runtime args are forwarded.
                return new StringBuilder("\"" + verifiedPath + "\" --headless --disable-crash-handler -- "
                    + Route + " " + port.ToString(CultureInfo.InvariantCulture) + " " + nonce);
            }
        }

        internal void Bind(WindowsGenerationTrialContainment exactTrial) {
            lock (sync) {
                if (disposed || !occupied || trial != null || exactTrial == null)
                    throw new IOException("Inert readiness route has no unique owned trial");
                trial = exactTrial;
            }
        }

        internal InertReadiness Observe(Version signedVersion, int timeoutMilliseconds) {
            WindowsGenerationTrialContainment exact;
            lock (sync) {
                if (disposed || observed || trial == null) throw new IOException("No fresh owned inert trial");
                // Even a failed observation cannot be retried on this route.
                observed = true;
                exact = trial;
            }
            if (!VersionInBound(signedVersion) || timeoutMilliseconds < 100 || timeoutMilliseconds > 12000)
                throw new IOException("Unbounded inert readiness version or timeout");

            var started = Stopwatch.StartNew();
            using (var peer = AcceptOwned(started,timeoutMilliseconds)) {
                var ours = (IPEndPoint)peer.LocalEndPoint;
                var theirs = (IPEndPoint)peer.RemoteEndPoint;
                uint owner = NativePeerOwner(ours,theirs);
                if (owner != exact.ProcessId) throw new IOException("Foreign TCP readiness peer");
                // File is still pinned by the same native job and its update lease.
                exact.ReverifyInertObservation(owner,exact.CreationFileTime,signedVersion);
                var expected = Encoding.ASCII.GetBytes(Protocol + nonce + "\n" + signedVersion.ToString() + "\n");
                var frame = new byte[expected.Length];
                for (int read = 0; read < frame.Length;) {
                    peer.ReceiveTimeout = Remaining(started,timeoutMilliseconds);
                    int n = peer.Receive(frame,read,frame.Length-read,SocketFlags.None);
                    if (n == 0) throw new IOException("Short inert readiness message");
                    read += n;
                }
                for (int i = 0; i < frame.Length; ++i)
                    if (frame[i] != expected[i]) throw new IOException("Wrong inert readiness nonce, version, or status");
                if (peer.Available != 0 || NativePeerOwner(ours,theirs) != owner)
                    throw new IOException("Invalid or changed readiness connection");
                exact.ReverifyInertObservation(owner,exact.CreationFileTime,signedVersion);
                Remaining(started,timeoutMilliseconds);
                return new InertReadiness(exact,signedVersion);
            }
        }

        private Socket AcceptOwned(Stopwatch started, int timeout) {
            while (true) {
                var wait = Math.Min(50, Remaining(started,timeout));
                // Pending uses the existing bound socket without reapplying listener options.
                if (listener.Pending()) return listener.AcceptSocket();
                System.Threading.Thread.Sleep(wait);
            }
        }

        private static bool VersionInBound(Version v) {
            return v != null && v.Major >= 0 && v.Major <= 65535 && v.Minor >= 0 && v.Minor <= 65535
                && v.Build >= 0 && v.Build <= 65535 && v.Revision >= 0 && v.Revision <= 65535;
        }

        private static int Remaining(Stopwatch elapsed, int total) {
            int remaining = total - (int)elapsed.ElapsedMilliseconds;
            if (remaining <= 0) throw new TimeoutException("Owned generation gave no timely inert readiness");
            return remaining;
        }

        [DllImport("iphlpapi.dll", ExactSpelling = true)]
        private static extern uint GetExtendedTcpTable(IntPtr table, ref uint bytes,
            [MarshalAs(UnmanagedType.Bool)] bool order, uint family, uint tableClass, uint reserved);

        // Query the reciprocal established local tuple, not payload claims or
        // PID supplied by a caller. The shared loopback cannot grant readiness.
        private static uint NativePeerOwner(IPEndPoint server, IPEndPoint child) {
            if (!server.Address.Equals(IPAddress.Loopback) || !child.Address.Equals(IPAddress.Loopback))
                throw new IOException("Non-loopback generation readiness denied");
            uint size = 0;
            uint error = GetExtendedTcpTable(IntPtr.Zero,ref size,false,2,5,0);
            if (error != 122) throw new Win32Exception((int)error);

            for (int attempt = 0; attempt < 4; ++attempt) {
                if (size < 4 || size > 16 * 1024 * 1024) throw new IOException("Invalid native TCP owner table size");
                uint allocated = size;
                var buffer = Marshal.AllocHGlobal((int)allocated);
                try {
                    error = GetExtendedTcpTable(buffer,ref size,false,2,5,0);
                    if (error == 122) continue;
                    if (error != 0) throw new Win32Exception((int)error);
                    if (size > allocated || size < 4) throw new IOException("Invalid native TCP table read size");
                    int rows = Marshal.ReadInt32(buffer);
                    if (rows < 0 || (long)rows * 24 + 4 > size) throw new IOException("Invalid native TCP owner rows");
                    uint owner = 0;
                    for (int i = 0; i < rows; ++i) {
                        var row = IntPtr.Add(buffer,4 + 24 * i);
                        if (Marshal.ReadInt32(row) != 5 || Marshal.ReadInt32(row,4) != 0x0100007f
                                || Marshal.ReadInt32(row,12) != 0x0100007f
                                || NetworkPort(Marshal.ReadInt32(row,8)) != child.Port
                                || NetworkPort(Marshal.ReadInt32(row,16)) != server.Port) continue;
                        if (owner != 0) throw new IOException("Ambiguous native readiness owner");
                        owner = unchecked((uint)Marshal.ReadInt32(row,20));
                    }
                    if (owner == 0) throw new IOException("Native readiness peer owner unavailable");
                    return owner;
                } finally { Marshal.FreeHGlobal(buffer); }
            }
            throw new IOException("Native readiness owner table did not settle");
        }

        private static int NetworkPort(int value) {
            return unchecked((ushort)IPAddress.NetworkToHostOrder(unchecked((short)value)));
        }

        public void Dispose() {
            WindowsGenerationTrialContainment owned;
            lock (sync) {
                if (disposed) return;
                disposed = true;
                owned = trial;
            }
            try { listener.Stop(); }
            finally { if (owned != null) owned.Dispose(); }
        }
    }
}
