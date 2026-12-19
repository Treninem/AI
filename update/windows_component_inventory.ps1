[CmdletBinding(DefaultParameterSetName='Exact')]
param(
    [Parameter(Mandatory=$true)][string]$Root,
    [Parameter(Mandatory=$true,ParameterSetName='Exact')][string]$PermitListJson,
    [Parameter(ParameterSetName='Exact')][ValidateSet('Scan','VerifyStaging')][string]$Phase = 'Scan',
    [Parameter(Mandatory=$true,ParameterSetName='Managed')][switch]$ManagedProbe,
    [Parameter(Mandatory=$true,ParameterSetName='Managed')][ValidateRange(1,2147483647)][int]$OwnerPid
)

# Scan and VerifyStaging are intentionally identical cryptographic preflights.
# Only a verified manifest may supply the permit list. Scan results are useful
# for planning, not authority to commit: reverify an isolated staging directory
# after copying unchanged files and extracting verified changed files.
# This script never modifies the installation or creates links.
$ErrorActionPreference = 'Stop'
$source = @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqComponentInventory {
    const uint Rattr=0x80, Rdata=0x80000000, ShareRead=1, Open=3;
    const uint NoFollow=0x00200000, BackupSemantics=0x02000000, Reparse=0x400, DirectoryBit=0x10;
    const long MaxFile=4294967296L, MaxTree=17179869184L;
    static readonly Regex Segment = new Regex(@"^[A-Za-z0-9._-]{1,120}\z", RegexOptions.CultureInvariant);
    static readonly Regex Sha = new Regex(@"^[a-f0-9]{64}\z", RegexOptions.CultureInvariant);
    static readonly Regex Device = new Regex(@"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    public sealed class Entry {
        public string Path; public long Size; public string Digest;
        public Entry(string path, long size, string digest) { Path=path; Size=size; Digest=digest; }
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Info {
        public uint Attr, CtLow, CtHigh, AtLow, AtHigh, WtLow, WtHigh;
        public uint Volume, LenHigh, LenLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", EntryPoint="CreateFileW", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle CreateFile(string path,uint access,uint sharing,IntPtr security,uint creation,uint flags,IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern uint GetFileType(SafeFileHandle h);
    [DllImport("kernel32.dll", EntryPoint="GetFinalPathNameByHandleW", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern uint FinalName(SafeFileHandle h,StringBuilder name,uint size,uint flags);
    [DllImport("kernel32.dll", EntryPoint="GetDriveTypeW", CharSet=CharSet.Unicode)]
    static extern uint DriveType(string root);

    static void Check(bool value, string error) { if (!value) throw new InvalidDataException(error); }
    public static void Validate(Entry[] rows) {
        Check(rows != null && rows.Length > 0 && rows.Length <= 16384, "invalid manifest file count");
        var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var folders = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        long total=0;
        foreach (Entry row in rows) {
            Check(row != null && row.Path != null && row.Path.Length <= 240 &&
                row.Size >= 0 && row.Size <= MaxFile && row.Digest != null && Sha.IsMatch(row.Digest), "bad manifest row");
            Check(paths.Add(row.Path), "duplicate manifest path");
            string prefix="";
            string[] parts=row.Path.Split('/');
            for (int i=0;i<parts.Length;i++) {
                string p=parts[i];
                Check(Segment.IsMatch(p) && !p.StartsWith(".",StringComparison.Ordinal) &&
                    !p.EndsWith(".",StringComparison.Ordinal) && !Device.IsMatch(p.Split('.')[0]), "invalid Windows relative path");
                prefix+=(i>0?"/":"")+p;
                if (i<parts.Length-1) {
                    string known;
                    Check(!folders.TryGetValue(prefix,out known) || known==prefix, "inconsistent folder spelling");
                    folders[prefix]=prefix;
                }
            }
            total+=row.Size; Check(total<=MaxTree, "manifest byte limit");
        }
        foreach (string dir in folders.Keys) Check(!paths.Contains(dir), "file and ancestor collide");
    }

    static Info ReadInfo(SafeFileHandle h) {
        Info info=new Info();
        Check(GetFileType(h)==1 && GetFileInformationByHandle(h,out info), "not a regular disk object");
        return info;
    }

    static SafeFileHandle Pin(string path,bool directory) {
        // NOFOLLOW returns the link itself; inspect handle attributes. Holding
        // every ancestor without WRITE or DELETE sharing prevents mutating or
        // replacing that chain while its descendants are opened and read.
        SafeFileHandle h=CreateFile(@"\\?\"+path,directory?Rattr:Rdata,ShareRead,IntPtr.Zero,Open,NoFollow|BackupSemantics,IntPtr.Zero);
        try {
            Check(!h.IsInvalid, "cannot pin permitted path");
            Info info=ReadInfo(h);
            Check((info.Attr&Reparse)==0 && ((info.Attr&DirectoryBit)!=0)==directory, "linked or wrong-kind path");
            Check(directory || info.Links==1, "hard-linked file rejected");
            var buffer=new StringBuilder(32768);
            uint n=FinalName(h,buffer,(uint)buffer.Capacity,0);
            Check(n>0 && n<(uint)buffer.Capacity && String.Equals(buffer.ToString(),@"\\?\"+path,StringComparison.OrdinalIgnoreCase), "noncanonical filesystem alias");
            return h;
        } catch { h.Dispose(); throw; }
    }

    public static string DigestExact(Stream stream,long expected) {
        Check(expected>=0 && expected<=MaxFile, "invalid expected file size");
        byte[] buffer=new byte[1048576];
        using (var sha=SHA256.Create()) {
            long left=expected;
            while (left>0) {
                int n=stream.Read(buffer,0,(int)Math.Min(left,buffer.Length));
                Check(n>0,"file shorter than permit");
                sha.TransformBlock(buffer,0,n,null,0);
                left-=n;
            }
            Check(stream.ReadByte()==-1,"file longer than permit");
            sha.TransformFinalBlock(new byte[0],0,0);
            return BitConverter.ToString(sha.Hash).Replace("-","").ToLowerInvariant();
        }
    }

    static long Length(Info i) { return ((long)i.LenHigh<<32)|i.LenLow; }
    static void VerifyFile(string root,Entry row) {
        var pinned=new List<SafeFileHandle>();
        string[] names=row.Path.Split('/');
        string parent=root;
        try {
            for (int i=0;i<names.Length-1;i++) {
                parent=Path.Combine(parent,names[i]);
                pinned.Add(Pin(parent,true));
            }
            using (var h=Pin(Path.Combine(parent,names[names.Length-1]),false)) {
                Info before=ReadInfo(h);
                Check(Length(before)==row.Size,"file size changed");
                using (var f=new FileStream(h,FileAccess.Read,1048576,false)) {
                    Check(DigestExact(f,row.Size)==row.Digest,"file digest changed");
                    Info after=ReadInfo(h);
                    Check(Length(after)==row.Size && after.Links==1 && after.WtLow==before.WtLow && after.WtHigh==before.WtHigh &&
                        after.Volume==before.Volume && after.IndexLow==before.IndexLow && after.IndexHigh==before.IndexHigh &&
                        (after.Attr&(Reparse|DirectoryBit))==0, "file identity changed during scan");
                }
            }
        } finally { for(int i=pinned.Count-1;i>=0;i--) pinned[i].Dispose(); }
    }

    static void CheckExactStagedTree(string dir,string prefix,HashSet<string> expectedFiles,HashSet<string> expectedDirs) {
        // Stage is updater-owned and must not be shared. Validate exact names
        // without ever recursing into unexpected directory entries.
        foreach (string entry in System.IO.Directory.EnumerateFileSystemEntries(dir)) {
            string rel=prefix+Path.GetFileName(entry);
            if (expectedDirs.Remove(rel)) {
                using (var h=Pin(entry,true)) CheckExactStagedTree(entry,rel+"/",expectedFiles,expectedDirs);
            } else {
                Check(expectedFiles.Remove(rel), "unexpected staging entry");
                using (var h=Pin(entry,false)) {}
            }
        }
    }

    public static void Verify(string inputRoot,Entry[] rows,bool exactStage) {
        Validate(rows);
        Check(inputRoot!=null && Regex.IsMatch(inputRoot,@"^[A-Za-z]:\\") &&
            inputRoot.IndexOf('/')<0 && inputRoot.IndexOf(':',2)<0, "root must be a local absolute Windows path");
        string root=Path.GetFullPath(inputRoot).TrimEnd('\\');
        Check(root.Length>3 && String.Equals(inputRoot.TrimEnd('\\'),root,StringComparison.OrdinalIgnoreCase),"noncanonical root");
        string drive=Path.GetPathRoot(root);
        Check(DriveType(drive)==3,"root must be on a fixed local drive");
        var pinned=new List<SafeFileHandle>();
        try {
            string parent=drive;
            pinned.Add(Pin(parent,true));
            foreach(string segment in root.Substring(drive.Length).Split('\\')) {
                Check(!String.IsNullOrEmpty(segment) && !segment.EndsWith(".") && !segment.EndsWith(" "), "noncanonical root segment");
                parent=Path.Combine(parent,segment);
                pinned.Add(Pin(parent,true));
            }
            foreach(Entry row in rows) VerifyFile(root,row);
            if (exactStage) {
                var files=new HashSet<string>(StringComparer.Ordinal);
                var dirs=new HashSet<string>(StringComparer.Ordinal);
                foreach(Entry row in rows) {
                    files.Add(row.Path);
                    for (int i=row.Path.IndexOf('/');i>=0;i=row.Path.IndexOf('/',i+1))
                        dirs.Add(row.Path.Substring(0,i));
                }
                CheckExactStagedTree(root,"",files,dirs);
                Check(files.Count==0 && dirs.Count==0,"missing exact staging entry");
            }
        } finally { for(int i=pinned.Count-1;i>=0;i--) pinned[i].Dispose(); }
    }
    public sealed class ManagedRow {
        public string Path, State, Detail;
        public long Size;
        public string Digest;
        public ManagedRow(string path, string state, long size, string digest, string detail) {
            Path=path; State=state; Size=size; Digest=digest; Detail=detail;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    struct IoStatusBlock { public IntPtr Status; public UIntPtr Information; }
    [DllImport("ntdll.dll")]
    static extern int NtQueryInformationFile(SafeFileHandle h, out IoStatusBlock status,
        out uint flags, uint length, int fileInformationClass);

    static void RequireOrdinaryCaseMode(SafeFileHandle directory) {
        // FileCaseSensitiveInformation (Windows 10 1803+) on the held directory.
        IoStatusBlock status;
        uint flags;
        int code=NtQueryInformationFile(directory,out status,out flags,4,71);
        Check(code==0 && status.Information.ToUInt64()==4 && flags==0,
            "cannot prove case-insensitive NTFS directories");
    }

    static string CanonicalManagedName(SafeFileHandle h) {
        var buffer=new StringBuilder(32768);
        uint n=FinalName(h,buffer,(uint)buffer.Capacity,0);
        Check(n>4 && n<(uint)buffer.Capacity && buffer.ToString().StartsWith(@"\\?\",StringComparison.Ordinal),
            "cannot prove canonical NTFS object name");
        return buffer.ToString().Substring(4);
    }

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetFileInformationByHandleEx(SafeFileHandle h,int cls,IntPtr data,uint size);
    static void RequireUnnamedDataOnly(SafeFileHandle file) {
        const int streamInfoClass=7;
        IntPtr data=Marshal.AllocHGlobal(4096);
        try {
            Check(GetFileInformationByHandleEx(file,streamInfoClass,data,4096),"cannot query NTFS stream names");
            int next=Marshal.ReadInt32(data,0), nameBytes=Marshal.ReadInt32(data,4);
            Check(next==0 && nameBytes==14 && Marshal.PtrToStringUni(IntPtr.Add(data,24),7)=="::$DATA",
                "alternate data stream or unknown stream layout");
        } finally { Marshal.FreeHGlobal(data); }
    }

    static bool SameManagedFile(Info x,Info y) {
        return Length(x)==Length(y) && x.WtLow==y.WtLow && x.WtHigh==y.WtHigh &&
            x.Volume==y.Volume && x.IndexLow==y.IndexLow && x.IndexHigh==y.IndexHigh &&
            y.Links==1 && (y.Attr&(Reparse|DirectoryBit))==0;
    }

    static ManagedRow ReadManagedLeaf(string root,string relative,long max,bool optional) {
        var pinned=new List<SafeFileHandle>();
        var parts=relative.Split('/');
        string parent=root;
        try {
            for(int i=0;i<parts.Length-1;i++) {
                parent=Path.Combine(parent,parts[i]);
                var p=Pin(parent,true);
                pinned.Add(p);
                Check(String.Equals(CanonicalManagedName(p),parent,StringComparison.Ordinal),"wrong managed parent spelling");
                RequireOrdinaryCaseMode(p);
            }
            string path=Path.Combine(parent,parts[parts.Length-1]);
            var h=CreateFile(@"\\?\"+path,Rdata,ShareRead,IntPtr.Zero,Open,NoFollow|BackupSemantics,IntPtr.Zero);
            int openError=Marshal.GetLastWin32Error();
            using(h) {
                if(h.IsInvalid) {
                    // Existing pinned parent, exact literal name, and normal NTFS case mode.
                    // Path not found, share denial, ACL denial, etc. must NOT turn into missing.
                    if(optional && openError==2) return new ManagedRow(relative,"missing",0,null,null);
                    return new ManagedRow(relative,"error",0,null,"open_error_"+openError);
                }
                Info before=ReadInfo(h);
                Check((before.Attr&(Reparse|DirectoryBit))==0 && before.Links==1,"unsafe managed leaf");
                Check(String.Equals(CanonicalManagedName(h),path,StringComparison.Ordinal),"wrong managed leaf spelling");
                RequireUnnamedDataOnly(h);
                long size=Length(before);
                Check(size>=0 && size<=max && (optional || size>0),"managed leaf exceeds policy");
                using(var stream=new FileStream(h,FileAccess.Read,1048576,false)) {
                    string sha=DigestExact(stream,size);
                    Check(SameManagedFile(before,ReadInfo(h)),"managed leaf changed during probe");
                    return new ManagedRow(relative,"present",size,sha,null);
                }
            }
        } catch (InvalidDataException) {
            return new ManagedRow(relative,"error",0,null,"unsafe_leaf_identity");
        } catch (IOException) {
            return new ManagedRow(relative,"error",0,null,"unsafe_or_unreadable_leaf");
        } catch (UnauthorizedAccessException) {
            return new ManagedRow(relative,"error",0,null,"access_denied");
        } finally { for(int i=pinned.Count-1;i>=0;i--) pinned[i].Dispose(); }
    }

    public static ManagedRow[] ProbeManaged(string inputRoot,int ownerPid) {
        Check(ownerPid>0 && inputRoot!=null && Regex.IsMatch(inputRoot,@"^[A-Za-z]:\\") &&
            inputRoot.IndexOf('/')<0 && inputRoot.IndexOf(':',2)<0,"invalid managed probe root");
        string root=Path.GetFullPath(inputRoot).TrimEnd('\\');
        Check(root.Length>3 && String.Equals(inputRoot.TrimEnd('\\'),root,StringComparison.OrdinalIgnoreCase),"noncanonical managed root");
        string drive=Path.GetPathRoot(root);
        Check(DriveType(drive)==3 && String.Equals(new DriveInfo(drive).DriveFormat,"NTFS",StringComparison.Ordinal),
            "managed root must be on fixed NTFS");
        var pinned=new List<SafeFileHandle>();
        try {
            string parent=drive;
            pinned.Add(Pin(parent,true));
            foreach(string segment in root.Substring(drive.Length).Split('\\')) {
                Check(!String.IsNullOrEmpty(segment) && !segment.EndsWith(".") && !segment.EndsWith(" "),"noncanonical managed root segment");
                parent=Path.Combine(parent,segment);
                pinned.Add(Pin(parent,true));
            }
            var rootHandle=pinned[pinned.Count-1];
            RequireOrdinaryCaseMode(rootHandle);
            string canonicalRoot=CanonicalManagedName(rootHandle);
            string expected=Path.Combine(canonicalRoot,"AuroraFox.exe");
            using(var owner=System.Diagnostics.Process.GetProcessById(ownerPid)) {
                IntPtr retained=owner.Handle;
                Check(retained!=IntPtr.Zero && !owner.HasExited &&
                    String.Equals(owner.MainModule.FileName,expected,StringComparison.OrdinalIgnoreCase),"managed probe owner mismatch");
                var exe=ReadManagedLeaf(canonicalRoot,"AuroraFox.exe",268435456L,false);
                if(exe.State!="present") return new[]{exe};
                var api=ReadManagedLeaf(canonicalRoot,"api/install_api.ps1",8388608L,true);
                var computer=ReadManagedLeaf(canonicalRoot,"computer/install_computer.ps1",8388608L,true);
                Check(!owner.HasExited,"managed probe owner exited");
                return new[]{exe,api,computer};
            }
        } finally { for(int i=pinned.Count-1;i>=0;i--) pinned[i].Dispose(); }
    }

}
'@

if ($env:OS -ne 'Windows_NT') { throw 'Windows component inventory requires native Windows.' }
if ($PSCmdlet.ParameterSetName -eq 'Managed') {
    if (-not $ManagedProbe.IsPresent) { throw 'Managed probe requires explicit selection.' }
    if (-not ('TrenvoqComponentInventory' -as [type])) { Add-Type -TypeDefinition $source -Language CSharp }
    $ok = $false
    $files = @()
    try {
        $observed = [TrenvoqComponentInventory]::ProbeManaged($Root,$OwnerPid)
        $ok = $observed.Count -eq 3 -and -not @($observed | Where-Object { $_.State -eq 'error' }).Count
        $files = @($observed | ForEach-Object {
            $r = [ordered]@{ path=$_.Path; state=$_.State }
            if ($_.State -eq 'present') { $r.size=$_.Size; $r.sha256=$_.Digest }
            if ($_.State -eq 'error') { $r.detail=$_.Detail }
            $r
        })
    } catch { $files = @() }
    [ordered]@{
        ok = [bool]$ok
        phase = 'ManagedProbe'
        layout = 'trenvoq.windows.managed-core.v1'
        component_capable = [bool]$ok
        reparse_free = [bool]$ok
        files = $files
    } | ConvertTo-Json -Depth 4 -Compress
    return
}
if ($PermitListJson.Length -gt 4194304) { throw 'Permit list too large.' }
$permit = ConvertFrom-Json -InputObject $PermitListJson
if (-not ('TrenvoqComponentInventory' -as [type])) { Add-Type -TypeDefinition $source -Language CSharp }
$entries = [System.Collections.Generic.List[TrenvoqComponentInventory+Entry]]::new()
foreach ($row in @($permit)) {
    if ($row -isnot [pscustomobject] -or @($row.PSObject.Properties).Count -ne 3 -or
        $row.path -isnot [string] -or $row.sha256 -isnot [string] -or
        ($row.size -isnot [long] -and $row.size -isnot [int])) { throw 'Malformed permit list.' }
    $entries.Add([TrenvoqComponentInventory+Entry]::new($row.path,[long]$row.size,$row.sha256))
}
[TrenvoqComponentInventory]::Verify($Root,$entries.ToArray(),$Phase -eq "VerifyStaging")
[ordered]@{
    ok = $true
    phase = $Phase
    component_capable = $true
    reparse_free = $true
    files = @($entries | ForEach-Object { [ordered]@{ path=$_.Path; size=$_.Size; sha256=$_.Digest } })
} | ConvertTo-Json -Depth 4 -Compress
