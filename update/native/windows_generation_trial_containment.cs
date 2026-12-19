// Windows generation-launch containment. Internal production leaf; not a CLI.
// It cannot resume or promote a candidate. The signed install/lease/readiness
// adapter must be separately authorized and must retain its pins throughout use.
using System;
using System.IO;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationTrialContainment : IDisposable {
        private const uint WaitTimeout = 0x102;
        private const uint FileReadAttributes = 0x80;
        private const uint FileShareRead = 1;
        private const uint OpenExisting = 3;
        private const uint OpenReparsePoint = 0x00200000;
        private const uint IsDirectory = 0x10;
        private const uint ReparsePoint = 0x400;
        private const uint KillOnLastClose = 0x2000;
        private const uint ActiveProcessLimit = 0x8;
        private const uint CreateSuspended = 4;
        private const uint ExtendedStartup = 0x00080000;
        private const uint CreateNoWindow = 0x08000000;
        private const uint CreateUnicodeEnvironment = 0x00000400;
        private const int JobListAttribute = 0x0002000D;
        private const uint JobExtendedLimits = 9;
        private const uint WaitAccess = 0x00100000;

        private readonly SafeFileHandle job, process, primary;
        private readonly uint primaryId;
        private bool resumeAttempted;
        private readonly SafeFileHandle[] ownedPins;
        internal readonly uint ProcessId;
        internal readonly long CreationFileTime;
        internal readonly string CanonicalImage;

        private WindowsGenerationTrialContainment(SafeFileHandle ownerJob, SafeFileHandle ownedProcess,
                uint pid, long created, string image, SafeFileHandle[] pins, SafeFileHandle ownedThread, uint tid) {
            job = ownerJob; process = ownedProcess; ProcessId = pid; CreationFileTime = created; CanonicalImage = image; ownedPins = pins; primary = ownedThread; primaryId = tid;
        }

        // All three handles must come from the trusted in-process installer
        // adapter, be held with no write/delete share for image/parent and
        // exclusive share for the transaction lease. Raw CLI/manifest values
        // are not authorization. Re-measure file identity and parent here.
        internal static WindowsGenerationTrialContainment OpenSuspended(string applicationPath,
                SafeFileHandle heldImage, SafeFileHandle heldGenerationParent, SafeFileHandle heldLease) {
            return OpenSuspendedCore(applicationPath, heldImage, heldGenerationParent, heldLease, null, null);
        }

        // No routing material from outside process authority. The isolated
        // preflight supervisor holds this child, but cannot resume it here.
        internal static WindowsGenerationTrialContainment OpenInertPreflightSuspended(string applicationPath,
                SafeFileHandle heldImage, SafeFileHandle heldGenerationParent, SafeFileHandle heldLease,
                WindowsGenerationInertPreflight route) {
            if (route == null) throw new ArgumentNullException("route");
            return OpenSuspendedCore(applicationPath, heldImage, heldGenerationParent, heldLease, route, null);
        }

        // A primary thread is retained ONLY for the signed-stage operation
        // using a validated scratch-only environment. This still does not grant
        // resume; ResumeOwnedInert also consumes the exact signed capability.
        internal static WindowsGenerationTrialContainment OpenAuthorizedInertSuspended(string applicationPath,
                SafeFileHandle heldImage, SafeFileHandle heldGenerationParent, SafeFileHandle heldLease,
                WindowsGenerationInertPreflight route, string isolatedEnvironment) {
            if (route == null || String.IsNullOrEmpty(isolatedEnvironment))
                throw new IOException("Missing private isolated trial environment");
            return OpenSuspendedCore(applicationPath, heldImage, heldGenerationParent, heldLease, route, isolatedEnvironment);
        }

        private static WindowsGenerationTrialContainment OpenSuspendedCore(string applicationPath,
                SafeFileHandle heldImage, SafeFileHandle heldGenerationParent, SafeFileHandle heldLease,
                WindowsGenerationInertPreflight route, string isolatedEnvironment) {
            if (Environment.OSVersion.Platform != PlatformID.Win32NT)
                throw new PlatformNotSupportedException("Windows Job List launch containment is required");
            if (String.IsNullOrEmpty(applicationPath) || applicationPath.IndexOf('"') >= 0 ||
                    !Path.IsPathRooted(applicationPath) || Path.GetFileName(applicationPath) != "AuroraFox.exe")
                throw new IOException("Unexpected generation executable name or path");

            var guards = new[] {heldImage, heldGenerationParent, heldLease};
            var owned = new SafeFileHandle[guards.Length];
            bool handedOff = false;
            try {
                for (int i = 0; i < guards.Length; ++i) {
                    if (guards[i] == null || guards[i].IsClosed || guards[i].IsInvalid)
                        throw new IOException("Native generation image, parent, or lease is not held");
                    owned[i] = DuplicateLocal(guards[i], 0, 2); // same handle access; remains private
                }
                CheckPlain(owned[1], true);
                var pin = CheckPlain(owned[0], false);
                var lease = CheckPlain(owned[2], false);
                var canonical = FinalPath(owned[0]);
                var parent = FinalPath(owned[1]);
                var leasePath = FinalPath(owned[2]);
                const string storage = "\\.tq-generations\\";
                int storeAt = parent.LastIndexOf(storage, StringComparison.Ordinal);
                if (storeAt < 0 || !IsGenerationName(parent.Substring(storeAt + storage.Length)) ||
                        leasePath != parent.Substring(0, storeAt) + "\\owner.lease" ||
                        lease.Volume != pin.Volume || canonical != parent + "\\AuroraFox.exe")
                    throw new IOException("Image, generation directory and lease do not share the canonical install root");
                using (var named = Reopen(applicationPath)) Match(owned[0], pin, canonical, named);

                var trial = CreateOwned(applicationPath, owned, pin, canonical, route, isolatedEnvironment);
                handedOff = true;
                try { if (route != null) route.Bind(trial); }
                catch { trial.Dispose(); throw; }
                return trial;
            } finally { if (!handedOff) DisposePins(owned); }
        }

        private static WindowsGenerationTrialContainment CreateOwned(string path, SafeFileHandle[] pins, FileInfo identity,
                string canonical, WindowsGenerationInertPreflight route, string isolatedEnvironment) {
            var ownerJob = CreateJobObjectW(IntPtr.Zero, null); // anonymous, non-inheritable
            SafeFileHandle worker = null;
            SafeFileHandle thread = null;
            var environment = IntPtr.Zero;
            bool handedOff = false;
            try {
                if (ownerJob.IsInvalid) ThrowLast();
                var limits = new ExtendedLimitInformation();
                limits.Basic.LimitFlags = KillOnLastClose | ActiveProcessLimit;
                limits.Basic.ActiveProcessLimit = 1; // no descendant inside this trial job
                if (!SetInformationJobObject(ownerJob, JobExtendedLimits, ref limits, (uint)Marshal.SizeOf(typeof(ExtendedLimitInformation))))
                    ThrowLast();

                // Associate the job inside CreateProcessW, never via a later
                // AssignProcessToJobObject and never with breakaway fallback.
                // Windows does not document arbitrary interrupted-call rollback.
                using (var attributes = new JobAttributes(ownerJob)) {
                    var startup = new StartupInfoEx();
                    startup.Startup.Size = (uint)Marshal.SizeOf(typeof(StartupInfoEx));
                    startup.Attributes = attributes.List;
                    ProcessInfo started;
                    var command = route == null ? null : route.CommandFor(path);
                    if (isolatedEnvironment != null) environment = Marshal.StringToHGlobalUni(isolatedEnvironment);
                    var flags = CreateSuspended | ExtendedStartup | CreateNoWindow;
                    if (environment != IntPtr.Zero) flags |= CreateUnicodeEnvironment;
                    if (!CreateProcessW(path, command, IntPtr.Zero, IntPtr.Zero, false,
                            flags, environment, Path.GetDirectoryName(path), ref startup, out started))
                        ThrowLast();
                    thread = new SafeFileHandle(started.Thread, true);
                    {
                        worker = new SafeFileHandle(started.Process, true);
                        bool inside;
                        if (!IsProcessInJob(worker, ownerJob, out inside)) ThrowLast();
                        if (!inside || started.Pid == 0 || GetProcessId(worker) != started.Pid ||
                                WaitForSingleObject(worker, 0) != WaitTimeout)
                            throw new IOException("Windows did not return a live owned trial in its dedicated job");
                        var imagePath = new StringBuilder(32768);
                        uint amount = (uint)imagePath.Capacity;
                        if (!QueryFullProcessImageNameW(worker, 0, imagePath, ref amount)) ThrowLast();
                        using (var actual = Reopen(imagePath.ToString())) Match(pins[0], identity, canonical, actual);
                        long created, exited, kernel, user;
                        if (!GetProcessTimes(worker, out created, out exited, out kernel, out user)) ThrowLast();
                        if (created <= 0 || WaitForSingleObject(worker, 0) != WaitTimeout)
                            throw new IOException("Native generation trial no longer live");
                        var owned = new WindowsGenerationTrialContainment(ownerJob, worker, started.Pid, created, canonical, pins,
                            isolatedEnvironment == null ? null : thread, started.Tid);
                        if (isolatedEnvironment != null) thread = null;
                        handedOff = true;
                        return owned;
                    }
                }
            } finally {
                if (environment != IntPtr.Zero) Marshal.FreeHGlobal(environment);
                if (thread != null) thread.Dispose();
                if (!handedOff) {
                    ownerJob.Dispose();
                    if (worker != null) {
                        try {
                            // Failures before proof of membership may not be
                            // covered by closing the job. Terminate only the
                            // exact process returned by our own creation call.
                            if (WaitForSingleObject(worker, 0) == WaitTimeout)
                                TerminateProcess(worker, 1);
                        } finally { worker.Dispose(); }
                    }
                }
            }
        }

        internal void ResumeOwnedInert(WindowsGenerationStagedAdmission authority, WindowsGenerationInertPreflight route) {
            if (authority == null || route == null || primary == null || primary.IsClosed || resumeAttempted ||
                    GetThreadId(primary) != primaryId || GetProcessIdOfThread(primary) != ProcessId)
                throw new IOException("No matching isolated primary thread for signed inert resume");
            authority.ConsumeResumePermit(this, route);
            resumeAttempted = true;
            ReverifyInertObservation(ProcessId, CreationFileTime, authority.TargetVersion);
            if (ResumeThread(primary) != 1)
                throw new IOException("Expected exactly one suspend count on signed trial primary thread");
            primary.Dispose();
        }

        internal uint WaitForInertExit(uint milliseconds) {
            if (!resumeAttempted || !WaitForExit(process, milliseconds))
                throw new TimeoutException("Signed inert child did not finish in time");
            uint code;
            if (!GetExitCodeProcess(process, out code)) ThrowLast();
            return code;
        }

        internal void ReverifyInertObservation(uint pid, long created, Version releaseVersion) {
            if (pid != ProcessId || created != CreationFileTime || job.IsClosed || process.IsClosed ||
                    GetProcessId(process) != pid || WaitForSingleObject(process, 0) != WaitTimeout)
                throw new IOException("Foreign or stopped generation trial");
            bool inside;
            if (!IsProcessInJob(process, job, out inside)) ThrowLast();
            if (!inside) throw new IOException("Trial containment lost");
            long birth, exit, kernel, user;
            if (!GetProcessTimes(process, out birth, out exit, out kernel, out user)) ThrowLast();
            if (birth != created) throw new IOException("Generation trial process instance changed");
            var path = new StringBuilder(32768);
            var n = (uint)path.Capacity;
            if (!QueryFullProcessImageNameW(process, 0, path, ref n)) ThrowLast();
            var installed = path.ToString();
            var pin = CheckPlain(ownedPins[0], false);
            using (var actual = Reopen(installed)) {
                Match(ownedPins[0], pin, CanonicalImage, actual);
                var info = System.Diagnostics.FileVersionInfo.GetVersionInfo(installed);
                var native = new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart, info.FilePrivatePart);
                if (releaseVersion == null || native != releaseVersion)
                    throw new IOException("Held generation PE version differs from signed release");
                if (WaitForSingleObject(process, 0) != WaitTimeout)
                    throw new IOException("Generation trial stopped before verification completed");
            }
        }

        // Only SYNCHRONIZE access; no terminate, memory, or thread operations.
        internal SafeFileHandle DuplicateWaitHandle() {
            if (job.IsClosed || process.IsClosed) throw new ObjectDisposedException(GetType().Name);
            return DuplicateLocal(process, WaitAccess, 0);
        }

        private static SafeFileHandle DuplicateLocal(SafeFileHandle source, uint access, uint flags) {
            SafeFileHandle duplicate;
            var here = GetCurrentProcess();
            if (!DuplicateHandle(here, source, here, out duplicate, access, false, flags)) ThrowLast();
            return duplicate;
        }

        internal static bool WaitForExit(SafeFileHandle wait, uint milliseconds) {
            uint result = WaitForSingleObject(wait,milliseconds);
            if (result == 0) return true;
            if (result == WaitTimeout) return false;
            ThrowLast(); return false;
        }

        public void Dispose() {
            if (job.IsClosed) return;
            try {
                job.Dispose();
                if (!WaitForExit(process, 5000)) throw new IOException("Owned trial did not stop after job closure");
            } finally { if (primary != null) primary.Dispose(); process.Dispose(); DisposePins(ownedPins); }
        }

        private static void DisposePins(SafeFileHandle[] pins) {
            for (int i = pins.Length - 1; i >= 0; --i) if (pins[i] != null) pins[i].Dispose();
        }

        private static bool IsGenerationName(string name) {
            if (name.Length != 27 || !name.StartsWith("generation-", StringComparison.Ordinal)) return false;
            bool nonzero = false;
            for (int i = 11; i < name.Length; ++i) {
                if (name[i] < '0' || name[i] > '9') return false;
                nonzero |= name[i] != '0';
            }
            return nonzero;
        }

        private static SafeFileHandle Reopen(string path) {
            var h = CreateFileW(path, FileReadAttributes, FileShareRead, IntPtr.Zero, OpenExisting, OpenReparsePoint, IntPtr.Zero);
            if (h.IsInvalid) {
                int error = Marshal.GetLastWin32Error();
                h.Dispose();
                throw new Win32Exception(error);
            }
            return h;
        }

        private static FileInfo CheckPlain(SafeFileHandle handle, bool directory) {
            FileInfo result;
            if (!GetFileInformationByHandle(handle, out result)) ThrowLast();
            if ((result.Attributes & ReparsePoint) != 0 || ((result.Attributes & IsDirectory) != 0) != directory)
                throw new IOException("Reparse or wrong generation object type");
            if (!directory && result.Links != 1) throw new IOException("Generation file is not uniquely linked");
            return result;
        }

        private static string FinalPath(SafeFileHandle handle) {
            var path = new StringBuilder(32768);
            var length = GetFinalPathNameByHandleW(handle, path, (uint)path.Capacity, 1); // normalized volume GUID
            if (length == 0) ThrowLast();
            if (length >= path.Capacity || !path.ToString().StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase))
                throw new IOException("No canonical local volume GUID for generation handle");
            return path.ToString();
        }

        private static void Match(SafeFileHandle held, FileInfo pin, string canonical, SafeFileHandle observed) {
            if (held.IsClosed || held.IsInvalid) throw new IOException("Held image no longer available");
            var current = CheckPlain(observed, false);
            if (FinalPath(observed) != canonical || current.Volume != pin.Volume || current.IndexHigh != pin.IndexHigh ||
                    current.IndexLow != pin.IndexLow || current.SizeHigh != pin.SizeHigh || current.SizeLow != pin.SizeLow)
                throw new IOException("Process image did not match held canonical artifact");
        }

        private static void ThrowLast() { throw new Win32Exception(Marshal.GetLastWin32Error()); }

        private sealed class JobAttributes : IDisposable {
            internal IntPtr List;
            private IntPtr values, handles;
            private bool initialized;
            internal JobAttributes(SafeFileHandle owner, IntPtr[] inherited = null) {
                try {
                    UIntPtr size = UIntPtr.Zero;
                    int count = inherited == null ? 1 : 2;
                    if (InitializeProcThreadAttributeList(IntPtr.Zero, count, 0, ref size) ||
                            Marshal.GetLastWin32Error() != 122 || size.ToUInt64() == 0 || size.ToUInt64() > 1024 * 1024)
                        throw new IOException("Windows did not report a valid Job List attribute size");
                    List = Marshal.AllocHGlobal((int)size.ToUInt64());
                    if (!InitializeProcThreadAttributeList(List, count, 0, ref size)) ThrowLast();
                    initialized = true;
                    values = Marshal.AllocHGlobal(IntPtr.Size);
                    Marshal.WriteIntPtr(values, owner.DangerousGetHandle());
                    if (!UpdateProcThreadAttribute(List, 0, new UIntPtr(JobListAttribute), values,
                            new UIntPtr((uint)IntPtr.Size), IntPtr.Zero, IntPtr.Zero))
                        ThrowLast(); // no unsupported OS fallback
                    if (inherited != null) {
                        if (inherited.Length != 3) throw new IOException("Only private standard pipes may be inherited");
                        handles = Marshal.AllocHGlobal(inherited.Length * IntPtr.Size);
                        Marshal.Copy(inherited,0,handles,inherited.Length);
                        if (!UpdateProcThreadAttribute(List,0,new UIntPtr(0x00020002),handles,
                                new UIntPtr((uint)(inherited.Length*IntPtr.Size)),IntPtr.Zero,IntPtr.Zero))
                            ThrowLast();
                    }
                } catch { Dispose(); throw; }
            }
            public void Dispose() {
                if (initialized) DeleteProcThreadAttributeList(List);
                if (values != IntPtr.Zero) Marshal.FreeHGlobal(values);
                if (handles != IntPtr.Zero) Marshal.FreeHGlobal(handles);
                if (List != IntPtr.Zero) Marshal.FreeHGlobal(List);
                initialized = false; List = values = handles = IntPtr.Zero;
            }
        }

        [StructLayout(LayoutKind.Sequential)] private struct FileInfo {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [StructLayout(LayoutKind.Sequential)] private struct BasicLimitInformation {
            public long PerProcessUserTime, PerJobUserTime;
            public uint LimitFlags;
            public UIntPtr MinWorkingSet, MaxWorkingSet;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass, SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)] private struct IoCounters {
            public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        }
        [StructLayout(LayoutKind.Sequential)] private struct ExtendedLimitInformation {
            public BasicLimitInformation Basic;
            public IoCounters Io;
            public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessUsed, PeakJobUsed;
        }
        [StructLayout(LayoutKind.Sequential)] private struct StartupInfo {
            public uint Size;
            public IntPtr Reserved, Desktop, Title;
            public uint X, Y, XSize, YSize, XCountChars, YCountChars, Fill, Flags;
            public ushort Show, ExtraSize;
            public IntPtr Extra, Input, Output, Error;
        }
        [StructLayout(LayoutKind.Sequential)] private struct StartupInfoEx {
            public StartupInfo Startup;
            public IntPtr Attributes;
        }
        [StructLayout(LayoutKind.Sequential)] private struct ProcessInfo {
            public IntPtr Process, Thread;
            public uint Pid, Tid;
        }

        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern SafeFileHandle CreateJobObjectW(IntPtr attributes, string name);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool SetInformationJobObject(SafeFileHandle job, uint kind, ref ExtendedLimitInformation information, uint size);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, uint flags, ref UIntPtr size);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, UIntPtr attribute, IntPtr value, UIntPtr size,
            IntPtr previous, IntPtr required);
        [DllImport("kernel32.dll", ExactSpelling=true)]
        private static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern bool CreateProcessW(string app, StringBuilder command, IntPtr process, IntPtr thread,
            bool inherit, uint flags, IntPtr environment, string working, ref StartupInfoEx startup, out ProcessInfo started);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool IsProcessInJob(SafeFileHandle process, SafeFileHandle job, out bool result);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern uint GetThreadId(SafeFileHandle thread);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern uint GetProcessIdOfThread(SafeFileHandle thread);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern uint ResumeThread(SafeFileHandle thread);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool GetExitCodeProcess(SafeFileHandle process, out uint exitCode);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern uint GetProcessId(SafeFileHandle process);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool GetProcessTimes(SafeFileHandle process, out long creation, out long exit, out long kernel, out long user);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool TerminateProcess(SafeFileHandle process, uint exitCode);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern uint WaitForSingleObject(SafeFileHandle handle, uint timeout);
        [DllImport("kernel32.dll", ExactSpelling=true)]
        private static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool DuplicateHandle(IntPtr source, SafeFileHandle original, IntPtr target, out SafeFileHandle duplicate,
            uint access, bool inherit, uint options);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern bool QueryFullProcessImageNameW(SafeFileHandle process, uint flags, StringBuilder path, ref uint size);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr attributes, uint disposition,
            uint flags, IntPtr template);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInfo information);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder value, uint size, uint flags);
    }
}
