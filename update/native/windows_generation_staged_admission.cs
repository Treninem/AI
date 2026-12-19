using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Diagnostics;
using System.Security.Cryptography;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    // First production v2 stage authority, restricted to an authentic v1 .05
    // installed root. Only a contained inert trial and its pending journal; no
    // profile/model reads, downloads, active-pointer writes or Main admission.
    internal sealed partial class WindowsGenerationStagedAdmission : IDisposable {
        private readonly object sync = new object();
        private readonly List<SafeFileHandle> pins;
        private readonly SafeFileHandle heldLease, heldDirectory;
        private readonly SafeFileHandle[] heldFiles;
        private readonly string generation;
        private readonly Inventory.Target target;
        private readonly bool externalInertOnly;
        private readonly FileIdentity[] heldIdentities;
        private bool disposed, allocated;
        private WindowsGenerationTrialContainment ownedTrial;
        private WindowsGenerationInertPreflight armedRoute;
        private bool resumeArmed;

        internal Version TargetVersion { get { return target.Version; } }
        internal string SignedManifestSha256 { get { return target.ManifestSha256; } }
        internal string SignedTargetCommit { get { return target.Commit; } }

        private WindowsGenerationStagedAdmission(List<SafeFileHandle> owned,SafeFileHandle lease,SafeFileHandle stage,
                SafeFileHandle[] files,FileIdentity[] identities,string path,Inventory.Target selected,bool externalOnly=false) {
            pins = owned; heldLease = lease; heldDirectory = stage; heldFiles = files;
            heldIdentities = identities; generation = path; target = selected; externalInertOnly=externalOnly;
        }

        // The native installer must already own the protected installation
        // ancestry and exact exclusive update lease across staging. All bytes
        // are independently signature-checked here; no caller Boolean grants
        // trust. checkedLatest is only an additional equality constraint;
        // it does not turn a signature into independent freshness evidence.
        internal static WindowsGenerationStagedAdmission OpenFirstFromBridge(SafeFileHandle nativeInstallRoot,
                SafeFileHandle nativeInstalledImage,SafeFileHandle nativeOwnedLease,string generationName,
                byte[] predecessorRaw,byte[] predecessorSignature,byte[] targetRaw,byte[] targetSignature,
                Version checkedLatest) {
            if (Environment.OSVersion.Platform != PlatformID.Win32NT)
                throw new PlatformNotSupportedException("Native NTFS staged admission requires Windows");
            if (!ValidName(generationName)) throw new IOException("Unknown generation slot");
            var previous = Inventory.ReadSignedBridge05(predecessorRaw,predecessorSignature);
            var expected = Inventory.ReadSignedManagedTarget(targetRaw,targetSignature,checkedLatest);
            if (previous.Sha256 == expected.At(0).Sha256)
                throw new IOException("Compatible forward release must change the embedded executable");

            var all = new List<SafeFileHandle>();
            try {
                var root = Retain(all,nativeInstallRoot);
                var installed = Retain(all,nativeInstalledImage);
                var lease = Retain(all,nativeOwnedLease);
                var canonicalRoot = Inspect(root,true).Path;
                var installedObservation = Inspect(installed,false);
                var installExe = canonicalRoot + "\\" + Inventory.App;
                var leaseName = canonicalRoot + "\\owner.lease";
                if (installedObservation.Path != installExe || Inspect(lease,false).Path != leaseName)
                    throw new IOException("Installed executable and lease must be in the exact anchored install root");
                RequireExclusive(leaseName);
                var protectedInstalled = KeepAt(all,installExe,false);
                var protectedObservation = Inspect(protectedInstalled,false);
                if (!protectedObservation.Same(installedObservation))
                    throw new IOException("Installed executable no longer matches the original native anchor");
                RequireContent(protectedInstalled,protectedObservation,previous);
                RequirePeVersion(DosPath(protectedInstalled),new Version(1,5,0,5));

                var storePath = canonicalRoot + "\\.tq-generations";
                var path = storePath + "\\" + generationName;
                KeepAt(all,storePath,true);
                var dir = KeepAt(all,path,true);
                KeepAt(all,path + "\\api",true);
                KeepAt(all,path + "\\computer",true);
                VerifyEntrySet(path);
                var files = new SafeFileHandle[3];
                var identities = new FileIdentity[3];
                for (int i = 0; i < files.Length; ++i) {
                    var row = expected.At(i);
                    files[i] = KeepAt(all,PathFor(path,row.Path),false);
                    identities[i] = Inspect(files[i],false);
                    RequireContent(files[i],identities[i],row);
                }
                RequirePeVersion(DosPath(files[0]),expected.Version);
                VerifyEntrySet(path);
                var result = new WindowsGenerationStagedAdmission(all,lease,dir,files,identities,path,expected);
                all = null;
                return result;
            } finally { if (all != null) Close(all); }
        }

        internal sealed class InertCompletion {
            internal readonly uint ProcessId;
            internal readonly long CreationFileTime;
            internal readonly string CanonicalImage, ManifestSha256;
            internal readonly Version ReleaseVersion;
            internal InertCompletion(WindowsGenerationInertPreflight.InertReadiness ready,string manifest) {
                ProcessId = ready.ProcessId; CreationFileTime = ready.CreationFileTime; CanonicalImage = ready.CanonicalImage;
                ManifestSha256 = manifest; ReleaseVersion = ready.ReleaseVersion;
            }
        }

        // Compatibility with the production containment smoke. A merely
        // prepared process receives no private resume permit.
        internal WindowsGenerationTrialContainment PrepareInertTrial(WindowsGenerationInertPreflight route) {
            lock (sync) { return Prepare(route,null); }
        }

        // Runs only this signed, hash-pinned stage's inert process. The caller
        // supplies a protected empty scratch directory handle, NOT a profile
        // path or inherited environment. Neither the global pointer nor Main
        // can be advanced by the result of this operation.
        internal InertCompletion RunOwnedInert(SafeFileHandle nativeEmptyScratch,int timeoutMs) {
            lock (sync) {
                if (disposed || allocated || timeoutMs < 1000 || timeoutMs > 20000)
                    throw new IOException("No unused signed inert run or bounded deadline");
                var ownedScratch = new List<SafeFileHandle>();
                try {
                    var scratch = Retain(ownedScratch,nativeEmptyScratch);
                    var canonicalScratch = Inspect(scratch,true).Path;
                    if (canonicalScratch != generation + "-inert-profile")
                        throw new IOException("Trial scratch is not the selected private generation sibling");
                    using (var entries = Directory.EnumerateFileSystemEntries(canonicalScratch).GetEnumerator()) {
                        if (entries.MoveNext()) throw new IOException("Trial scratch is not empty");
                    }
                    var isolatedEnv = ProfileEnvironment(DosPath(scratch));
                    using (var route = new WindowsGenerationInertPreflight()) {
                        var elapsed = Stopwatch.StartNew();
                        var trial = Prepare(route,isolatedEnv);
                        armedRoute = route;
                        resumeArmed = true;
                        try {
                            trial.ResumeOwnedInert(this,route);
                            var ready = route.Observe(target.Version,Math.Min(12000,Remaining(elapsed,timeoutMs)));
                            // Actual inert readiness must be followed by the
                            // production Boot HOLD exit, never app execution.
                            if (!Object.ReferenceEquals(ready.ExactTrial,trial) ||
                                    trial.WaitForInertExit((uint)Remaining(elapsed,timeoutMs)) != 78)
                                throw new IOException("Signed inert process did not finish in HOLD");
                            int bounded = 0;
                            RequireNoProfileFiles(canonicalScratch,0,ref bounded);
                            return new InertCompletion(ready,target.ManifestSha256);
                        } finally {
                            resumeArmed = false;
                            armedRoute = null;
                        }
                    } // Close exact owned job/process on success and all denials.
                } finally { Close(ownedScratch); }
            }
        }

        internal void ConsumeResumePermit(WindowsGenerationTrialContainment exact, WindowsGenerationInertPreflight route) {
            lock (sync) {
                if (disposed || !allocated || !resumeArmed || route == null ||
                        !Object.ReferenceEquals(exact,ownedTrial) || !Object.ReferenceEquals(route,armedRoute))
                    throw new IOException("Signed inert resume has no live one-shot authority");
                resumeArmed = false;
            }
        }

        private WindowsGenerationTrialContainment Prepare(WindowsGenerationInertPreflight route,string isolatedEnvironment) {
            if (disposed || allocated || route == null)
                throw new IOException("No unused staged generation capability");
            allocated = true;
            VerifyEntrySet(generation);
            for (int i = 0; i < heldFiles.Length; ++i) {
                var row = target.At(i);
                using (var named = Open(PathFor(generation,row.Path),false)) {
                    var current = Inspect(named,false);
                    if (!heldIdentities[i].Same(current) || !heldIdentities[i].Same(Inspect(heldFiles[i],false)))
                        throw new IOException("Pinned staged bytes changed before inert trial");
                    RequireContent(heldFiles[i],heldIdentities[i],row);
                }
            }
            VerifyEntrySet(generation);
            var app = DosPath(heldFiles[0]);
            RequirePeVersion(app,target.Version);
            ownedTrial = isolatedEnvironment == null
                ? WindowsGenerationTrialContainment.OpenInertPreflightSuspended(app,heldFiles[0],heldDirectory,heldLease,route)
                : WindowsGenerationTrialContainment.OpenAuthorizedInertSuspended(app,heldFiles[0],heldDirectory,
                    heldLease,route,isolatedEnvironment);
            return ownedTrial;
        }

        private static int Remaining(Stopwatch timer,int timeout) {
            var left = timeout - timer.ElapsedMilliseconds;
            if (left < 100) throw new TimeoutException("Signed inert run deadline exceeded");
            return (int)left;
        }

        private static string ProfileEnvironment(string scratch) {
            // Derive Windows paths from native OS storage, not inherited env.
            string system32 = Environment.SystemDirectory;
            string windows = Path.GetDirectoryName(system32);
            if (String.IsNullOrEmpty(windows) || scratch.IndexOf('\0') >= 0)
                throw new IOException("Unusable isolated Windows environment");
            const string DosPrefix = @"\\?\";
            if (!scratch.StartsWith(DosPrefix,StringComparison.Ordinal))
                throw new IOException("Missing DOS scratch path");
            scratch = scratch.Substring(DosPrefix.Length);
            if (scratch.Length >= 220) throw new IOException("Isolated profile scratch path is too long");
            var list = new SortedDictionary<string,string>(StringComparer.OrdinalIgnoreCase) {
                {"APPDATA",scratch}, {"HOME",scratch}, {"LOCALAPPDATA",scratch},
                {"PATH",system32}, {"SystemRoot",windows}, {"TEMP",scratch}, {"TMP",scratch},
                {"USERPROFILE",scratch}, {"WINDIR",windows}
            };
            var block = new StringBuilder();
            foreach (var pair in list) block.Append(pair.Key).Append('=').Append(pair.Value).Append('\0');
            return block.Append('\0').ToString();
        }

        private static void RequireNoProfileFiles(string path,int depth,ref int visited) {
            if (depth > 6) throw new IOException("Inert scratch depth exceeded");
            foreach (var entry in Directory.EnumerateFileSystemEntries(path)) {
                if (++visited > 64) throw new IOException("Inert scratch entry limit exceeded");
                var attrs = File.GetAttributes(entry);
                if ((attrs & FileAttributes.ReparsePoint) != 0 || (attrs & FileAttributes.Directory) == 0)
                    throw new IOException("Inert trial wrote profile data or created a reparse entry");
                using (var child = Open(entry,true)) {
                    if (Inspect(child,true).Path != entry) throw new IOException("Inert scratch path was re-routed");
                    RequireNoProfileFiles(entry,depth+1,ref visited);
                }
            }
        }

        private static string PathFor(string root,string relative) { return root + "\\" + relative.Replace('/','\\'); }

        private static void VerifyEntrySet(string root) {
            RequireExactEntries(root,Inventory.App,"api","computer");
            RequireExactEntries(root + "\\api","install_api.ps1");
            RequireExactEntries(root + "\\computer","install_computer.ps1");
        }

        private static void RequireExactEntries(string path,params string[] known) {
            var rest = new HashSet<string>(known,StringComparer.Ordinal);
            // Enumeration stops at the first mismatch. No unbounded listing
            // and no recursive walk through an unknown path.
            foreach (var name in Directory.EnumerateFileSystemEntries(path)) {
                if (!rest.Remove(Path.GetFileName(name))) throw new IOException("Unexpected file in staged generation");
            }
            if (rest.Count != 0) throw new IOException("Incomplete staged generation");
        }

        private static void RequireContent(SafeFileHandle held,FileIdentity seen,Inventory.Row expected) {
            if (seen.Length != expected.Length) throw new IOException("Pinned artifact length disagrees with signed inventory");
            using (var view = new SafeFileHandle(held.DangerousGetHandle(),false))
            using (var stream = new FileStream(view,FileAccess.Read)) {
                stream.Position = 0;
                long total = 0;
                var buffer = new byte[128 * 1024];
                using (var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256)) {
                    while (total < expected.Length) {
                        var bytes = stream.Read(buffer,0,(int)Math.Min(buffer.Length,expected.Length-total));
                        if (bytes <= 0) throw new IOException("Pinned artifact ended before signed length");
                        hash.AppendData(buffer,0,bytes);
                        total += bytes;
                    }
                    if (stream.ReadByte() != -1 || Inventory.Hex(hash.GetHashAndReset()) != expected.Sha256 ||
                            !seen.Same(Inspect(held,false)))
                        throw new IOException("Pinned artifact digest or identity disagrees with signed inventory");
                }
            }
        }

        private static void RequirePeVersion(string image,Version expected) {
            var version = FileVersionInfo.GetVersionInfo(image);
            if (new Version(version.FileMajorPart,version.FileMinorPart,version.FileBuildPart,version.FilePrivatePart) != expected)
                throw new IOException("Pinned Windows PE FileVersion differs from signed envelope");
        }

        private static bool ValidName(string name) {
            if (name == null || name.Length != 27 || !name.StartsWith("generation-",StringComparison.Ordinal)) return false;
            bool nonzero = false;
            for (int i = 11; i < name.Length; ++i) {
                if (name[i] < '0' || name[i] > '9') return false;
                nonzero |= name[i] != '0';
            }
            return nonzero;
        }

        private static void RequireExclusive(string path) {
            // A no-share duplicate must stop an independent read-data open.
            // Access Denied is not evidence that the lease is owned.
            using (var impossible = CreateFileW(path,0x80000000,7,IntPtr.Zero,3,0x00200000,IntPtr.Zero)) {
                int error = Marshal.GetLastWin32Error();
                if (!impossible.IsInvalid || error != 32)
                    throw new IOException("Native lease did not deny an independent reader by sharing violation");
            }
        }

        private static SafeFileHandle Retain(List<SafeFileHandle> all,SafeFileHandle given) {
            if (given == null || given.IsInvalid || given.IsClosed) throw new IOException("Required native pin is not held");
            SafeFileHandle held;
            var here = GetCurrentProcess();
            if (!DuplicateHandle(here,given,here,out held,0,false,2)) throw Win32();
            all.Add(held);
            return held;
        }

        private static SafeFileHandle KeepAt(List<SafeFileHandle> all,string path,bool directory) {
            var handle = Open(path,directory);
            all.Add(handle);
            if (Inspect(handle,directory).Path != path)
                throw new IOException("A staged path resolves outside the exact canonical generation");
            return handle;
        }

        private static SafeFileHandle Open(string path,bool directory) {
            var h = CreateFileW(path,directory ? 0x80u : 0x80000000u,1,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
            if (h.IsInvalid) {
                var error = Win32();
                h.Dispose();
                throw error;
            }
            return h;
        }

        private sealed class FileIdentity {
            internal readonly string Path;
            internal readonly long Length;
            internal readonly uint Volume, IdHigh, IdLow;
            internal FileIdentity(string path,long bytes,uint volume,uint high,uint low) {
                Path = path; Length = bytes; Volume = volume; IdHigh = high; IdLow = low;
            }
            // Only for objects independently inspected as directories.
            // Adding children can change directory metadata length; it is
            // not part of the NTFS location/object identity.
            internal bool SameDirectoryAnchor(FileIdentity other) =>
                Path == other.Path && Volume == other.Volume && IdHigh == other.IdHigh && IdLow == other.IdLow;
            internal bool Same(FileIdentity other) {
                return Path == other.Path && Length == other.Length && Volume == other.Volume
                    && IdHigh == other.IdHigh && IdLow == other.IdLow;
            }
        }

        private static FileIdentity Inspect(SafeFileHandle handle,bool directory) {
            FileInfo fi;
            if (!GetFileInformationByHandle(handle,out fi)) throw Win32();
            if ((fi.Attributes & 0x400) != 0 || ((fi.Attributes & 0x10) != 0) != directory || (!directory && fi.Links != 1))
                throw new IOException("Reparse, multiply linked or wrong staged object type");
            var b = new StringBuilder(32768);
            var length = GetFinalPathNameByHandleW(handle,b,(uint)b.Capacity,1);
            if (length == 0) throw Win32();
            var name = b.ToString();
            if (length >= b.Capacity || !name.StartsWith(@"\\?\Volume{",StringComparison.OrdinalIgnoreCase))
                throw new IOException("Missing canonical local volume GUID");
            return new FileIdentity(name,((long)fi.SizeHigh<<32)|fi.SizeLow,fi.Volume,fi.IdHigh,fi.IdLow);
        }

        private static string DosPath(SafeFileHandle h) {
            var b = new StringBuilder(32768);
            var amount = GetFinalPathNameByHandleW(h,b,(uint)b.Capacity,0);
            if (amount == 0) throw Win32();
            var name = b.ToString();
            if (amount >= b.Capacity || name.Length < 7 || !name.StartsWith(@"\\?\",StringComparison.Ordinal)
                    || name[5] != ':' || name[6] != '\\')
                throw new IOException("Owned installation is not on a mounted local drive");
            return name;
        }

        private static Win32Exception Win32() { return new Win32Exception(Marshal.GetLastWin32Error()); }
        private static void Close(List<SafeFileHandle> handles) {
            for (int i=handles.Count-1;i>=0;--i) handles[i].Dispose();
        }
        public void Dispose() {
            lock (sync) {
                if (disposed) return;
                disposed = true;
                try { if (ownedTrial != null) ownedTrial.Dispose(); }
                finally { Close(pins); }
            }
        }

        [StructLayout(LayoutKind.Sequential)] private struct FileInfo {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
            public uint Volume,SizeHigh,SizeLow,Links,IdHigh,IdLow;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr sec,uint disposition,uint flags,IntPtr template);
        [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle h,out FileInfo info);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder path,uint size,uint flags);
        [DllImport("kernel32.dll",ExactSpelling=true)]
        private static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll",ExactSpelling=true,SetLastError=true)]
        private static extern bool DuplicateHandle(IntPtr source,SafeFileHandle original,IntPtr target,out SafeFileHandle duplicate,
            uint access,bool inherit,uint options);
    }
}
