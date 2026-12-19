[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InstallRoot,
    [Parameter(Mandatory=$true)][string]$Package,
    [Parameter(Mandatory=$true)][long]$PackageSize,
    [Parameter(Mandatory=$true)][string]$PackageSha256,
    [Parameter(Mandatory=$true)][string]$VerifiedTargetJson,
    [Parameter(Mandatory=$true)][string]$ChangedPathsJson,
    [Parameter(Mandatory=$true)][string]$VerifiedAppPathsJson,
    [ValidateSet('ExperimentalFullTree','ExecutableOnly')][string]$Mode = 'ExperimentalFullTree'
)
# Private staging only. Caller authenticates package reference and inventory; this
# helper cannot determine manifest trust or activate the staged installation.
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows component staging requires native Windows.' }
$inventory = Join-Path $PSScriptRoot 'windows_component_inventory.ps1'
if (-not (Test-Path -LiteralPath $inventory -PathType Leaf)) { throw 'Component inventory verifier is required.' }
foreach ($inputJson in @($VerifiedTargetJson,$ChangedPathsJson,$VerifiedAppPathsJson)) {
    if ($inputJson.Length -gt 4194304 -or -not $inputJson.TrimStart().StartsWith('[')) { throw 'Expected bounded inventory arrays.' }
}
# WinPS 5.1 writes a top-level JSON array as one pipeline object, while
# PS 7 can enumerate it. Assign first, then normalize the resulting value.
$rows = ConvertFrom-Json -InputObject $VerifiedTargetJson
$changed = ConvertFrom-Json -InputObject $ChangedPathsJson
$app = ConvertFrom-Json -InputObject $VerifiedAppPathsJson
$target = [System.Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
$all = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($row in @($rows)) {
    if ($row -isnot [pscustomobject] -or @($row.PSObject.Properties).Count -ne 3 -or
        $row.path -isnot [string] -or $row.sha256 -isnot [string] -or
        ($row.size -isnot [long] -and $row.size -isnot [int]) -or -not $all.Add($row.path)) { throw 'Invalid signed inventory row.' }
    $target.Add($row.path,$row)
}
$appSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($path in @($app)) {
    if ($path -isnot [string] -or -not $target.ContainsKey($path) -or -not $appSet.Add($path)) { throw 'Invalid signed app scope.' }
}
$changedSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($path in @($changed)) {
    if ($path -isnot [string] -or -not $appSet.Contains($path) -or -not $changedSet.Add($path)) { throw 'Invalid changed app scope.' }
}

# This explicit production-candidate scope stages one replacement EXE, not a
# reconstructed installation. Callers must never swap the staging root itself
# into place for this mode, or interpret it as a complete installation.
if ($Mode -eq 'ExecutableOnly' -and ($target.Count -ne 1 -or $appSet.Count -ne 1 -or
    $changedSet.Count -ne 1 -or -not $target.ContainsKey('AuroraFox.exe') -or
    -not $changedSet.Contains('AuroraFox.exe') -or $target['AuroraFox.exe'].size -le 0)) {
    throw 'ExecutableOnly requires exactly AuroraFox.exe in signed target, app and changed scopes.'
}

$source = @'
using System;
using System.IO;
using System.IO.Compression;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqComponentStage {
    const uint ReadData = 0x80000000, ReadAttr = 0x80, OpenExisting = 3, ShareRead = 1;
    const uint NoFollow = 0x00200000, Backup = 0x02000000, Reparse = 0x400, Dir = 0x10;
    const long MaxFile = 4294967296L, MaxTree = 17179869184L;
    static readonly Regex Segment=new Regex(@"^[A-Za-z0-9._-]{1,120}\z",RegexOptions.CultureInvariant);
    static readonly Regex Hash=new Regex(@"^[a-f0-9]{64}\z",RegexOptions.CultureInvariant);
    static readonly Regex Device=new Regex(@"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z",RegexOptions.IgnoreCase|RegexOptions.CultureInvariant);
    [StructLayout(LayoutKind.Sequential)] struct Info {
        public uint Attr,C0,C1,A0,A1,W0,W1,Volume,High,Low,Links,I0,I1;
    }
    [StructLayout(LayoutKind.Sequential)] struct Security {
        public int Length; public IntPtr Descriptor; public int Inherit;
    }
    [DllImport("kernel32.dll",EntryPoint="CreateFileW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern SafeFileHandle Open(string p,uint access,uint share,IntPtr security,uint create,uint flags,IntPtr template);
    [DllImport("kernel32.dll",SetLastError=true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
    [DllImport("kernel32.dll")] static extern uint GetFileType(SafeFileHandle h);
    [DllImport("kernel32.dll",EntryPoint="GetFinalPathNameByHandleW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern uint FinalName(SafeFileHandle h,StringBuilder name,uint size,uint flags);
    [DllImport("kernel32.dll",EntryPoint="CreateDirectoryW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool CreatePrivateDirectory(string path,ref Security security);
    [DllImport("advapi32.dll",EntryPoint="ConvertStringSecurityDescriptorToSecurityDescriptorW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool ParseSecurity(string s,uint revision,out IntPtr sd,out uint size);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);
    [DllImport("kernel32.dll",EntryPoint="GetDriveTypeW",CharSet=CharSet.Unicode)]
    static extern uint DriveType(string root);

    static void Check(bool yes,string message) { if (!yes) throw new InvalidDataException(message); }
    static string Canonical(string path) {
        Check(path!=null&&Regex.IsMatch(path,@"^[A-Za-z]:\\")&&path.IndexOf('/',0)<0&&path.IndexOf(':',2)<0,"not a fixed absolute path");
        string result=Path.GetFullPath(path).TrimEnd('\\');
        Check(result.Length>3&&String.Equals(result,path,StringComparison.OrdinalIgnoreCase)&&DriveType(Path.GetPathRoot(result))==3,"noncanonical or nonfixed path");
        foreach(string part in result.Substring(3).Split('\\'))
            Check(part.Length>0&&!part.EndsWith(".")&&!part.EndsWith(" "),"noncanonical segment");
        return result;
    }
    static Info Read(SafeFileHandle handle) {
        Info row; Check(GetFileInformationByHandle(handle,out row),"cannot inspect disk handle"); return row;
    }
    static long Length(Info i) { return ((long)i.High<<32)|i.Low; }
    static SafeFileHandle Pin(string path,bool directory) {
        var handle=Open(@"\\?\"+path,directory?ReadAttr:ReadData,ShareRead,IntPtr.Zero,OpenExisting,NoFollow|Backup,IntPtr.Zero);
        try {
            Check(!handle.IsInvalid&&GetFileType(handle)==1,"cannot pin disk path");
            Info i=Read(handle);
            Check((i.Attr&Reparse)==0&&((i.Attr&Dir)!=0)==directory&&(directory||i.Links==1),"linked or wrong-kind path");
            var name=new StringBuilder(32768);
            uint count=FinalName(handle,name,(uint)name.Capacity,0);
            Check(count>0&&count<(uint)name.Capacity&&String.Equals(name.ToString(),@"\\?\"+path,StringComparison.OrdinalIgnoreCase),"noncanonical alias");
            return handle;
        } catch {handle.Dispose();throw;}
    }
    static void PinDirs(string root,List<SafeFileHandle> list) {
        string part=Path.GetPathRoot(root);
        list.Add(Pin(part,true));
        foreach(string piece in root.Substring(part.Length).Split('\\')) {
            part=Path.Combine(part,piece);
            list.Add(Pin(part,true));
        }
    }
    static string PrivateStage(string parent) {
        string path=Path.Combine(parent,".trenvoq-staging-"+Guid.NewGuid().ToString("N"));
        string sid;
        using(var user=WindowsIdentity.GetCurrent()) sid=user.User.Value;
        IntPtr descriptor; uint size;
        Check(ParseSecurity("O:"+sid+"D:P(A;OICI;FA;;;"+sid+")(A;OICI;FA;;;SY)",1,out descriptor,out size),"cannot prepare private DACL");
        try {
            var sa=new Security { Length=Marshal.SizeOf(typeof(Security)),Descriptor=descriptor };
            Check(CreatePrivateDirectory(@"\\?\"+path,ref sa),"cannot exclusively create private staging");
            return path;
        } finally { LocalFree(descriptor); }
    }
    static void CopyExact(Stream input,Stream output,long size,string digest) {
        byte[] buffer=new byte[1048576];
        using(var sha=SHA256.Create()) {
            long remaining=size;
            while(remaining>0) {
                int n=input.Read(buffer,0,(int)Math.Min(remaining,buffer.Length));
                Check(n>0,"source shorter than inventory");
                sha.TransformBlock(buffer,0,n,null,0);
                if(output!=null) output.Write(buffer,0,n);
                remaining-=n;
            }
            Check(input.ReadByte()==-1,"source longer than inventory");
            sha.TransformFinalBlock(new byte[0],0,0);
            Check(BitConverter.ToString(sha.Hash).Replace("-","").ToLowerInvariant()==digest,"source digest differs from inventory");
        }
    }
    static void ValidatePaths(string[] paths,long[] sizes,string[] digests) {
        Check(paths.Length>0&&paths.Length<=16384&&paths.Length==sizes.Length&&paths.Length==digests.Length,"invalid inventory count");
        var files=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var dirs=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        long total=0;
        for(int i=0;i<paths.Length;i++) {
            Check(paths[i].Length<=240&&files.Add(paths[i])&&sizes[i]>=0&&sizes[i]<=MaxFile&&Hash.IsMatch(digests[i]),"invalid inventory row");
            string prefix=""; string[] name=paths[i].Split('/');
            for(int j=0;j<name.Length;j++) {
                string p=name[j];
                Check(Segment.IsMatch(p)&&!p.StartsWith(".")&&!p.EndsWith(".")&&!Device.IsMatch(p.Split('.')[0]),"unsafe inventory path");
                prefix+=(j>0?"/":"")+p;
                string old;
                if(j<name.Length-1) {
                    Check(!dirs.TryGetValue(prefix,out old)||old==prefix,"ambiguous ancestor spelling");
                    dirs[prefix]=prefix;
                }
            }
            total+=sizes[i]; Check(total<=MaxTree,"inventory size bound");
        }
        foreach(string parent in dirs.Keys) Check(!files.Contains(parent),"file/directory collision");
    }
    public static string Build(string install,string package,long bytes,string sha,string[] paths,long[] sizes,string[] digests,string[] changed,bool executableOnly) {
        install=Canonical(install); package=Canonical(package);
        Check(!package.StartsWith(install+"\\",StringComparison.OrdinalIgnoreCase),"package cannot be stored in installation");
        Check(bytes>0&&bytes<=MaxTree&&Hash.IsMatch(sha),"bad package metadata");
        ValidatePaths(paths,sizes,digests);
        var updates=new HashSet<string>(changed,StringComparer.Ordinal);
        Check(updates.Count>0&&updates.Count==changed.Length,"no deltas or duplicate change");
        if(executableOnly) Check(paths.Length==1&&paths[0]=="AuroraFox.exe"&&sizes[0]>0
            &&updates.Count==1&&updates.Contains("AuroraFox.exe"),"invalid executable-only inventory");
        var pins=new List<SafeFileHandle>();
        try {
            PinDirs(install,pins);
            PinDirs(Path.GetDirectoryName(package),pins);
            using(var archiveHandle=Pin(package,false))
            using(var archiveFile=new FileStream(archiveHandle,FileAccess.Read,1048576,false)) {
                Check(Length(Read(archiveHandle))==bytes,"unexpected ZIP size");
                CopyExact(archiveFile,null,bytes,sha);
                archiveFile.Position=0;
                using(var zip=new ZipArchive(archiveFile,ZipArchiveMode.Read,false)) {
                    var members=new Dictionary<string,ZipArchiveEntry>(StringComparer.Ordinal);
                    Check(zip.Entries.Count==updates.Count,"ZIP has unexpected entry count");
                    foreach(var member in zip.Entries) {
                        string name=member.FullName; int idx=Array.IndexOf(paths,name);
                        uint attrs=(uint)member.ExternalAttributes, kind=(attrs>>16)&0xf000;
                        Check(idx>=0&&updates.Contains(name)&&!members.ContainsKey(name)&&member.Length==sizes[idx]
                            &&(attrs&(Reparse|Dir))==0&&(kind==0||kind==0x8000),"ZIP member is not an allowed regular file");
                        using(var input=member.Open()) CopyExact(input,null,sizes[idx],digests[idx]);
                        members.Add(name,member);
                    }
                    string stage=PrivateStage(Path.GetDirectoryName(install));
                    pins.Add(Pin(stage,true));
                    for(int i=0;i<paths.Length;i++) {
                        string[] name=paths[i].Split('/');
                        string destination=stage, original=install;
                        var immediate=new List<SafeFileHandle>();
                        try {
                            for(int j=0;j<name.Length-1;j++) {
                                destination=Path.Combine(destination,name[j]);
                                Directory.CreateDirectory(destination); // owned protected stage only
                                immediate.Add(Pin(destination,true));
                                if(!updates.Contains(paths[i])) {
                                    original=Path.Combine(original,name[j]); immediate.Add(Pin(original,true));
                                }
                            }
                            string leaf=name[name.Length-1];
                            using(var output=new FileStream(Path.Combine(destination,leaf),FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                                if(updates.Contains(paths[i])) {
                                    using(var input=members[paths[i]].Open()) CopyExact(input,output,sizes[i],digests[i]);
                                } else {
                                    Check(!executableOnly,"executable-only staging must not read any installed file");
                                    using(var handle=Pin(Path.Combine(original,leaf),false))
                                    using(var input=new FileStream(handle,FileAccess.Read,1048576,false)) {
                                        Check(Length(Read(handle))==sizes[i],"unchanged source size differs");
                                        CopyExact(input,output,sizes[i],digests[i]);
                                    }
                                }
                                output.Flush(true);
                            }
                        } finally {for(int j=immediate.Count-1;j>=0;j--) immediate[j].Dispose();}
                    }
                    return stage;
                }
            }
        } finally {for(int i=pins.Count-1;i>=0;i--) pins[i].Dispose();}
    }
}
'@
if (-not ('TrenvoqComponentStage' -as [type])) {
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        Add-Type -TypeDefinition $source -Language CSharp -ReferencedAssemblies 'System.dll','System.Core.dll','System.IO.Compression.dll'
    } else {
        Add-Type -TypeDefinition $source -Language CSharp
    }
}
$stageRows = @($target.Values | ForEach-Object { $_ })
$stage = [TrenvoqComponentStage]::Build($InstallRoot,$Package,$PackageSize,$PackageSha256,
    [string[]]@($stageRows | ForEach-Object {$_.path}),[long[]]@($stageRows | ForEach-Object {$_.size}),
    [string[]]@($stageRows | ForEach-Object {$_.sha256}),[string[]]@($changedSet),($Mode -eq 'ExecutableOnly'))
# A stage left by a failure is never considered a commit/launch candidate.
$proof = & $inventory -Root $stage -Phase VerifyStaging -PermitListJson $VerifiedTargetJson | ConvertFrom-Json
if (-not $proof.ok -or $proof.phase -cne 'VerifyStaging' -or -not $proof.reparse_free) { throw 'Full staging inventory did not pass.' }
[ordered]@{ok=$true; phase='VerifyStaging'; staging_mode=$Mode; staged_root=$stage; files=$proof.files} | ConvertTo-Json -Depth 5 -Compress
