# Windows synthetic CI fixture only. It accepts NO paths or process parameters.
# Same-principal external tampering is out of scope; the same Windows account
# already owns the fixture and could write an installed per-user application.
# No binaries are launched. See the separate native startup/receipt smoke.
$ErrorActionPreference = 'Stop'
$source = @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqSingleReplaceFixture {
    const uint Attr=0x80, Read=0x80000000, ReadWrite=0xc0000000;
    const uint ShareRead=1, ShareWrite=2, ShareDelete=4, Open=3, OpenAlways=4;
    const uint NoFollow=0x00200000, Backup=0x02000000, Reparse=0x400, Dir=0x10;
    [StructLayout(LayoutKind.Sequential)] struct Info {
        public uint Attr,C0,C1,A0,A1,W0,W1,Volume,High,Low,Links,I0,I1;
    }
    [StructLayout(LayoutKind.Sequential)] struct Security {
        public int Length; public IntPtr Descriptor; public int Inherit;
    }
    [DllImport("kernel32.dll",EntryPoint="CreateFileW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern SafeFileHandle Create(string p,uint access,uint share,IntPtr security,uint creation,uint flags,IntPtr template);
    [DllImport("kernel32.dll",SetLastError=true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
    [DllImport("kernel32.dll")] static extern uint GetFileType(SafeFileHandle h);
    [DllImport("kernel32.dll",EntryPoint="GetFinalPathNameByHandleW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern uint FinalName(SafeFileHandle h,StringBuilder name,uint size,uint flags);
    [DllImport("kernel32.dll",EntryPoint="CreateDirectoryW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool CreateDirectoryPrivate(string path,ref Security security);
    [DllImport("advapi32.dll",EntryPoint="ConvertStringSecurityDescriptorToSecurityDescriptorW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern bool ParseSecurity(string s,uint revision,out IntPtr sd,out uint size);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

    static void Check(bool yes,string reason) { if(!yes) throw new InvalidDataException(reason); }
    static SafeFileHandle Pin(string path,bool directory,uint share,uint access,uint creation) {
        var h=Create(@"\\?\"+path,access,share,IntPtr.Zero,creation,NoFollow|Backup,IntPtr.Zero);
        int error=Marshal.GetLastWin32Error();
        try {
            if(h.IsInvalid) throw new System.ComponentModel.Win32Exception(error,"fixture cannot open exact path");
            Info info;
            Check(GetFileInformationByHandle(h,out info)&&GetFileType(h)==1,"fixture not disk object");
            Check((info.Attr&Reparse)==0 && ((info.Attr&Dir)!=0)==directory && (directory||info.Links==1),"fixture link or unexpected object");
            var buffer=new StringBuilder(32768);
            var length=FinalName(h,buffer,(uint)buffer.Capacity,0);
            Check(length>0&&length<(uint)buffer.Capacity&&String.Equals(buffer.ToString(),@"\\?\"+path,StringComparison.OrdinalIgnoreCase),"fixture path alias");
            return h;
        } catch {h.Dispose();throw;}
    }

    public static List<SafeFileHandle> PinDirectories(string path) {
        Check(path.Length > 3 && path[1]==':' && path[2]=='\\' && path.IndexOf(':',2)<0 && String.Equals(Path.GetFullPath(path),path,StringComparison.OrdinalIgnoreCase),"fixture path must be canonical absolute drive path");
        var pins=new List<SafeFileHandle>();
        string drive=Path.GetPathRoot(path);
        string current=drive;
        try {
            pins.Add(Pin(current,true,ShareRead|ShareWrite,Attr,Open));
            foreach(string part in path.Substring(drive.Length).Split('\\')) {
                current=Path.Combine(current,part);
                pins.Add(Pin(current,true,ShareRead|ShareWrite,Attr,Open));
            }
            return pins;
        } catch { foreach(var h in pins) h.Dispose();throw; }
    }

    public static string PrivateRoot(string temp) {
        string path=Path.Combine(temp,"TRENVOQ native synthetic "+Guid.NewGuid().ToString("N"));
        string sid;
        using(var user=WindowsIdentity.GetCurrent()) sid=user.User.Value;
        IntPtr descriptor; uint size;
        Check(ParseSecurity("D:P(A;OICI;FA;;;"+sid+")(A;OICI;FA;;;SY)",1,out descriptor,out size),"fixture DACL conversion failed");
        try {
            var sa=new Security {Length=Marshal.SizeOf(typeof(Security)),Descriptor=descriptor};
            Check(CreateDirectoryPrivate(@"\\?\"+path,ref sa),"fixture exclusive directory creation failed");
            return path;
        } finally { LocalFree(descriptor); }
    }

    public static SafeFileHandle Lease(string path) {
        return Pin(path,false,0,ReadWrite,OpenAlways);
    }
    public static SafeFileHandle Identify(string path) {
        return Pin(path,false,ShareRead|ShareWrite|ShareDelete,Attr,Open);
    }
    public static string Identity(SafeFileHandle h) {
        Info info;
        Check(GetFileInformationByHandle(h,out info),"fixture identity unavailable");
        return info.Volume.ToString("x8")+info.I0.ToString("x8")+info.I1.ToString("x8");
    }
    public static FileStream Observe(string path) {
        return new FileStream(Pin(path,false,ShareRead|ShareWrite|ShareDelete,Read,Open),FileAccess.Read);
    }
    public static string Digest(FileStream file) {
        Check(file.Length<=4096,"fixture size bound");
        file.Position=0;
        using(var sha=SHA256.Create()) {
            return BitConverter.ToString(sha.ComputeHash(file)).Replace("-","").ToLowerInvariant();
        }
    }
    public static string Seen(string path) {
        try { using(var file=Observe(path)) return Digest(file); }
        catch(System.ComponentModel.Win32Exception err) {
            // Access errors and missing parents are not proof of absent leaf.
            if(err.NativeErrorCode==2) return "";
            throw;
        }
    }
}
'@
Add-Type -TypeDefinition $source -Language CSharp

function State([string]$Live,[string]$Staged,[string]$Backup,[string]$Quarantine,[string]$Old,[string]$New) {
    if ($Live -ceq $Old -and $Staged -ceq $New -and $Backup -ceq '' -and $Quarantine -ceq '') { return 'idle_old' }
    if ($Live -ceq $New -and $Staged -ceq '' -and $Backup -ceq $Old -and $Quarantine -ceq '') { return 'restore_replace' }
    if ($Live -ceq '' -and $Staged -cin @('',$New) -and $Backup -ceq $Old -and $Quarantine -ceq '') { return 'restore_absent' }
    if ($Live -ceq $Old -and $Staged -ceq '' -and $Backup -ceq '' -and $Quarantine -ceq $New) { return 'restored_old' }
    return 'hold'
}
function Ensure([bool]$ok,[string]$reason) { if (-not $ok) { throw $reason } }
function FlushNew([string]$path,[string]$value) {
    $stream=[IO.File]::Open($path,'CreateNew','Write','None')
    try {
        $bytes=[Text.Encoding]::UTF8.GetBytes($value)
        $stream.Write($bytes,0,$bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
}

$a='a'*64; $b='b'*64
Ensure ((State $a $b '' '' $a $b) -ceq 'idle_old') 'classifier idle'
Ensure ((State $b '' $a '' $a $b) -ceq 'restore_replace') 'classifier replaced'
Ensure ((State '' $b $a '' $a $b) -ceq 'restore_absent') 'classifier missing live'
Ensure ((State $a '' '' $b $a $b) -ceq 'restored_old') 'classifier restored'
Ensure ((State $b '' '' '' $a $b) -ceq 'hold') 'classifier backup missing'
Ensure ((State ('c'*64) '' $a '' $a $b) -ceq 'hold') 'classifier unknown live'
Ensure ((State $b '' $a $b $a $b) -ceq 'hold') 'classifier ambiguous quarantine'
Write-Host 'TRENVOQ_NATIVE_SINGLE_REPLACE_CLASSIFIER_OK cases=7'
if ($env:OS -ne 'Windows_NT') { return }

function Observed($case,$journal) {
    return State ([TrenvoqSingleReplaceFixture]::Seen($case.Live)) ([TrenvoqSingleReplaceFixture]::Seen($case.Stage)) ([TrenvoqSingleReplaceFixture]::Seen($case.Backup)) ([TrenvoqSingleReplaceFixture]::Seen($case.Quarantine)) $journal.old $journal.new
}
function RunScenario([string]$private,[string]$scenario) {
    $parent=Join-Path $private $scenario
    $null=[IO.Directory]::CreateDirectory($parent)
    $case=@{
        Live=Join-Path $parent 'AuroraFox.exe'
        Stage=Join-Path $parent 'verified-replacement.exe'
        Backup=Join-Path $parent 'fixed-rollback.exe'
        Quarantine=Join-Path $parent 'fixed-quarantine.exe'
        Log=Join-Path $parent 'transaction.json'
        Model=Join-Path $parent 'aurorafox-core.gguf'
        Unins=Join-Path $parent 'unins000.dat'
        Lease=Join-Path $parent 'updater.lease'
    }
    $pins=[TrenvoqSingleReplaceFixture]::PinDirectories($parent)
    $lease=$null; $model=$null; $unins=$null; $oldIdentity=$null; $newIdentity=$null
    try {
        $lease=[TrenvoqSingleReplaceFixture]::Lease($case.Lease)
        $rejected=$false
        try { $other=[TrenvoqSingleReplaceFixture]::Lease($case.Lease); $other.Dispose() }
        catch { $rejected=$true }
        Ensure $rejected 'parallel fixture lease succeeded'
        FlushNew $case.Live 'synthetic original'
        FlushNew $case.Stage 'synthetic target'
        FlushNew $case.Model 'synthetic model outside transaction'
        FlushNew $case.Unins 'synthetic installer record outside transaction'
        $model=[IO.File]::Open($case.Model,'Open','Read','Read')
        $unins=[IO.File]::Open($case.Unins,'Open','Read','Read')
        $modelHash=[TrenvoqSingleReplaceFixture]::Digest($model)
        $uninsHash=[TrenvoqSingleReplaceFixture]::Digest($unins)
        $oldIdentity=[TrenvoqSingleReplaceFixture]::Identify($case.Live)
        $newIdentity=[TrenvoqSingleReplaceFixture]::Identify($case.Stage)
        $expectedOldId=[TrenvoqSingleReplaceFixture]::Identity($oldIdentity)
        $expectedNewId=[TrenvoqSingleReplaceFixture]::Identity($newIdentity)
        $record=@{schema=1;phase='prepared';old=[TrenvoqSingleReplaceFixture]::Seen($case.Live);new=[TrenvoqSingleReplaceFixture]::Seen($case.Stage)}
        Ensure ($record.old.Length -eq 64 -and $record.new.Length -eq 64) 'missing verified bytes'
        FlushNew $case.Log (ConvertTo-Json -Compress -InputObject $record)
        Ensure ((Observed $case $record) -ceq 'idle_old') 'pre-mutation proof mismatch'
        # Source opens by ReplaceFileW may deny sharing. Keep attribute-only
        # identity pins (no read/write/delete access) rather than data readers.
        $oldCheck=[TrenvoqSingleReplaceFixture]::Identify($case.Live)
        try {
            $newCheck=[TrenvoqSingleReplaceFixture]::Identify($case.Stage)
            try {
                Ensure (([TrenvoqSingleReplaceFixture]::Identity($oldCheck)) -ceq $expectedOldId -and ([TrenvoqSingleReplaceFixture]::Identity($newCheck)) -ceq $expectedNewId) 'fixture file identity changed'
                [IO.File]::Replace($case.Stage,$case.Live,$case.Backup,$false)
            } finally { $newCheck.Dispose() }
        } finally { $oldCheck.Dispose() }
        $oldIdentity.Dispose(); $oldIdentity=$null
        $newIdentity.Dispose(); $newIdentity=$null
        if ($scenario -ceq 'lost-live') { [IO.File]::Delete($case.Live) } # documented partial-result fixture
        if ($scenario -ceq 'unknown-live') { [IO.File]::AppendAllText($case.Live,'external corruption for negative fixture') }
        $lease.Dispose(); $lease=$null # simulate process stop before recovery
        $lease=[TrenvoqSingleReplaceFixture]::Lease($case.Lease)
        $journal=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($case.Log))
        Ensure ($journal.schema -eq 1 -and $journal.phase -ceq 'prepared' -and $journal.old -ceq $record.old -and $journal.new -ceq $record.new) 'journal no longer matches fixture'
        $state=Observed $case $journal
        if ($scenario -ceq 'unknown-live') {
            Ensure ($state -ceq 'hold') 'unknown live would be overwritten'
            Ensure (([TrenvoqSingleReplaceFixture]::Seen($case.Backup)) -ceq $journal.old) 'old backup was destroyed'
        } elseif ($state -ceq 'restore_replace') {
            [IO.File]::Replace($case.Backup,$case.Live,$case.Quarantine,$false)
            Ensure ((Observed $case $journal) -ceq 'restored_old') 'rollback did not restore old and quarantine new'
        } elseif ($state -ceq 'restore_absent') {
            [IO.File]::Move($case.Backup,$case.Live) # no-clobber overload
            Ensure (([TrenvoqSingleReplaceFixture]::Seen($case.Live)) -ceq $journal.old) 'missing live not restored'
        } else { throw "unexpected fixture state $state" }
        Ensure (([TrenvoqSingleReplaceFixture]::Digest($model)) -ceq $modelHash -and ([TrenvoqSingleReplaceFixture]::Digest($unins)) -ceq $uninsHash) 'unmanaged files altered'
    } finally {
        foreach($h in @($unins,$model,$lease,$oldIdentity,$newIdentity)) { if ($null -ne $h) { $h.Dispose() } }
        foreach($h in $pins) { $h.Dispose() }
    }
}

$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$tempPins=[TrenvoqSingleReplaceFixture]::PinDirectories($temp)
$private=$null
try {
    $private=[TrenvoqSingleReplaceFixture]::PrivateRoot($temp)
    foreach ($scenario in @('uncommitted','lost-live','unknown-live')) { RunScenario $private $scenario }
    Write-Host 'TRENVOQ_NATIVE_SINGLE_REPLACE_DISPOSABLE_OK lease=true pinned=true journal=true rollback=true absent_recovery=true unknown_freeze=true model_and_uninstaller=true no_launch=true'
} finally {
    # Never run against user files; private was exclusively created here.
    if ($private) { Remove-Item -LiteralPath $private -Recurse -Force }
    foreach($h in $tempPins) { $h.Dispose() }
}
