using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Identity = TrenvoqGenerationImageFixtureNative;

// Test-only in-process authority. Not a signed, durable readiness protocol.
public sealed class TrenvoqNativeTransactionFixture : IDisposable {
    public const string OldName = "generation-0000000000000005";
    public const string NewName = "generation-0000000000000009";
    private const string Exe = "AuroraFox.exe";
    private static readonly string[] FixedFiles = {Exe, "api/install_api.ps1", "computer/install_computer.ps1"};
    private static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    private readonly string root, store, pointer;
    private readonly FileStream lease;
    private readonly Identity.PathPin rootPin, storePin;
    private Generation previous, candidate;
    private Receipt issued;
    private Identity.SuspendedProbe trial;
    private TrenvoqNativeReadinessFixture pendingReadiness;
    private TrenvoqGodotPreflightNativeFixture pendingGodot;
    private bool committed, rolledBack;
    private readonly List<string> operations = new List<string>();

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool MoveFileExW(string source, string destination, uint flags);

    public sealed class Generation : IDisposable {
        internal readonly string Name, Directory;
        internal readonly Identity.PathPin Dir, Api, Computer;
        internal readonly Identity.PathPin[] Files;
        internal readonly Identity.FileVersionPin Artifact;
        internal Generation(string name, string directory, Identity.PathPin dir, Identity.PathPin api,
            Identity.PathPin computer, Identity.PathPin[] files, Identity.FileVersionPin artifact) {
            Name = name; Directory = directory; Dir = dir; Api = api; Computer = computer; Files = files; Artifact = artifact;
        }
        public string ExecutablePath { get { return Path.Combine(Directory, Exe); } }
        public Identity.PathPin Executable { get { return Files[0]; } }
        public Identity.FileVersionPin ExecutableVersion { get { return Artifact; } }
        public void Dispose() {
            foreach (var f in Files) f.Dispose();
            Computer.Dispose(); Api.Dispose(); Dir.Dispose();
        }
    }

    public sealed class Receipt {
        internal readonly Identity.ImageEvidence Proof;
        internal Receipt(Identity.ImageEvidence proof) { Proof = proof; }
    }

    public TrenvoqNativeTransactionFixture(string scratchRoot) {
        root = Path.GetFullPath(scratchRoot);
        store = Path.Combine(root, ".tq-generations");
        pointer = Path.Combine(root, "active");
        rootPin = Identity.Open(root, true, false);
        try {
            storePin = Identity.Open(store, true, false);
            if (storePin.Key != rootPin.Key + "/.tq-generations" || storePin.Volume != rootPin.Volume)
                throw new IOException("Wrong canonical store");
            // Fixture creates this path fresh and keeps it for the entire transaction.
            lease = new FileStream(Path.Combine(root, "owner.lease"), FileMode.CreateNew,
                FileAccess.ReadWrite, FileShare.None);
            operations.Add("exclusive-lease");
        } catch { if (storePin != null) storePin.Dispose(); rootPin.Dispose(); throw; }
    }

    private void Own() {
        if (lease.SafeFileHandle.IsClosed) throw new IOException("Fixture lease not held");
    }

    public string Current() {
        Own();
        using (var p = Identity.Open(pointer, false, true))
        using (var view = new SafeFileHandle(p.Handle.DangerousGetHandle(), false))
        using (var stream = new FileStream(view, FileAccess.Read))
        using (var reader = new StreamReader(stream, Utf8, false)) {
            stream.Position = 0;
            if (p.Key != rootPin.Key + "/active" || p.Volume != rootPin.Volume || p.Length != 28)
                throw new IOException("Invalid canonical fixture pointer");
            var value = reader.ReadToEnd();
            if (value == OldName + "\n") return OldName;
            if (value == NewName + "\n") return NewName;
            throw new IOException("Unknown fixture pointer");
        }
    }

    public Generation Pin(string name, string[] fixtureHashes) {
        Own();
        if (name != OldName && name != NewName) throw new IOException("Unexpected fixture generation");
        if (fixtureHashes.Length != FixedFiles.Length) throw new IOException("Incomplete fixture catalog");
        var dir = Path.Combine(store, name);
        var parent = Identity.Open(dir, true, false);
        Identity.PathPin api = null, computer = null;
        var files = new List<Identity.PathPin>();
        try {
            api = Identity.Open(Path.Combine(dir,"api"), true, false);
            computer = Identity.Open(Path.Combine(dir,"computer"), true, false);
            if (parent.Key != storePin.Key + "/" + name || api.Key != parent.Key + "/api"
                    || computer.Key != parent.Key + "/computer" || parent.Volume != rootPin.Volume
                    || api.Volume != rootPin.Volume || computer.Volume != rootPin.Volume)
                throw new IOException("Wrong canonical generation ancestry");
            CheckClosed(dir);
            for (int i = 0; i < FixedFiles.Length; ++i) {
                var file = Identity.Open(Path.Combine(dir, FixedFiles[i]), false, true);
                files.Add(file);
                if (file.Key != parent.Key + "/" + FixedFiles[i] || file.Volume != rootPin.Volume
                        || file.Hash != fixtureHashes[i]) throw new IOException("Wrong canonical artifact or digest");
            }
            var image = Identity.PinFixtureArtifact(Path.Combine(dir, Exe), files[0], fixtureHashes[0], files[0].Length);
            return new Generation(name, dir, parent, api, computer, files.ToArray(), image);
        } catch {
            foreach (var f in files) f.Dispose();
            if (computer != null) computer.Dispose();
            if (api != null) api.Dispose();
            parent.Dispose();
            throw;
        }
    }

    private static void CheckClosed(string dir) {
        // No recursive walk through unknown directory entries.
        if (Directory.GetFileSystemEntries(dir).Length != 3 ||
            Directory.GetFileSystemEntries(Path.Combine(dir, "api")).Length != 1 ||
            Directory.GetFileSystemEntries(Path.Combine(dir, "computer")).Length != 1)
            throw new IOException("Managed fixture generation is not closed");
    }

    private static void Reverify(Generation generation) {
        CheckClosed(generation.Directory);
        for (int i = 0; i < FixedFiles.Length; ++i) {
            var held = generation.Files[i];
            using (var now = Identity.Open(Path.Combine(generation.Directory, FixedFiles[i]), false, true)) {
                if (held.Handle.IsClosed || now.Key != held.Key || now.FileId != held.FileId || now.Volume != held.Volume
                        || now.Length != held.Length || now.Hash != held.Hash)
                    throw new IOException("Complete generation did not retain verified identity");
            }
        }
    }

    public Receipt IssueSubstitutedReceipt(Generation old, Generation planned, Identity.SuspendedProbe exactTrial) {
        Own();
        if (issued != null || pendingReadiness != null || pendingGodot != null || Current() != OldName || old.Name != OldName || planned.Name != NewName)
            throw new IOException("Fixture receipt out of sequence");
        Reverify(old); Reverify(planned);
        // Actual native identity is verified; health is substituted because no
        // user-space app code runs in this suspended test fixture.
        var proof = exactTrial.Attest(planned.Executable, planned.Artifact, exactTrial.ProcessId, exactTrial.CreationFileTime);
        previous = old; candidate = planned; trial = exactTrial;
        issued = new Receipt(proof);
        operations.Add("owned-exact-child:fixture-readiness-issued");
        return issued;
    }

    public TrenvoqNativeReadinessFixture BeginObservedFixture(Generation old, Generation planned, bool quiet) {
        return BeginObservedFixture(old, planned, quiet, false);
    }

    public TrenvoqNativeReadinessFixture BeginObservedFixture(Generation old, Generation planned, bool quiet, bool wrongNonce) {
        Own();
        if (issued != null || pendingReadiness != null || pendingGodot != null || Current() != OldName || old.Name != OldName || planned.Name != NewName)
            throw new IOException("Fixture trial out of sequence");
        Reverify(old); Reverify(planned);
        previous = old;
        candidate = planned;
        pendingReadiness = new TrenvoqNativeReadinessFixture(planned.ExecutablePath, planned.Executable, planned.Artifact, quiet, wrongNonce);
        trial = pendingReadiness.Intended;
        return pendingReadiness;
    }

    public void AbandonObservedFixture(TrenvoqNativeReadinessFixture channel) {
        Own();
        if (issued != null || channel == null || !Object.ReferenceEquals(channel, pendingReadiness) || Current() != OldName)
            throw new IOException("Fixture abandon out of sequence");
        channel.Dispose();   // Exact owned fixture remains barred from promotion.
        pendingReadiness = null;
        trial = null;
    }

    public Receipt IssueObservedReceipt(TrenvoqNativeReadinessFixture channel, int timeoutMs) {
        Own();
        if (issued != null || channel == null || !Object.ReferenceEquals(channel, pendingReadiness) || Current() != OldName)
            throw new IOException("Observed readiness out of sequence");
        Reverify(previous); Reverify(candidate);
        var proof = channel.ObserveOnce(timeoutMs);
        issued = new Receipt(proof);
        operations.Add("owned-exact-child:actual-fixture-pipe-readiness");
        return issued;
    }

    public void CommitObservedReceipt(Receipt receipt, TrenvoqNativeReadinessFixture channel) {
        Own();
        if (!Object.ReferenceEquals(channel, pendingReadiness) || channel == null)
            throw new IOException("Readiness channel not owned by this lease");
        Commit(receipt, channel.Intended);
    }

    // Actual Godot inert preflight -> exact same lease/transaction receipt.
    // Product Main and release authority are intentionally not part of this test.
    public TrenvoqGodotPreflightNativeFixture BeginGodotPreflight(
            Generation old, Generation planned, string version, bool silent, string logPath) {
        Own();
        if (issued != null || pendingReadiness != null || pendingGodot != null ||
                Current() != OldName || old.Name != OldName || planned.Name != NewName)
            throw new IOException("Godot inert trial out of sequence");
        Reverify(old); Reverify(planned);
        previous = old;
        candidate = planned;
        pendingGodot = new TrenvoqGodotPreflightNativeFixture(planned.ExecutablePath, planned.Executable,
            planned.Artifact, version, silent, logPath);
        trial = pendingGodot.Intended;
        return pendingGodot;
    }

    public void AbandonGodotPreflight(TrenvoqGodotPreflightNativeFixture channel) {
        Own();
        if (issued != null || channel == null || !Object.ReferenceEquals(channel, pendingGodot) || Current() != OldName)
            throw new IOException("Godot inert abort out of sequence");
        // End only the owned exact fixture child; no file/launcher state changes.
        channel.Dispose();
        pendingGodot = null;
        trial = null;
    }

    public Receipt IssueGodotPreflightReceipt(TrenvoqGodotPreflightNativeFixture channel, int timeoutMs) {
        Own();
        if (issued != null || channel == null || !Object.ReferenceEquals(channel, pendingGodot) || Current() != OldName)
            throw new IOException("Godot inert readiness not owned by this lease");
        Reverify(previous); Reverify(candidate);
        var proof = channel.ObserveOnce(timeoutMs);
        issued = new Receipt(proof);
        operations.Add("owned-exact-child:actual-godot-inert-preflight");
        return issued;
    }

    public void CommitGodotPreflightReceipt(Receipt receipt, TrenvoqGodotPreflightNativeFixture channel) {
        Own();
        if (channel == null || !Object.ReferenceEquals(channel, pendingGodot))
            throw new IOException("Godot inert channel not owned by this lease");
        Commit(receipt, channel.Intended);
    }

    public void Commit(Receipt receipt, Identity.SuspendedProbe claimedChild) {
        Own();
        if (issued == null || !Object.ReferenceEquals(issued, receipt) || !Object.ReferenceEquals(trial, claimedChild)
                || committed || rolledBack)
            throw new IOException("Receipt not issued for this lease and child");
        if (Current() != OldName) throw new IOException("Pointer compare failed");
        Reverify(previous); Reverify(candidate);
        var record = receipt.Proof;
        trial.Attest(candidate.Executable, candidate.Artifact, record.ProcessId, record.CreationFileTime);
        operations.Add("final-complete-and-exact-worker");
        SwitchPointer(OldName, NewName);
        committed = true;
        operations.Add("committed");
    }

    public void RollbackCommittedFixture() {
        Own();
        if (!committed || rolledBack || Current() != NewName) throw new IOException("Rollback out of sequence");
        trial.Dispose(); // Fences only the exact owned fixture handle, not a PID.
        operations.Add("fenced-exact-worker");
        Reverify(previous);
        SwitchPointer(NewName, OldName);
        rolledBack = true;
        operations.Add("restored-exact-previous");
    }

    public string Timeline() { return String.Join(",", operations); }

    private void SwitchPointer(string expected, string next) {
        Own();
        if (Current() != expected) throw new IOException("Pointer compare failed");
        var temporary = Path.Combine(root, "active-stage-" + Guid.NewGuid().ToString("N"));
        var bytes = Utf8.GetBytes(next + "\n");
        using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None,
            4096, FileOptions.WriteThrough)) {
            stream.Write(bytes, 0, bytes.Length);
            stream.Flush(true);
        }
        if (Current() != expected) throw new IOException("Pointer changed before native replacement");
        // Same-directory REPLACE_EXISTING | WRITE_THROUGH; no copy fallback.
        if (!MoveFileExW(temporary, pointer, 9)) throw new Win32Exception(Marshal.GetLastWin32Error());
        if (Current() != next) throw new IOException("Native pointer readback failed");
    }

    public void Dispose() {
        try {
            if (pendingGodot != null) pendingGodot.Dispose();
            else if (pendingReadiness != null) pendingReadiness.Dispose();
            else if (trial != null) trial.Dispose();
        }
        finally { lease.Dispose(); storePin.Dispose(); rootPin.Dispose(); }
    }
}
