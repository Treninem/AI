[CmdletBinding()]
param([Parameter(Mandatory)][string]$Probe)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if(!$IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or
   $env:GITHUB_REF -cne 'refs/heads/review/trenvoq-materializer-native-diagnosis'){
    throw 'Only the disposable Windows diagnosis runner is allowed'
}
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Globalization;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class TqOwnerDiagnoseExpected {
    [StructLayout(LayoutKind.Sequential)] private struct Info {
        public uint attrs;
        public System.Runtime.InteropServices.ComTypes.FILETIME created,opened,written;
        public uint volume,highSize,lowSize,links,idHigh,idLow;
    }
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    private static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
    [DllImport("kernel32.dll",SetLastError=true)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder name,uint cap,uint flags);
    public static string[] Namespace(string disposableInstall,string sha) {
        using var root=CreateFileW(disposableInstall,0x00020080,1,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
        if(root.IsInvalid || !GetFileInformationByHandle(root,out var info) || (info.attrs&0x410)!=0x10) throw new Win32Exception(Marshal.GetLastWin32Error());
        var path=new StringBuilder(32768);
        uint n=GetFinalPathNameByHandleW(root,path,(uint)path.Capacity,1);
        if(n==0||n>=path.Capacity||!path.ToString().StartsWith(@"\\?\Volume{",StringComparison.OrdinalIgnoreCase))
            throw new IOException("Synthetic install has no canonical volume GUID");
        string H(string s)=>Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(s))).ToLowerInvariant();
        var ids=info.volume.ToString("x8",CultureInfo.InvariantCulture)+":"+info.idHigh.ToString("x8",CultureInfo.InvariantCulture)+
            info.idLow.ToString("x8",CultureInfo.InvariantCulture);
        var scope="trenvoq-private-sibling-v2\n"+path.ToString()+"\n"+ids+"\n"+sha+"\n";
        return new [] {"tq-prep-"+H(scope),H(path.ToString()),H(path.ToString().ToUpperInvariant()),H(ids),H(scope),
            info.volume.ToString("x8",CultureInfo.InvariantCulture),info.idHigh.ToString("x8",CultureInfo.InvariantCulture),
            info.idLow.ToString("x8",CultureInfo.InvariantCulture)};
    }
}
'@
$dirName='tq-owner-lease-diag-'+[Guid]::NewGuid().ToString('N')
$root=Join-Path $env:RUNNER_TEMP $dirName
$install=Join-Path $root 'Programs/AuroraFox'
$peer=Join-Path $root 'TRENVOQ.ManagedUpdate'
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetSecurityDescriptorSddlForm("O:$($sid)D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;$sid)")
$fileAcl=[Security.AccessControl.FileSecurity]::new()
$fileAcl.SetSecurityDescriptorSddlForm("O:$($sid)D:P(A;;FA;;;SY)(A;;FA;;;$sid)")
$workspace=$null
$holder=$null
try {
    [void][IO.Directory]::CreateDirectory($install)
    [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($peer),$acl)
    $proof=[TqOwnerDiagnoseExpected]::Namespace($install,('a'*64))
    $name=$proof[0]
    $workspace=Join-Path $peer $name
    [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($workspace),$acl)
    $lease=Join-Path $workspace 'owner.lease'
    [IO.File]::WriteAllBytes($lease,[byte[]]@())
    [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]::new($lease),$fileAcl)
    foreach($case in @('busy','released')) {
        try {
            if($case -ceq 'busy'){$holder=[IO.File]::Open($lease,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
            & $Probe $dirName $name $case $proof[1] $proof[2] $proof[3] $proof[4] $proof[5] $proof[6] $proof[7]
            if($LASTEXITCODE -ne 0){throw ('Focused owner workspace probe failed, exit '+$LASTEXITCODE)}
        } finally { if($holder){$holder.Dispose();$holder=$null} }
    }
} finally {
    if($holder){$holder.Dispose()}
    if($workspace){
        $lease=Join-Path $workspace 'owner.lease'
        if([IO.File]::Exists($lease)){[IO.File]::Delete($lease)}
        if([IO.Directory]::Exists($workspace)){[IO.Directory]::Delete($workspace,$false)}
    }
    foreach($path in @($peer,$install,(Split-Path -Parent $install),$root)){
        if([IO.Directory]::Exists($path)){[IO.Directory]::Delete($path,$false)}
    }
}
