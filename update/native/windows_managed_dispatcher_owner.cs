using System;
using System.Buffers.Binary;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationTrialContainment {
        // Callable diagnostic leaf only. The native caller must hold a protected
        // NTFS install root and preexisting, separate private empty scratch.
        // Job containment alone is not a filesystem/token/network sandbox.
        // Do not call from a host with broad concurrent handle inheritance.
        internal static uint RunAuthenticatedDispatcher(SafeFileHandle nativeInstallRoot,
                SafeFileHandle nativeExclusiveLease, SafeFileHandle nativePrivateScratch,
                byte[] bridgeRaw, byte[] bridgeSignature, byte[] bundleRaw, byte[] bundleSignature,
                byte[] wireRequest, int deadlineMs) {
            if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
            if (deadlineMs < 250 || deadlineMs > 30000 || wireRequest == null ||
                    wireRequest.Length < 32 || wireRequest.Length > 32 + 8 * 1024 * 1024 + 512)
                throw new IOException("Dispatcher request/deadline outside bounds");
            var ownedWire = (byte[])wireRequest.Clone();
            var bridge = Inventory.ReadSignedBridge05(bridgeRaw,bridgeSignature);
            var expected = Inventory.ReadSignedDispatcherBundle(bundleRaw,bundleSignature,bridge);
            var deadline = Stopwatch.StartNew();

            using (var root = PinDispatcherCaller(nativeInstallRoot))
            using (var lease = PinDispatcherCaller(nativeExclusiveLease))
            using (var scratch = PinDispatcherCaller(nativePrivateScratch)) {
                var rootPin = CheckPlain(root,true);
                string baseName = FinalPath(root);
                var leasePin = CheckPlain(lease,false);
                if (FinalPath(lease) != baseName+"\\owner.lease" || leasePin.Volume != rootPin.Volume)
                    throw new IOException("Dispatcher install lease is not anchored");
                RequireDispatcherExclusiveLease(baseName+"\\owner.lease");
                var scratchPin = CheckPlain(scratch,true);
                string isolated = FinalPath(scratch);
                if (isolated == baseName || isolated.StartsWith(baseName+"\\",StringComparison.OrdinalIgnoreCase) ||
                        !Path.GetFileName(isolated).StartsWith("tq-dispatcher-scratch-",StringComparison.Ordinal) ||
                        scratchPin.Volume != rootPin.Volume)
                    throw new IOException("Missing separate owned dispatcher scratch");
                RequireDispatcherDirectory(isolated, null);
                RequireDispatcherNtfs(root);

                using (var installed = OpenDispatcherObject(baseName+"\\AuroraFox.exe",false))
                using (var directory = OpenDispatcherObject(baseName+"\\.tq-dispatcher",true))
                using (var image = OpenDispatcherObject(baseName+"\\.tq-dispatcher\\"+Inventory.DispatcherLeaf,false)) {
                    var installPin = CheckPlain(installed,false);
                    var dirPin = CheckPlain(directory,true);
                    var imagePin = CheckPlain(image,false);
                    string fixedDir = baseName+"\\.tq-dispatcher";
                    string canonical = fixedDir+"\\"+Inventory.DispatcherLeaf;
                    if (FinalPath(installed) != baseName+"\\AuroraFox.exe" || FinalPath(directory) != fixedDir ||
                            FinalPath(image) != canonical || installPin.Volume != rootPin.Volume ||
                            dirPin.Volume != rootPin.Volume || imagePin.Volume != rootPin.Volume)
                        throw new IOException("Dispatcher bundle is not on exact anchored NTFS path");
                    RequireDispatcherHash(installed,installPin,bridge);
                    if (ReadDispatcherVersion(DispatcherDosPath(installed)) != new Version(1,5,0,5))
                        throw new IOException("Dispatcher requires the signed bridge executable");
                    RequireDispatcherHash(image,imagePin,expected);
                    RequireDispatcherDirectory(fixedDir,Inventory.DispatcherLeaf);
                    return RoundTripOwnedDispatcher(image,imagePin,canonical,fixedDir,isolated,
                        DispatcherDosPath(scratch),ownedWire,deadline,deadlineMs);
                }
            }
        }

        private static uint RoundTripOwnedDispatcher(SafeFileHandle image, FileInfo identity, string canonical,
                string bundleDir, string scratch, string scratchDos, byte[] request,
                Stopwatch deadline, int deadlineMs,bool persistentProbe=false,CancellationToken cancel=default) {
            var owner = CreateJobObjectW(IntPtr.Zero,null);
            SafeFileHandle process = null;
            IntPtr env = IntPtr.Zero;
            try {
                if (owner.IsInvalid) ThrowLast();
                var limits = new ExtendedLimitInformation();
                limits.Basic.LimitFlags = KillOnLastClose | ActiveProcessLimit;
                limits.Basic.ActiveProcessLimit = 1;
                if (!SetInformationJobObject(owner,JobExtendedLimits,ref limits,(uint)Marshal.SizeOf<ExtendedLimitInformation>()))
                    ThrowLast();
                using (var input = new AnonymousPipeServerStream(PipeDirection.Out,HandleInheritability.Inheritable))
                using (var output = new AnonymousPipeServerStream(PipeDirection.In,HandleInheritability.Inheritable))
                using (var errors = new AnonymousPipeServerStream(PipeDirection.In,HandleInheritability.Inheritable)) {
                    var inheritable = new[] {
                        input.ClientSafePipeHandle.DangerousGetHandle(),output.ClientSafePipeHandle.DangerousGetHandle(),
                        errors.ClientSafePipeHandle.DangerousGetHandle()
                    };
                    string executable = DispatcherDosPath(image);
                    string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                    if (String.IsNullOrEmpty(windows) || !Path.IsPathFullyQualified(windows) || executable.Contains('"'))
                        throw new IOException("Dispatcher has no constrained Windows environment");
                    // Nothing is inherited from the real USERPROFILE or PATH.
                    env = Marshal.StringToHGlobalUni(
                        "APPDATA="+scratchDos+"\0LOCALAPPDATA="+scratchDos+"\0PATH="+Path.Combine(windows,"System32")+
                        "\0SystemRoot="+windows+"\0TEMP="+scratchDos+"\0TMP="+scratchDos+
                        "\0USERPROFILE="+scratchDos+"\0WINDIR="+windows+"\0\0");
                    ProcessInfo started;
                    using (var attr = new JobAttributes(owner,inheritable)) {
                        var startup = new StartupInfoEx();
                        startup.Startup.Size = (uint)Marshal.SizeOf<StartupInfoEx>();
                        startup.Startup.Flags = 0x100; // STARTF_USESTDHANDLES
                        startup.Startup.Input = inheritable[0];
                        startup.Startup.Output = inheritable[1];
                        startup.Startup.Error = inheritable[2];
                        startup.Attributes = attr.List;
                        cancel.ThrowIfCancellationRequested();
                        DispatcherRemaining(deadline,deadlineMs);
                        // lpApplicationName is exact; only generated argv[0]; no shell.
                        if (!CreateProcessW(executable,new StringBuilder("\""+executable+"\""),
                                IntPtr.Zero,IntPtr.Zero,true,
                                CreateSuspended | ExtendedStartup | CreateNoWindow | CreateUnicodeEnvironment,
                                env,scratchDos,ref startup,out started))
                            ThrowLast();
                    }
                    using (var primary = new SafeFileHandle(started.Thread,true)) {
                        process = new SafeFileHandle(started.Process,true);
                        try {
                            input.DisposeLocalCopyOfClientHandle();
                            output.DisposeLocalCopyOfClientHandle();
                            errors.DisposeLocalCopyOfClientHandle();
                            if (!IsProcessInJob(process,owner,out bool inside)) ThrowLast();
                            if (!inside || started.Pid == 0 || GetProcessId(process) != started.Pid ||
                                    GetThreadId(primary) != started.Tid || GetProcessIdOfThread(primary) != started.Pid ||
                                    WaitForSingleObject(process,0) != WaitTimeout)
                                throw new IOException("Dispatcher is not the created suspended owned instance");
                            if (!GetProcessTimes(process,out long birth,out _,out _,out _) || birth <= 0)
                                throw new IOException("No creation identity for owned dispatcher");
                            var resolved = new StringBuilder(32768);
                            uint length = (uint)resolved.Capacity;
                            if (!QueryFullProcessImageNameW(process,0,resolved,ref length)) ThrowLast();
                            using (var opened = Reopen(resolved.ToString())) Match(image,identity,canonical,opened);
                            RequireDispatcherDirectory(bundleDir,Inventory.DispatcherLeaf);
                            RequireDispatcherDirectory(scratch,null);
                            DispatcherRemaining(deadline,deadlineMs);
                            if (ResumeThread(primary) != 1)
                                throw new IOException("Dispatcher did not make its one permitted resume");

                            // Each task is bounded by the same deadline. On failure,
                            // close the Job first so no child end can hold a pipe open.
                            Task<uint> reading;
                            Task writing;
                            if(persistentProbe) {
                                reading=Task.Run(() => ProbeAuthenticatedPrivateSession(input,output,request));
                                writing=Task.CompletedTask;
                            } else {
                                writing=Task.Run(() => { input.Write(request,0,request.Length); input.Dispose(); });
                                reading=Task.Run(() => ReadDispatcherReply(output));
                            }
                            var err = Task.Run(() => errors.ReadByte());
                            if (!Task.WaitAll(new Task[] {reading,writing,err},DispatcherRemaining(deadline,deadlineMs),cancel) ||
                                    !WaitForExit(process,(uint)DispatcherRemaining(deadline,deadlineMs)))
                                throw new IOException("Dispatcher request exceeded its deadline");
                            if (err.Result != -1 || !GetExitCodeProcess(process,out uint exit) || exit != 0 ||
                                    !GetProcessTimes(process,out long observed,out _,out _,out _) || observed != birth)
                                throw new IOException("Dispatcher exit/provenance did not validate");
                            RequireDispatcherDirectory(scratch,null);
                            return reading.Result; // 1,2,3 all diagnostic only
                        } finally {
                            owner.Dispose();
                            if (WaitForSingleObject(process,0) == WaitTimeout)
                                TerminateProcess(process,1); // only our exact returned process handle
                            if (!WaitForExit(process,2000))
                                throw new IOException("Owned dispatcher did not exit after containment closed");
                        }
                    }
                }
            } finally {
                owner.Dispose();
                if (process != null) process.Dispose();
                if (env != IntPtr.Zero) Marshal.FreeHGlobal(env);
            }
        }

        // Bounded attestation transcript, never a cache or stage grant.
        private static uint ProbeAuthenticatedPrivateSession(Stream input,Stream output,byte[] preparedFrame) {
            if(preparedFrame==null || preparedFrame.Length<546 || preparedFrame.Length>32+8*1024*1024+512)
                throw new IOException("Owned persistent probe needs a bounded exact signed frame");
            Span<byte> bootstrap=stackalloc byte[40];
            "TQP2"u8.CopyTo(bootstrap);
            BinaryPrimitives.WriteInt32LittleEndian(bootstrap.Slice(4,4),preparedFrame.Length);
            var nonce=bootstrap.Slice(8,32);
            RandomNumberGenerator.Fill(nonce);
            byte[] binding=SHA256.HashData(preparedFrame);
            input.Write(bootstrap);
            input.Write(preparedFrame);
            input.Flush();
            uint status=ReadPrivateSessionReply(output,0,0,nonce,binding);
            if(status==2) {
                input.Dispose();
                if(output.ReadByte()!=-1) throw new IOException("Rejected persistent helper returned trailing data");
                return status;
            }
            if(status!=3) throw new IOException("Persistent helper did not verify the exact signed inventory");
            for(uint seq=1;seq<=3;++seq) {
                uint op=seq==3?2u:1u;
                WritePrivateSessionControl(input,seq,op,nonce,binding);
                if(op==2) input.Dispose(); // EOF completes one-shot close.
                if(ReadPrivateSessionReply(output,seq,op,nonce,binding)!=3)
                    throw new IOException("Persistent helper probe verdict changed");
            }
            if(output.ReadByte()!=-1) throw new IOException("Persistent helper returned trailing data");
            return 3;
        }

        private static void WritePrivateSessionControl(Stream input,uint seq,uint operation,ReadOnlySpan<byte> nonce,
                ReadOnlySpan<byte> binding) {
            Span<byte> frame=stackalloc byte[76];
            "TQC2"u8.CopyTo(frame);
            BinaryPrimitives.WriteUInt32LittleEndian(frame.Slice(4,4),seq);
            BinaryPrimitives.WriteUInt32LittleEndian(frame.Slice(8,4),operation);
            nonce.CopyTo(frame.Slice(12,32));
            binding.CopyTo(frame.Slice(44,32));
            input.Write(frame);
            input.Flush();
        }

        private static uint ReadPrivateSessionReply(Stream output,uint seq,uint operation,ReadOnlySpan<byte> nonce,
                ReadOnlySpan<byte> binding) {
            Span<byte> frame=stackalloc byte[80];
            output.ReadExactly(frame);
            if(!frame.Slice(0,4).SequenceEqual("TQA2"u8) ||
                    BinaryPrimitives.ReadUInt32LittleEndian(frame.Slice(4,4))!=seq ||
                    BinaryPrimitives.ReadUInt32LittleEndian(frame.Slice(8,4))!=operation ||
                    !CryptographicOperations.FixedTimeEquals(frame.Slice(16,32),nonce) ||
                    !CryptographicOperations.FixedTimeEquals(frame.Slice(48,32),binding))
                throw new IOException("Wrong nonce, sequence or signed frame in persistent helper reply");
            return BinaryPrimitives.ReadUInt32LittleEndian(frame.Slice(12,4));
        }

        private static uint ReadDispatcherReply(Stream stream) {
            Span<byte> reply = stackalloc byte[8];
            stream.ReadExactly(reply);
            if (reply[0] != 'T' || reply[1] != 'Q' || reply[2] != 'R' || reply[3] != '1' || stream.ReadByte() != -1)
                throw new IOException("Malformed dispatcher reply");
            uint result = BinaryPrimitives.ReadUInt32LittleEndian(reply.Slice(4));
            if (result < 1 || result > 3) throw new IOException("Unrecognized dispatcher verdict");
            return result;
        }

        private static int DispatcherRemaining(Stopwatch clock,int deadlineMs) {
            long left = deadlineMs - clock.ElapsedMilliseconds;
            if (left <= 0) throw new IOException("Dispatcher deadline exceeded");
            return (int)left;
        }

        private static SafeFileHandle PinDispatcherCaller(SafeFileHandle handle) {
            if (handle == null || handle.IsClosed || handle.IsInvalid) throw new IOException("Native dispatcher handle is not held");
            return DuplicateLocal(handle,0,2);
        }

        private static SafeFileHandle OpenDispatcherObject(string exact,bool directory) {
            // GENERIC_READ only for image bytes, metadata only for directory.
            var handle = CreateFileW(exact,directory ? FileReadAttributes : 0x80000000u,FileShareRead,IntPtr.Zero,
                OpenExisting,OpenReparsePoint | (directory ? 0x02000000u : 0u),IntPtr.Zero);
            if (handle.IsInvalid) {
                int failure = Marshal.GetLastWin32Error();
                handle.Dispose();
                throw new Win32Exception(failure);
            }
            return handle;
        }

        private static void RequireDispatcherExclusiveLease(string canonical) {
            using (var observation = CreateFileW(canonical,0x80000000u,FileShareRead,IntPtr.Zero,
                    OpenExisting,OpenReparsePoint,IntPtr.Zero)) {
                int status = Marshal.GetLastWin32Error();
                if (!observation.IsInvalid || status != 32)
                    throw new IOException("Dispatcher does not hold exclusive native install lease");
            }
        }

        private static void RequireDispatcherDirectory(string directory,string expected) {
            foreach (string entry in Directory.EnumerateFileSystemEntries(directory)) {
                if (expected == null || Path.GetFileName(entry) != expected)
                    throw new IOException("Unexpected entry in dispatcher executable/scratch directory");
                expected = null;
            }
            if (expected != null) throw new IOException("Missing fixed dispatcher executable");
        }

        private static string DispatcherDosPath(SafeFileHandle handle) {
            var name = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandleW(handle,name,(uint)name.Capacity,0);
            if (length == 0) ThrowLast();
            string value = name.ToString();
            if (length >= name.Capacity || value.Length < 7 ||
                    !value.StartsWith(@"\\?\",StringComparison.Ordinal) || value[5] != ':' || value[6] != '\\')
                throw new IOException("Dispatcher object is not on an anchored local DOS drive");
            return value;
        }

        private static void RequireDispatcherNtfs(SafeFileHandle root) {
            var fs = new StringBuilder(64);
            if (!GetVolumeInformationByHandleW(root,null,0,out _,out _,out _,fs,(uint)fs.Capacity) ||
                    fs.ToString() != "NTFS")
                throw new IOException("Dispatcher requires exact native NTFS files");
        }

        private static Version ReadDispatcherVersion(string path) {
            var version = FileVersionInfo.GetVersionInfo(path);
            return new Version(version.FileMajorPart,version.FileMinorPart,version.FileBuildPart,version.FilePrivatePart);
        }

        private static void RequireDispatcherHash(SafeFileHandle file,FileInfo pin,Inventory.Row signed) {
            if (((long)pin.SizeHigh << 32 | pin.SizeLow) != signed.Length)
                throw new IOException("Dispatcher signed size mismatch");
            using (var view = new SafeFileHandle(file.DangerousGetHandle(),false))
            using (var source = new FileStream(view,FileAccess.Read)) {
                if (Inventory.Hex(SHA256.HashData(source)) != signed.Sha256)
                    throw new IOException("Dispatcher pinned content does not match signed bundle");
            }
        }

        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        private static extern bool GetVolumeInformationByHandleW(SafeFileHandle root,StringBuilder label,uint labelSize,
            out uint serial,out uint maxComponent,out uint flags,StringBuilder fs,uint fsSize);
    }
}
