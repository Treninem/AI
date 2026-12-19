using System;
using System.Buffers.Binary;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqReviewNativePipeFixture {
    const string Prefix=@"\\.\pipe\trenvoq-owned-lease-review-";
    const uint EndpointFlags=0x40080001, Mode=0x0e;
    const uint SharingViolation=32;
    public static void Child(uint parentPid) {
        string phase="server_create";
        try {
        string suffix=Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();
        using var server=CreateServer(suffix);
        using var cancel=new CancellationTokenSource(8000);
        using var output=Console.OpenStandardOutput();
        byte[] announcement=Encoding.ASCII.GetBytes("TQLS"+suffix);
        phase="announcement";output.Write(announcement);output.Flush();
        phase="wait_connect";server.WaitForConnectionAsync(cancel.Token).GetAwaiter().GetResult();
        phase="client_pid";if(!GetNamedPipeClientProcessId(server.SafePipeHandle,out uint pid)||pid!=parentPid)
            throw new IOException("Child saw the wrong kernel client PID");
        byte[] wire=new byte[12];
        phase="verify_kernel_read_mode";
        if(server.ReadMode!=PipeTransmissionMode.Message) throw new IOException("Wrong kernel message mode");
        phase="read_frame";int n=server.ReadAsync(wire.AsMemory(),cancel.Token).AsTask().GetAwaiter().GetResult();
        if(n==0){ output.Write("TEOF"u8);output.Flush();return; }
        if(n!=wire.Length||!server.IsMessageComplete)
            throw new IOException("Wrong lease frame size");
        if(BinaryPrimitives.ReadUInt32LittleEndian(wire.AsSpan(0,4))!=pid) {
            output.Write("TDEN"u8);output.Flush();return;
        }
        ulong value=BinaryPrimitives.ReadUInt64LittleEndian(wire.AsSpan(4,8));
        if(value==0||value>0x7ffffffcu||(value&3u)!=0) throw new IOException("Bad fixture locator");
        phase="wrap_original";using var received=new SafeFileHandle(new IntPtr((long)value),true);
        using var file=new FileStream(received,FileAccess.ReadWrite,4096,false);
        phase="read_original";if(file.Length!=1||file.ReadByte()!=42)throw new IOException("Received wrong file object");
        phase="ack";output.Write("TACK"u8);output.Flush();
        byte[] more=new byte[4];
        phase="await_eof";if(server.ReadAsync(more.AsMemory(),cancel.Token).AsTask().GetAwaiter().GetResult()!=0)
            throw new IOException("Unexpected replay after fixture claim");
        phase="done";output.Write("TDON"u8);output.Flush();
        } catch(Exception e) {
            var code=e is System.ComponentModel.Win32Exception win?(uint)win.NativeErrorCode:unchecked((uint)e.HResult);
            Console.Error.WriteLine("TRENVOQ_FAST_PIPE_CHILD phase="+phase+" error_type="+e.GetType().Name+" code="+code.ToString("X8",CultureInfo.InvariantCulture));
            throw;
        }
    }
    public static void Parent(string sourcePath,string folder) {
        if(!OperatingSystem.IsWindows()||Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true")
            throw new IOException("Disposable Windows CI required");
        string scratch=Path.Combine(folder,"owned-lease-pipe-"+Path.GetRandomFileName());
        Directory.CreateDirectory(scratch);
        try {
            string lease=Path.Combine(scratch,"owner.lease");
            foreach(string mode in new[]{"valid","pid","eof"}) {
                using var owner=new FileStream(lease,FileMode.Create,FileAccess.ReadWrite,FileShare.None);
                owner.WriteByte(42);owner.Flush(true);owner.Position=0;
                Peer(sourcePath,lease,owner,mode);
            }
            using(var released=new FileStream(lease,FileMode.Open,FileAccess.ReadWrite,FileShare.None)) {
                if(released.Length!=1)throw new IOException("Fixture original did not release after final close");
            }
            Console.WriteLine("TRENVOQ_WINDOWS_HELPER_PIPE_ENDPOINT_OK local_first_instance=true exact_pid_both_ends=true wrong_pid_denied=true eof_denied=true original_lock_live=true released=true");
        } finally {Directory.Delete(scratch,true);}
    }
    static void Peer(string sourcePath,string lease,FileStream owner,string mode) {
        string host=Environment.ProcessPath;
        if(!String.Equals(Path.GetFileName(host),"pwsh.exe",StringComparison.OrdinalIgnoreCase))
            throw new IOException("Exact current Windows pwsh fixture required");
        var launch=new ProcessStartInfo(host) {
            UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,
            RedirectStandardError=true,CreateNoWindow=true
        };
        launch.ArgumentList.Add("-NoProfile");launch.ArgumentList.Add("-NonInteractive");launch.ArgumentList.Add("-EncodedCommand");
        var script="$ErrorActionPreference='Stop'; Add-Type -Path '"+sourcePath.Replace("'","''")+"'; [TrenvoqReviewNativePipeFixture]::Child("+Environment.ProcessId.ToString(CultureInfo.InvariantCulture)+")";
        launch.ArgumentList.Add(Convert.ToBase64String(Encoding.Unicode.GetBytes(script)));
        using var child=Process.Start(launch)??throw new IOException("No owned fixture process");
        var stderr=child.StandardError.ReadToEndAsync();
        string phase="announcement";
        try {
            var stdout=child.StandardOutput.BaseStream;
            string announce=Encoding.ASCII.GetString(Read(stdout,36));
            if(!announce.StartsWith("TQLS",StringComparison.Ordinal))throw new IOException("Wrong endpoint announcement");
            foreach(char x in announce.AsSpan(4))if(!(x>='0'&&x<='9')&&!(x>='a'&&x<='f'))
                throw new IOException("Noncanonical endpoint locator");
            phase="open_pipe";using var pipe=CreateFileW(Prefix+announce.Substring(4),0x40000080u,0,IntPtr.Zero,3,0x00110000u,IntPtr.Zero);
            if(pipe.IsInvalid) ThrowWin32("client pipe open");
            phase="server_pid";if(!GetNamedPipeServerProcessId(pipe,out uint pid))ThrowWin32("server PID from real client endpoint");
            if(pid!=child.Id||child.HasExited)throw new IOException("Unexpected live kernel server PID");
            if(mode=="eof"){phase="early_eof";pipe.Dispose();Step(stdout,"TEOF");}
            else {
                byte[] frame=new byte[12];
                BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(0,4),(uint)Environment.ProcessId+(mode=="pid"?1u:0u));
                if(mode=="valid"){
                    if(!DuplicateHandle(GetCurrentProcess(),owner.SafeFileHandle,child.Handle,out var copied,0,false,2))
                        ThrowWin32("duplicate scoped original");
                    BinaryPrimitives.WriteUInt64LittleEndian(frame.AsSpan(4),unchecked((ulong)copied.ToInt64()));
                }
                phase="send_frame";if(!WriteFile(pipe,frame,(uint)frame.Length,out uint wrote,IntPtr.Zero)||wrote!=frame.Length)ThrowWin32("send fixed claim");
                if(mode=="valid") {
                    phase="receive_ack";Step(stdout,"TACK");
                    using var denied=CreateFileW(lease,1,7,IntPtr.Zero,3,0,IntPtr.Zero);
                    int error=Marshal.GetLastWin32Error();
                    if(!denied.IsInvalid||error!=SharingViolation)
                        throw new IOException("Original exclusive lock was lost while child called");
                    pipe.Dispose();
                    phase="receive_done";Step(stdout,"TDON");
                } else {phase="receive_denial";Step(stdout,"TDEN");}
            }
            if(!child.WaitForExit(3000)||child.ExitCode!=0||!stderr.Wait(1000)||stderr.Result.Length!=0)
                throw new IOException("Review child did not cleanly finish");
        } catch(Exception e) {
            string bounded="no_child_phase";
            if(child.WaitForExit(1500)&&stderr.Wait(1000)) {
                var m=System.Text.RegularExpressions.Regex.Match(stderr.Result,
                    @"TRENVOQ_FAST_PIPE_CHILD phase=[a-z_]+ error_type=[A-Za-z]+ code=[0-9A-F]{8}");
                if(m.Success)bounded=m.Value;
            }
            throw new IOException("Review pipe fixture mode="+mode+" phase="+phase+" child="+bounded+
                " parent="+e.GetType().Name+" status="+unchecked((uint)e.HResult).ToString("X8",CultureInfo.InvariantCulture),e);
        } finally { if(!child.HasExited){child.Kill();child.WaitForExit(3000);} }
    }
    static void Step(Stream stdout,string word){
        if(!Read(stdout,4).AsSpan().SequenceEqual(Encoding.ASCII.GetBytes(word)))throw new IOException("Wrong review phase");
    }
    static byte[] Read(Stream stdout,int n){
        byte[] b=new byte[n];
        using var cancel=new CancellationTokenSource(8000);
        stdout.ReadExactlyAsync(b.AsMemory(),cancel.Token).AsTask().GetAwaiter().GetResult();return b;
    }
    static void ThrowWin32(string stage) => throw new Win32Exception(Marshal.GetLastWin32Error(),stage);
    static NamedPipeServerStream CreateServer(string suffix){
        using var who=WindowsIdentity.GetCurrent();
        string sid=who.User.Value;
        if(!ConvertStringSecurityDescriptorToSecurityDescriptorW("O:"+sid+"D:P(A;;FA;;;"+sid+")(A;;FA;;;SY)",1,out var desc,out _))
            ThrowWin32("private pipe DACL");
        SafePipeHandle pipe=null;
        try {
            var attrs=new SA{Length=Marshal.SizeOf<SA>(),Descriptor=desc,Inherit=0};
            pipe=CreateNamedPipeW(Prefix+suffix,EndpointFlags,Mode,1,4096,65536,0,ref attrs);
            if(pipe.IsInvalid) ThrowWin32("first-instance local server");
            var owned=new NamedPipeServerStream(PipeDirection.In,true,false,pipe);
            pipe=null;return owned;
        } finally { pipe?.Dispose();LocalFree(desc); }
    }
    [StructLayout(LayoutKind.Sequential)] struct SA{public int Length;public IntPtr Descriptor;public int Inherit;}
    [DllImport("kernel32.dll",SetLastError=true,CharSet=CharSet.Unicode,ExactSpelling=true)]
    static extern SafePipeHandle CreateNamedPipeW(string name,uint flags,uint mode,uint max,uint os,uint ins,uint ms,ref SA sa);
    [DllImport("kernel32.dll",SetLastError=true,CharSet=CharSet.Unicode,ExactSpelling=true)]
    static extern SafePipeHandle CreateFileW(string path,uint access,uint share,IntPtr sec,uint disposition,uint flags,IntPtr template);
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe,out uint id);
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe,out uint id);
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool WriteFile(SafePipeHandle pipe,byte[] buf,uint amount,out uint wrote,IntPtr overlap);
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool DuplicateHandle(IntPtr source,SafeFileHandle handle,IntPtr target,out IntPtr duplicate,uint desired,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint options);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
    [DllImport("advapi32.dll",SetLastError=true,CharSet=CharSet.Unicode,ExactSpelling=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string desc,uint revision,out IntPtr p,out uint n);
}
