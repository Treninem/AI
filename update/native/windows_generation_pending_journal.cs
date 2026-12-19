using System;
using System.IO;
using System.Text;
using System.Linq;
using System.Globalization;
using System.ComponentModel;
using System.Security.Cryptography;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        // First-bridge pending journal only. In this generation the stable
        // root remains authoritative and an active pointer must be absent.
        // No recovery outcome here can admit Main, select or promote a slot.
        internal enum PendingRecovery { NoPending, NeedsFreshInertRun, Hold }
        private const string PendingFile = "pending.v2";
        private const string Header = "TQ_PENDING_GENERATION_V2\n";
        private const int PendingLimit = 256;
        private static readonly UTF8Encoding JournalEncoding = new UTF8Encoding(false,true);

        // These paths come from the already-signed, handle-bound stage. The
        // root pin is the first retained handle in OpenFirstFromBridge.
        private string PendingStore { get { return generation.Substring(0,generation.LastIndexOf('\\')); } }
        private string PendingPath { get { return PendingStore + "\\" + PendingFile; } }
        private string ActivePath { get { return Inspect(pins[0],true).Path + "\\active"; } }

        internal PendingRecovery RecoverInertPending() {
            lock (sync) {
                try {
                    if (disposed || externalInertOnly || ActiveExists()) return PendingRecovery.Hold;
                    RequireExclusive(Inspect(heldLease,false).Path);
                    var current = ReadPending();
                    return current == null ? PendingRecovery.NoPending : PendingRecovery.NeedsFreshInertRun;
                } catch (IOException) { return PendingRecovery.Hold; }
                  catch (Win32Exception) { return PendingRecovery.Hold; }
                  catch (UnauthorizedAccessException) { return PendingRecovery.Hold; }
                  catch (DecoderFallbackException) { return PendingRecovery.Hold; }
            }
        }

        // Useful after staging or to checkpoint before calling the contained
        // trial. Reopening with the same signed and pinned stage after a crash
        // only permits a fresh inert run, not reuse of any prior readiness.
        internal void CheckpointInertPending() {
            lock (sync) {
                if (disposed || allocated) throw new IOException("No unused staged admission for pending recovery");
                StartPending();
            }
        }

        internal InertCompletion RunInertJournaled(SafeFileHandle nativeEmptyScratch,int timeoutMs) {
            lock (sync) {
                if (disposed || allocated) throw new IOException("No unused staged admission for journaled inert run");
                var started = StartPending();
                var observed = RunOwnedInert(nativeEmptyScratch,timeoutMs);
                if (observed.ManifestSha256 != target.ManifestSha256 || observed.ReleaseVersion != target.Version ||
                        observed.CreationFileTime <= 0 || observed.ProcessId == 0 ||
                        observed.CanonicalImage != PathFor(generation,Inventory.App))
                    throw new IOException("Owned inert completion disagrees with durable pending stage");
                WritePending(started,Serialize(started.Nonce,"inert-observed"));
                return observed;
            }
        }

        private sealed class PendingRecord {
            internal readonly string Exact, Nonce;
            internal readonly FileIdentity Identity;
            internal PendingRecord(string exact,string nonce,FileIdentity identity) {
                Exact = exact; Nonce = nonce; Identity = identity;
            }
        }

        private PendingRecord StartPending() {
            if(externalInertOnly) throw new IOException("External inert proof cannot request the legacy journal");
            if (ActiveExists()) throw new IOException("First-bridge pending journal cannot run with an active pointer");
            RequireExclusive(Inspect(heldLease,false).Path);
            var prior = ReadPending(); // validate identity/signatures via this admitted capability first
            var random = new byte[16];
            using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(random);
            var next = Inventory.Hex(random);
            return WritePending(prior,Serialize(next,"prepared"));
        }

        private string SnapshotBinding() {
            var text = new StringBuilder("trenvoq-managed-pending-stage-v2\n");
            AddIdentity(text,Inspect(pins[0],true));
            AddIdentity(text,Inspect(pins[1],false)); // signed installed .05 source anchor
            AddIdentity(text,Inspect(heldDirectory,true));
            for (int i=0;i<heldFiles.Length;++i) {
                var current = Inspect(heldFiles[i],false);
                if (!heldIdentities[i].Same(current))
                    throw new IOException("Pending stage identity changed");
                AddIdentity(text,current);
                text.Append(target.At(i).Sha256).Append('\n');
            }
            text.Append(target.ManifestSha256).Append('\n').Append(target.Commit).Append('\n')
                .Append(target.Version).Append('\n');
            // A digest binds immutable stage identity; it is not a MAC and
            // never grants local or remote authority to a file's phase label.
            return Inventory.Hex(SHA256.HashData(JournalEncoding.GetBytes(text.ToString())));
        }

        private static void AddIdentity(StringBuilder text,FileIdentity f) {
            text.Append(f.Path).Append('\t').Append(f.Volume.ToString("x8",CultureInfo.InvariantCulture))
                .Append(':').Append(f.IdHigh.ToString("x8",CultureInfo.InvariantCulture))
                .Append(f.IdLow.ToString("x8",CultureInfo.InvariantCulture)).Append(':')
                .Append(f.Length.ToString(CultureInfo.InvariantCulture)).Append('\n');
        }

        private string Serialize(string nonce,string phase) {
            return Header + target.Version + "\n" + SnapshotBinding() + "\n" + nonce + "\n" + phase + "\n";
        }

        private PendingRecord ReadPending() {
            using (var h = OptionalPlain(PendingPath)) {
                if (h == null) return null;
                var file = Inspect(h,false);
                if (file.Path != PendingPath || file.Length <= 0 || file.Length > PendingLimit)
                    throw new IOException("Pending record path or length not permitted");
                string exact;
                using (var view = new SafeFileHandle(h.DangerousGetHandle(),false))
                using (var input = new FileStream(view,FileAccess.Read)) {
                    var bytes = new byte[(int)file.Length];
                    for (int read=0;read<bytes.Length;) {
                        int n = input.Read(bytes,read,bytes.Length-read);
                        if (n == 0) throw new IOException("Incomplete pending record");
                        read += n;
                    }
                    if (input.ReadByte() != -1) throw new IOException("Pending record changed size");
                    exact = JournalEncoding.GetString(bytes);
                }
                var rows = exact.Split('\n');
                if (rows.Length != 6 || rows[3].Length != 32 || rows[3].Any(c => !IsLowerHex(c)) ||
                        (rows[4] != "prepared" && rows[4] != "inert-observed") ||
                        exact != Serialize(rows[3],rows[4]) || !file.Same(Inspect(h,false)))
                    throw new IOException("Pending record does not match the live admitted stage");
                return new PendingRecord(exact,rows[3],file);
            }
        }

        private static bool IsLowerHex(char c) {
            return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
        }

        private PendingRecord WritePending(PendingRecord expected,string record) {
            if (ActiveExists()) throw new IOException("Active pointer appeared; pending journal will not advance");
            RequireExclusive(Inspect(heldLease,false).Path);
            if (!SamePending(expected,ReadPending())) throw new IOException("Pending compare failed");
            var bytes = JournalEncoding.GetBytes(record);
            if (bytes.Length > PendingLimit) throw new IOException("Oversized pending record");
            var staged = PendingStore + "\\pending-stage-" + Guid.NewGuid().ToString("N");
            // If interrupted, the same-directory staging file is inert;
            // it is never selected by recovery, and is not an active pointer.
            using (var output = new FileStream(staged,FileMode.CreateNew,FileAccess.Write,FileShare.None,
                    4096,FileOptions.WriteThrough)) {
                output.Write(bytes,0,bytes.Length);
                output.Flush(true);
            }
            if (!SamePending(expected,ReadPending()) || ActiveExists())
                throw new IOException("Pending compare failed immediately before replacement");
            const uint writeThrough = 8;
            const uint replaceExisting = 1;
            // Never replace a racing first-install journal. With an existing
            // record the protected native owner lease serializes participants.
            if (!MoveFileExW(staged,PendingPath,writeThrough | (expected == null ? 0u : replaceExisting)))
                throw Win32();
            var committed = ReadPending();
            if (committed == null || committed.Exact != record || ActiveExists())
                throw new IOException("Durable pending readback did not match");
            return committed;
        }

        private static bool SamePending(PendingRecord expected,PendingRecord observed) {
            if (expected == null || observed == null) return expected == null && observed == null;
            return expected.Exact == observed.Exact && expected.Identity.Same(observed.Identity);
        }

        private bool ActiveExists() {
            // Do not read or interpret an active pointer at this first-bridge
            // boundary. A reparse point/directory also counts as present.
            using (var h = OptionalPlain(ActivePath)) return h != null;
        }

        private static SafeFileHandle OptionalPlain(string path) {
            var h = CreateFileW(path,0x80000000,1,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
            if (!h.IsInvalid) return h;
            var failure = Win32();
            h.Dispose();
            if (failure.NativeErrorCode == 2) return null; // no fallback on access, path or sharing errors
            throw failure;
        }

        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        private static extern bool MoveFileExW(string from,string destination,uint flags);
    }
}
