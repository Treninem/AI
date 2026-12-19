// Optional disposable fixture, compiled into the same signed-admission test
// assembly. The child is the same disposable pwsh host; no product PE starts.
using System;
using System.ComponentModel;
using System.IO;
using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;
using Trenvoq.Update.Native;
using Identity = TrenvoqGenerationImageFixtureNative;
using Prepared=Trenvoq.Update.Native.WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout;

public static partial class TrenvoqSignedAdmissionFixture {
    public static void CheckReceivedOwnerLease(string root,string first,string next,string privatePeer,RSA key) {
        if(!OperatingSystem.IsWindows() || Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true")
            throw new IOException("Received owner lease requires disposable Windows");
        Directory.CreateDirectory(root);
        var exe=Path.Combine(root,Paths[0]); File.Copy(first,exe);
        var old=File.ReadAllBytes(exe);
        var bridge=Bridge(old); var bridgeSig=Sign(key,bridge);
        var target=LatestTransfer(new[]{File.ReadAllBytes(next),new byte[]{7,8},new byte[]{9,10}});
        var targetSig=Sign(key,target);
        using var rootPin=Identity.Open(root,true,false);
        using var image=Identity.Open(exe,false,true);
        using var peer=OpenFixturePreparationPeer(privatePeer,0x200A4,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
        using var prep=WindowsGenerationStagedAdmission.OpenSiblingPreparation(rootPin.Handle,image.Handle,peer,bridge,bridgeSig);
        var workspace=Path.Combine(privatePeer,prep.InstallNamespace);
        var path=Path.Combine(workspace,"owner.lease");
        var layout=prep.OpenPreparationLayout(target,targetSig,Checked);
        Prepared.ReceivedOwnerLease adopted=null;
        try {
            using(var ownerCopy=layout.DuplicateLeasePin()) {
                Reject(delegate { using(var wrong=Prepared.VerifyOriginalReceivedLease(prep,image.Handle)) {} },
                    "Received original lease is not the fixed workspace object");
                adopted=Prepared.VerifyOriginalReceivedLease(prep,ownerCopy);
                adopted.RequireStillHeld();
                VerifyChildLeaseCustody(ownerCopy,adopted);
            }
            // No child or transport was started. Close the setup role only
            // after its scope has no work; duplicate must keep the original lock.
            layout.Dispose(); layout=null;
            adopted.RequireStillHeld();
            bool blocked=false;
            try { using(var reopen=prep.OpenPreparationLayout(target,targetSig,Checked)) {} }
            catch(Win32Exception error) { blocked=error.NativeErrorCode==32; }
            if(!blocked)throw new IOException("Received duplicate did not keep original exclusivity");
        } finally {
            if(adopted!=null) adopted.Dispose();
            if(layout!=null) layout.Dispose();
        }
        // Same private fixed filename and granted rights, but shared open is
        // not equivalent to lease ownership. This tests access vs share state.
        using(var shared=OpenFixturePreparationPeer(path,0xc0120000,7,IntPtr.Zero,3,0x00200000,IntPtr.Zero)) {
            if(shared.IsInvalid)throw new IOException("Cannot open disposable comparison owner.lease");
            Reject(delegate { using(var invalid=Prepared.VerifyOriginalReceivedLease(prep,shared)) {} },
                "Received owner lease did not prove exclusive sharing");
        }
        using(var readOnly=OpenFixturePreparationPeer(path,0x80120000,0,IntPtr.Zero,3,0x00200000,IntPtr.Zero)) {
            if(readOnly.IsInvalid)throw new IOException("Cannot open disposable readonly owner.lease");
            Reject(delegate { using(var invalid=Prepared.VerifyOriginalReceivedLease(prep,readOnly)) {} },
                "Received lease does not have granted read+write custody");
        }
        using(var reopened=prep.OpenPreparationLayout(target,targetSig,Checked)) {
            if(reopened.Catalog.Target.ManifestSha256!=Sha(target))
                throw new IOException("Lease did not release back to first owner");
        }
        if(File.Exists(Path.Combine(workspace,"active"))||
                File.Exists(Path.Combine(workspace,".tq-generations","pending.v2"))||
                Sha(File.ReadAllBytes(exe))!=Sha(old))
            throw new IOException("Received lease fixture changed predecessor or active state");
    }
    [DllImport("kernel32.dll",SetLastError=true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DuplicateHandle(IntPtr source,SafeFileHandle handle,IntPtr target,
        out IntPtr duplicate,uint desired,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint options);
    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    private static void VerifyChildLeaseCustody(SafeFileHandle owner,Prepared.ReceivedOwnerLease adopted) {
        const string childScript=@"
$ErrorActionPreference='Stop'
$raw=[long]::Parse([Console]::ReadLine(),[Globalization.CultureInfo]::InvariantCulture)
$held=[Microsoft.Win32.SafeHandles.SafeFileHandle]::new([IntPtr]::new($raw),$true)
try {
  $stream=[IO.FileStream]::new($held,[IO.FileAccess]::ReadWrite,4096,$false)
  try {
    if (!$stream.CanRead -or !$stream.CanWrite -or $stream.Length -lt 0) { throw 'Wrong fixture handle' }
    [Console]::WriteLine('TRENVOQ_RECEIVED_CHILD_OK')
    if ($null -ne [Console]::ReadLine()) { throw 'Unexpected additional fixture input' }
  } finally { $stream.Dispose() }
} finally { $held.Dispose() }
";
        string host=Environment.ProcessPath;
        if(!string.Equals(Path.GetFileName(host),"pwsh.exe",StringComparison.OrdinalIgnoreCase))
            throw new IOException("Received lease fixture requires exact current Windows pwsh host");
        var start=new ProcessStartInfo(host) {
            UseShellExecute=false,RedirectStandardInput=true,RedirectStandardOutput=true,
            RedirectStandardError=true,CreateNoWindow=true
        };
        start.ArgumentList.Add("-NoProfile");
        start.ArgumentList.Add("-NonInteractive");
        start.ArgumentList.Add("-EncodedCommand");
        start.ArgumentList.Add(Convert.ToBase64String(Encoding.Unicode.GetBytes(childScript)));
        using var child=Process.Start(start) ?? throw new IOException("No disposable peer process");
        var errors=child.StandardError.ReadToEndAsync();
        try {
            // Duplication targets the retained exact process instance, not a caller PID.
            // The numeric value travels only over the owned child's private fixture pipe.
            if(!DuplicateHandle(GetCurrentProcess(),owner,child.Handle,out var remote,0,false,2))
                throw new Win32Exception(Marshal.GetLastWin32Error());
            child.StandardInput.WriteLine(remote.ToInt64().ToString(CultureInfo.InvariantCulture));
            child.StandardInput.Flush();
            var ack=child.StandardOutput.ReadLineAsync();
            if(!ack.Wait(15000) || ack.Result!="TRENVOQ_RECEIVED_CHILD_OK" || child.HasExited)
                throw new IOException("Exact disposable child did not acknowledge a live received lease");
            adopted.RequireStillHeld();
            child.StandardInput.Close();
            if(!child.WaitForExit(5000) || child.ExitCode!=0 || !errors.Wait(2000) || errors.Result.Length!=0)
                throw new IOException("Disposable child did not close the received lease on EOF");
            adopted.RequireStillHeld();
            Console.WriteLine("TRENVOQ_ORIGINAL_LEASE_CHILD_CUSTODY_OK");
        } finally {
            if(!child.HasExited) { child.Kill(); child.WaitForExit(5000); }
        }
    }
}
