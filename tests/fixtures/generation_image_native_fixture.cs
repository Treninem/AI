using System;
using System.IO;
using System.Diagnostics;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqGenerationImageFixtureNative {
    [StructLayout(LayoutKind.Sequential)]
    private struct Info {
        public uint Attributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
        public uint VolumeSerial, SizeHigh, SizeLow, LinkCount, FileIdHigh, FileIdLow;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share,
        IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info i);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder value, uint capacity, uint flags);

    public sealed class PathPin : IDisposable {
        internal SafeFileHandle Handle;
        public string Key { get; internal set; }
        public string Volume { get; internal set; }
        public string FileId { get; internal set; }
        public string Hash { get; internal set; }
        public long Length { get; internal set; }
        public void Dispose() { if (Handle != null) Handle.Dispose(); }
    }

    public static PathPin Open(string path, bool directory, bool hash, bool allowHardlinks = false) {
        // No write/delete sharing while sampled. OPEN_REPARSE_POINT means the
        // final path must itself be a real object instead of following a link.
        var h = CreateFileW(path, hash ? 0x80000000u : 0x80u, 1, IntPtr.Zero, 3,
            0x02200000u, IntPtr.Zero);
        if (h.IsInvalid) {
            var code = Marshal.GetLastWin32Error();
            h.Dispose();
            throw new Win32Exception(code);
        }
        try {
            Info i;
            if (!GetFileInformationByHandle(h, out i)) throw new Win32Exception(Marshal.GetLastWin32Error());
            if ((i.Attributes & 0x400) != 0) throw new IOException("Reparse entry refused");
            if (((i.Attributes & 0x10) != 0) != directory) throw new IOException("Wrong object type");
            if (!directory && !allowHardlinks && i.LinkCount != 1) throw new IOException("Non-unique fixture file");
            var buffer = new StringBuilder(32768);
            var count = GetFinalPathNameByHandleW(h, buffer, (uint)buffer.Capacity, 1);
            if (count == 0) throw new Win32Exception(Marshal.GetLastWin32Error());
            if (count >= buffer.Capacity) throw new IOException("Canonical path too long");
            var text = buffer.ToString();
            if (!text.StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase))
                throw new IOException("Canonical local volume GUID required");
            var cut = text.IndexOf('\\', 4);
            if (cut < 0) throw new IOException("Volume root delimiter absent");
            var volume = text.Substring(4, cut - 4).ToLowerInvariant();
            Guid id;
            if (!Guid.TryParseExact(volume.Substring(6), "B", out id))
                throw new IOException("Invalid canonical volume GUID");
            var pin = new PathPin {
                Handle = h, Key = volume + text.Substring(cut).Replace('\\', '/'), Volume = volume,
                FileId = i.VolumeSerial.ToString("x8") + ":" + i.FileIdHigh.ToString("x8") + i.FileIdLow.ToString("x8"),
                Length = ((long)i.SizeHigh << 32) | i.SizeLow
            };
            if (hash) {
                // Non-owning handle view permits hashing while retaining the
                // original no-write/no-delete handle through the caller check.
                using (var view = new SafeFileHandle(h.DangerousGetHandle(), false))
                using (var stream = new FileStream(view, FileAccess.Read))
                using (var sha = SHA256.Create()) {
                    if (stream.Length != pin.Length || stream.Length > 268435456)
                        throw new IOException("Invalid bounded synthetic fixture length");
                    pin.Hash = BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
                }
            }
            return pin;
        } catch { h.Dispose(); throw; }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct StartInfo {
        public uint Size;
        public string Reserved, Desktop, Title;
        public uint X, Y, XSize, YSize, XCountChars, YCountChars, FillAttribute, Flags;
        public ushort ShowWindow, Reserved2;
        public IntPtr Reserved2Pointer, StdInput, StdOutput, StdError;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo {
        public IntPtr Process, Thread;
        public uint Pid, Tid;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreateProcessW(string appName, StringBuilder cmdLine, IntPtr processAttr,
        IntPtr threadAttr, bool inherit, uint flags, IntPtr environment, string workingDir,
        ref StartInfo start, out ProcessInfo result);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool QueryFullProcessImageNameW(SafeFileHandle h, uint flags, StringBuilder path, ref uint n);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern uint ResumeThread(SafeFileHandle h);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern bool GetExitCodeProcess(SafeFileHandle h, out uint exit);

    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern uint GetProcessId(SafeFileHandle h);
    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetProcessTimes(SafeFileHandle h, out long creation, out long exit,
        out long kernel, out long user);
    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    private static extern uint WaitForSingleObject(SafeFileHandle h, uint milliseconds);
    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool TerminateProcess(SafeFileHandle h, uint exit);

    public sealed class FileVersionPin {
        public readonly string FinalKey, Volume, FileId, Sha256;
        public readonly long Length;
        public readonly Version ArtifactVersion;
        internal FileVersionPin(PathPin actual, Version version) {
            FinalKey = actual.Key; Volume = actual.Volume; FileId = actual.FileId;
            Sha256 = actual.Hash; Length = actual.Length; ArtifactVersion = version;
        }
    }

    public sealed class ImageEvidence {
        public readonly uint ProcessId;
        public readonly long CreationFileTime;
        public readonly FileVersionPin Image;
        public readonly string VersionProvenance = "PE_VERSION_RESOURCE_OF_HELD_HASH_PINNED_IMAGE";
        internal ImageEvidence(uint pid, long created, FileVersionPin pin) {
            ProcessId = pid; CreationFileTime = created; Image = pin;
        }
    }

    private static void CompareIdentity(PathPin held, PathPin observed) {
        if (held == null || held.Handle.IsInvalid || held.Handle.IsClosed
                || held.Key != observed.Key || held.Volume != observed.Volume
                || held.FileId != observed.FileId || held.Length != observed.Length
                || String.IsNullOrEmpty(held.Hash) || held.Hash != observed.Hash)
            throw new IOException("Image does not match held artifact identity");
    }

    public static FileVersionPin PinFixtureArtifact(string candidatePath, PathPin held, string knownHash, long knownLength) {
        if (knownHash != held.Hash || knownLength != held.Length)
            throw new IOException("Artifact bytes do not match fixture authority");
        using (var observed = Open(candidatePath, false, true)) CompareIdentity(held, observed);
        var info = FileVersionInfo.GetVersionInfo(candidatePath);
        var v = new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart, info.FilePrivatePart);
        if (v == new Version(0, 0, 0, 0)) throw new IOException("Artifact version resource absent");
        using (var observed = Open(candidatePath, false, true)) CompareIdentity(held, observed);
        return new FileVersionPin(held, v);
    }

    // Only owned fixture child. The process is created suspended with the exact
    // pinned application path (not command-line PATH resolution) and never resumed.
    // The test disposes it by exact native handle, never by PID. No inherited handles.
    public sealed class SuspendedProbe : IDisposable {
        private readonly SafeFileHandle process;
        private readonly SafeFileHandle thread;
        private readonly uint createdPid;
        private readonly long createdAt;
        private bool fixtureResumed;

        internal SuspendedProbe(ProcessInfoAdapter started) {
            process = new SafeFileHandle(started.Process, true);
            thread = new SafeFileHandle(started.Thread, true);
            createdPid = started.Pid;
            try { createdAt = CheckAliveAndGetCreation(); }
            catch { Dispose(); throw; }
        }

        public uint ProcessId { get { return createdPid; } }
        public long CreationFileTime { get { return createdAt; } }

        internal void ResumeReadinessFixtureOnce() {
            if (fixtureResumed || CheckAliveAndGetCreation() != createdAt)
                throw new IOException("Fixture process not eligible to start");
            fixtureResumed = true;
            if (ResumeThread(thread) != 1) throw new IOException("Unexpected fixture suspend count");
        }

        internal uint FixtureExitCodeWhenExited(uint timeoutMilliseconds) {
            if (WaitForSingleObject(process, timeoutMilliseconds) != 0)
                throw new IOException("Owned inert child did not exit naturally");
            uint code;
            if (!GetExitCodeProcess(process, out code)) throw new Win32Exception(Marshal.GetLastWin32Error());
            return code;
        }

        public ImageEvidence Attest(PathPin held, FileVersionPin expected, uint expectedPid, long expectedCreation) {
            if (held.Key != expected.FinalKey || held.FileId != expected.FileId || held.Volume != expected.Volume
                    || held.Hash != expected.Sha256 || held.Length != expected.Length)
                throw new IOException("Artifact pin does not match held handle");
            if (expectedPid != createdPid || expectedCreation != createdAt || CheckAliveAndGetCreation() != createdAt)
                throw new IOException("Wrong process instance");
            var buffer = new StringBuilder(32768);
            var n = (uint)buffer.Capacity;
            if (!QueryFullProcessImageNameW(process, 0, buffer, ref n))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            using (var actual = Open(buffer.ToString(), false, true)) CompareIdentity(held, actual);
            if (CheckAliveAndGetCreation() != createdAt) throw new IOException("Process changed during proof");
            return new ImageEvidence(createdPid, createdAt, expected);
        }

        private long CheckAliveAndGetCreation() {
            if (process.IsClosed || GetProcessId(process) != createdPid || WaitForSingleObject(process, 0) != 0x102)
                throw new IOException("Owned child exited or process handle invalid");
            long creation, exit, kernel, user;
            if (!GetProcessTimes(process, out creation, out exit, out kernel, out user))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            if (creation <= 0 || WaitForSingleObject(process, 0) != 0x102)
                throw new IOException("Process instance no longer live");
            return creation;
        }

        public void Dispose() {
            try {
                if (!process.IsClosed && WaitForSingleObject(process, 0) == 0x102) {
                    if (!TerminateProcess(process, 0x74) && WaitForSingleObject(process, 0) != 0)
                        throw new Win32Exception(Marshal.GetLastWin32Error());
                    if (WaitForSingleObject(process, 5000) != 0) throw new IOException("Own fixture child failed to exit");
                }
            } finally { thread.Dispose(); process.Dispose(); }
        }
    }

    internal struct ProcessInfoAdapter {
        internal IntPtr Process, Thread;
        internal uint Pid;
    }

    public static SuspendedProbe CreateFixtureProbe(string candidatePath, PathPin held, FileVersionPin pinned) {
        return CreateSuspended(candidatePath, held, pinned, null);
    }

    internal static SuspendedProbe CreateReadinessFixtureProbe(string candidatePath, PathPin held, FileVersionPin pinned,
            string pipe, string nonce, bool silent) {
        if (!System.Text.RegularExpressions.Regex.IsMatch(pipe, "^trenvoq-ready-[0-9a-f]{32}$") ||
                !System.Text.RegularExpressions.Regex.IsMatch(nonce, "^[0-9a-f]{32}$"))
            throw new IOException("Invalid test readiness channel fields");
        if (candidatePath.IndexOf('"') >= 0) throw new IOException("Invalid test image path");
        var command = new StringBuilder("\"" + candidatePath + "\" " + pipe + " " + nonce + " " + (silent ? "silent" : "ready"));
        return CreateSuspended(candidatePath, held, pinned, command);
    }

    internal static SuspendedProbe CreateGodotPreflightFixtureProbe(string candidatePath, PathPin held, FileVersionPin pinned,
            int port, string nonce, bool silent, string logPath) {
        return CreateGodotFixtureProbe(candidatePath, held, pinned, port, nonce, silent, logPath, false);
    }

    internal static SuspendedProbe CreateGodotFixtureProbe(string candidatePath, PathPin held, FileVersionPin pinned,
            int port, string nonce, bool silent, string logPath, bool productionProtocol) {
        if (port < 1024 || port > 65535 || !System.Text.RegularExpressions.Regex.IsMatch(nonce, "^[0-9a-f]{32}$"))
            throw new IOException("Invalid test Godot preflight routing");
        if (candidatePath.IndexOf('"') >= 0 || !Path.IsPathRooted(logPath) || logPath.IndexOf('"') >= 0)
            throw new IOException("Invalid test Godot image or log path");
        var route = port.ToString(System.Globalization.CultureInfo.InvariantCulture) + " " + nonce;
        var tail = productionProtocol
            ? (silent ? "" : " -- trenvoq-v2-inert-preflight " + route)
            : " -- trenvoq_native_preflight " + route + " " + (silent ? "silent" : "ready");
        var command = new StringBuilder("\"" + candidatePath + "\" --headless --disable-crash-handler --log-file \"" + logPath
            + "\"" + tail);
        return CreateSuspended(candidatePath, held, pinned, command);
    }

    private static SuspendedProbe CreateSuspended(string candidatePath, PathPin held, FileVersionPin pinned, StringBuilder command) {
        if (held.Key != pinned.FinalKey || held.FileId != pinned.FileId || held.Volume != pinned.Volume
                || held.Hash != pinned.Sha256 || held.Length != pinned.Length)
            throw new IOException("Artifact pin does not match held handle");
        using (var observed = Open(candidatePath, false, true)) CompareIdentity(held, observed);
        var start = new StartInfo { Size = (uint)Marshal.SizeOf(typeof(StartInfo)) };
        ProcessInfo result;
        if (!CreateProcessW(candidatePath, command, IntPtr.Zero, IntPtr.Zero, false,
                    0x08000004, IntPtr.Zero, Path.GetDirectoryName(candidatePath), ref start, out result))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        return new SuspendedProbe(new ProcessInfoAdapter { Process = result.Process, Thread = result.Thread, Pid = result.Pid });
    }
}
