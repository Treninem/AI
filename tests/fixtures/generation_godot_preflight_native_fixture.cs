using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.ComponentModel;
using System.Text;
using System.Threading;
using System.Security.Cryptography;
using Identity = TrenvoqGenerationImageFixtureNative;

public sealed class TrenvoqGodotPreflightNativeFixture : IDisposable {
    private readonly TcpListener server;
    private readonly Identity.SuspendedProbe child;
    private readonly Identity.PathPin image;
    private readonly Identity.FileVersionPin pin;
    private readonly string version;
    private readonly string nonce;
    private readonly bool productionProtocol;
    private bool used;

    [DllImport("iphlpapi.dll", ExactSpelling = true)]
    private static extern uint GetExtendedTcpTable(IntPtr table, ref uint bytes,
        [MarshalAs(UnmanagedType.Bool)] bool order, uint family, uint tableClass, uint reserved);

    public TrenvoqGodotPreflightNativeFixture(string app, Identity.PathPin held, Identity.FileVersionPin artifact,
            string pinnedProjectVersion, bool silent, string logPath)
        : this(app, held, artifact, pinnedProjectVersion, silent, logPath, false) {}

    public TrenvoqGodotPreflightNativeFixture(string app, Identity.PathPin held, Identity.FileVersionPin artifact,
            string pinnedProjectVersion, bool silent, string logPath, bool productionProtocol) {
        this.productionProtocol = productionProtocol;
        image = held;
        pin = artifact;
        version = pinnedProjectVersion;
        if (pin.ArtifactVersion.ToString() != version)
            throw new IOException("Fixture PE FileVersion did not match test-pinned project version");
        var random = new byte[16];
        using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(random);
        nonce = BitConverter.ToString(random).Replace("-", "").ToLowerInvariant();
        server = new TcpListener(IPAddress.Loopback, 0);
        try {
            server.ExclusiveAddressUse = true;
            server.Start(1);
            var port = ((IPEndPoint)server.LocalEndpoint).Port;
            child = Identity.CreateGodotFixtureProbe(app, image, pin, port, nonce, silent, logPath, productionProtocol);
            child.Attest(image, pin, child.ProcessId, child.CreationFileTime);
            child.ResumeReadinessFixtureOnce();
        } catch { server.Stop(); if (child != null) child.Dispose(); throw; }
    }

    internal Identity.SuspendedProbe Intended { get { return child; } }

    public Identity.ImageEvidence ConfirmStillOwned() {
        return child.Attest(image, pin, child.ProcessId, child.CreationFileTime);
    }

    // Negative peer has exact test routing fields, but not the owned identity.
    public TcpClient ConnectWrongPeerFixture() {
        var impostor = new TcpClient(AddressFamily.InterNetwork);
        try {
            impostor.Connect(IPAddress.Loopback, ((IPEndPoint)server.LocalEndpoint).Port);
            var validFrame = Frame();
            impostor.GetStream().Write(validFrame, 0, validFrame.Length);
            return impostor;
        } catch { impostor.Dispose(); throw; }
    }

    private byte[] Frame() { return Encoding.ASCII.GetBytes((productionProtocol ? "TQ_INERT_RELEASE_PREFLIGHT_1\n" : "TQ_GODOT_PARKED_1\n") + nonce + "\n" + version + "\n"); }

    public uint AwaitInertExit(uint milliseconds) {
        if (!productionProtocol) throw new IOException("Natural exit probe only applies to production inert child");
        return child.FixtureExitCodeWhenExited(milliseconds);
    }

    public Identity.ImageEvidence ObserveOnce(int timeoutMs) {
        if (used || timeoutMs < 100 || timeoutMs > 20000) throw new IOException("Invalid or repeated fixture observation");
        used = true;
        using (var timeout = new CancellationTokenSource(timeoutMs)) {
            try {
                using (var peer = server.AcceptTcpClientAsync(timeout.Token).GetAwaiter().GetResult()) {
                    var mine = (IPEndPoint)peer.Client.LocalEndPoint;
                    var theirs = (IPEndPoint)peer.Client.RemoteEndPoint;
                    var owner = PeerOwner(mine, theirs);
                    if (owner != child.ProcessId) throw new IOException("Wrong native Godot loopback peer");
                    var birth = child.CreationFileTime;
                    child.Attest(image, pin, owner, birth);
                    var want = Frame();
                    var got = new byte[want.Length];
                    int off = 0;
                    while (off < got.Length) {
                        var n = peer.GetStream().ReadAsync(got, off, got.Length - off, timeout.Token).GetAwaiter().GetResult();
                        if (n == 0) throw new IOException("Incomplete native Godot preflight frame");
                        off += n;
                    }
                    for (int i = 0; i < want.Length; ++i)
                        if (want[i] != got[i]) throw new IOException("Wrong native Godot nonce, version, or preflight status");
                    if (PeerOwner(mine, theirs) != owner) throw new IOException("Loopback peer changed during native preflight");
                    return child.Attest(image, pin, owner, birth);
                }
            } catch (OperationCanceledException) {
                throw new TimeoutException("Owned Godot fixture did not report inert preflight");
            }
        }
    }

    private static uint PeerOwner(IPEndPoint server, IPEndPoint child) {
        if (!server.Address.Equals(IPAddress.Loopback) || !child.Address.Equals(IPAddress.Loopback))
            throw new IOException("Fixture endpoint not IPv4 loopback");
        // MIB_TCPTABLE_OWNER_PID for IPv4, TCP_TABLE_OWNER_PID_ALL.
        uint size = 0;
        var error = GetExtendedTcpTable(IntPtr.Zero, ref size, false, 2, 5, 0);
        if (error != 122) throw new Win32Exception((int)error);
        for (int retry = 0; retry < 4; ++retry) {
            if (size < 4 || size > 16 * 1024 * 1024) throw new IOException("Unexpected native TCP table size");
            var buffer = Marshal.AllocHGlobal((int)size);
            try {
                error = GetExtendedTcpTable(buffer, ref size, false, 2, 5, 0);
                if (error == 122) continue;
                if (error != 0) throw new Win32Exception((int)error);
                int rows = Marshal.ReadInt32(buffer);
                if (rows < 0 || (long)rows * 24 + 4 > size) throw new IOException("Invalid native TCP owner table row count");
                uint owner = 0;
                for (int i = 0; i < rows; ++i) {
                    var row = IntPtr.Add(buffer, 4 + 24 * i);
                    if (Marshal.ReadInt32(row) != 5 || Marshal.ReadInt32(row, 4) != 0x0100007f
                            || Marshal.ReadInt32(row, 12) != 0x0100007f
                            || NetworkPort(Marshal.ReadInt32(row, 8)) != child.Port
                            || NetworkPort(Marshal.ReadInt32(row, 16)) != server.Port)
                        continue;
                    if (owner != 0) throw new IOException("Ambiguous native TCP owner");
                    owner = unchecked((uint)Marshal.ReadInt32(row, 20));
                }
                if (owner == 0) throw new IOException("Native TCP peer owner unavailable");
                return owner;
            } finally { Marshal.FreeHGlobal(buffer); }
        }
        throw new IOException("Native TCP owner table changed repeatedly");
    }

    private static int NetworkPort(int value) {
        return unchecked((ushort)IPAddress.NetworkToHostOrder(unchecked((short)value)));
    }

    public void Dispose() {
        try { server.Stop(); } finally { child.Dispose(); }
    }
}
