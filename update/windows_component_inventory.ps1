param(
    [Parameter(Mandatory=$true)][string]$Root,
    [Parameter(Mandatory=$true)][string]$PermitListJson,
    [ValidateSet('Scan','VerifyStaging')][string]$Phase = 'Scan'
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
}
'@

if ($env:OS -ne 'Windows_NT') { throw 'Windows component inventory requires native Windows.' }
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
