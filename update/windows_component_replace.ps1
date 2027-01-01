# Windows component replacement library. Dot-sourcing defines functions only.
# Internal caller must authenticate descriptor AND private staging first. It
# must retain the returned lease across file changes and the readiness wait.
# Same-principal external tampering is outside the per-user install boundary.
# Never enable this path without native failure/restart tests for the exact build.

function Initialize-TrenvoqComponentReplaceIO {
    if ($env:OS -ne 'Windows_NT') { throw 'Native Windows is required.' }
    if ('TrenvoqComponentReplaceIO' -as [type]) { return }
    $source = @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqComponentReplaceIO {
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
            if(h.IsInvalid) throw new System.ComponentModel.Win32Exception(error,"updater cannot open exact path");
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

    public static void EnsurePrivateDirectory(string path) {
        string sid;
        using(var user=WindowsIdentity.GetCurrent()) sid=user.User.Value;
        IntPtr descriptor; uint size;
        Check(ParseSecurity("O:"+sid+"D:P(A;OICI;FA;;;"+sid+")(A;OICI;FA;;;SY)",1,out descriptor,out size),"fixture DACL conversion failed");
        try {
            var sa=new Security {Length=Marshal.SizeOf(typeof(Security)),Descriptor=descriptor};
            if (!CreateDirectoryPrivate(@"\\?\"+path,ref sa) && Marshal.GetLastWin32Error()!=183)
                throw new IOException("cannot create private updater directory");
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
        Check(file.Length>0 && file.Length<=4294967296L,"executable size bound");
        file.Position=0;
        using(var sha=SHA256.Create()) {
            return BitConverter.ToString(sha.ComputeHash(file)).Replace("-","").ToLowerInvariant();
        }
    }
    public static string Seen(string path) {
        try { using(var file=Observe(path)) return file.Length.ToString(System.Globalization.CultureInfo.InvariantCulture)+":"+Digest(file); }
        catch(System.ComponentModel.Win32Exception err) {
            // Access errors and missing parents are not proof of absent leaf.
            if(err.NativeErrorCode==2) return "";
            throw;
        }
    }
}
'@
    Add-Type -TypeDefinition $source -Language CSharp
}

function Assert-TrenvoqComponentReplaceAcl([string]$Path,[bool]$Private) {
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $administrators='S-1-5-32-544'
    $system='S-1-5-18'
    $acl=Get-Acl -LiteralPath $Path
    $owner=$acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($Private) {
        if ($owner -cne $sid -or -not $acl.AreAccessRulesProtected) { throw 'Updater/stage directory is not privately owned.' }
    } elseif ($owner -cnotin @($sid,$system,$administrators)) { throw 'Untrusted installer directory or file owner.' }
    $seen=@{}
    # Mutating rights: write data/attrs, child deletion, delete, WRITE_DAC/OWNER.
    $mutating = 0xD0156
    foreach($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        $id=$rule.IdentityReference.Value
        if ($Private) {
            if ($id -cnotin @($sid,$system) -or $rule.IsInherited -or $rule.AccessControlType -ne 'Allow' -or
                $rule.FileSystemRights -ne [Security.AccessControl.FileSystemRights]::FullControl -or
                [int]$rule.InheritanceFlags -ne 3 -or [int]$rule.PropagationFlags -ne 0) { throw 'Unexpected updater/stage access rules.' }
            $seen[$id]=$true
        } elseif ($rule.AccessControlType -eq 'Allow' -and ([int]$rule.FileSystemRights -band $mutating) -ne 0 -and
                  $id -cnotin @($sid,$system,$administrators)) { throw 'Another identity can modify the install namespace.' }
    }
    if ($Private -and (-not $seen[$sid] -or -not $seen[$system])) { throw 'Incomplete private access rules.' }
}

function Assert-TrenvoqComponentReplaceSpec([hashtable]$Spec) {
    if ($Spec.Count -ne 8) { throw 'Unsupported component transaction descriptor.' }
    foreach($key in @('manifest_sha256','old_sha256','new_sha256','nonce')) {
        if ($Spec[$key] -isnot [string] -or $Spec[$key] -cnotmatch '^[a-f0-9]{64}\z') { throw "Invalid $key." }
    }
    foreach($key in @('base_version','target_version')) {
        if ($Spec[$key] -isnot [string] -or $Spec[$key] -cnotmatch '^(0|[1-9][0-9]{0,7})(\.(0|[1-9][0-9]{0,7})){3}\z') { throw "Invalid $key." }
    }
    foreach($key in @('old_bytes','new_bytes')) {
        if (($Spec[$key] -isnot [long] -and $Spec[$key] -isnot [int]) -or $Spec[$key] -le 0 -or $Spec[$key] -gt 4294967296L) { throw "Invalid $key." }
    }
    if ([version]$Spec.target_version -le [version]$Spec.base_version -or $Spec.old_sha256 -ceq $Spec.new_sha256) { throw 'Expected one forward executable replacement.' }
}

function Get-TrenvoqComponentClaimJson([hashtable]$Spec,[string]$Live,[string]$Stage) {
    $claim=[ordered]@{
        manifest=$Spec.manifest_sha256; base=$Spec.base_version; target=$Spec.target_version; nonce=$Spec.nonce
        old="$($Spec.old_bytes):$($Spec.old_sha256)"; new="$($Spec.new_bytes):$($Spec.new_sha256)"
        live=$Live; stage=$Stage
    }
    return ConvertTo-Json -Compress -InputObject $claim
}

function Get-TrenvoqGenerationRecordHash([string]$Value) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value)))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

# Pure authorization checks for a generation successor; no NTFS calls.
function Test-TrenvoqCommittedPredecessor(
    [hashtable]$Previous,[hashtable]$Next,[string]$ExpectedClaim,
    [AllowNull()][string]$Prepared,[AllowNull()][string]$Committed,[AllowNull()][string]$Restored,
    [string]$ActualLive,[string]$ActualBackup,[string]$ActualQuarantine
) {
    Assert-TrenvoqComponentReplaceSpec $Previous
    Assert-TrenvoqComponentReplaceSpec $Next
    $previousOld="$($Previous.old_bytes):$($Previous.old_sha256)"
    $previousNew="$($Previous.new_bytes):$($Previous.new_sha256)"
    $nextBase="$($Next.old_bytes):$($Next.old_sha256)"
    return (-not [string]::IsNullOrEmpty($ExpectedClaim) -and $Prepared -ceq $ExpectedClaim -and
        $Committed -ceq $ExpectedClaim -and [string]::IsNullOrEmpty($Restored) -and
        $Previous.target_version -ceq $Next.base_version -and $previousNew -ceq $nextBase -and
        $Previous.manifest_sha256 -cne $Next.manifest_sha256 -and
        $ActualLive -ceq $nextBase -and $ActualBackup -ceq $previousOld -and $ActualQuarantine -ceq '')
}

# Retry is a successor, not a reuse of the failed transaction. The old
# executable must be the exact signed base and the failed candidate must
# remain quarantined, with the original prepared/restore records intact.
function Test-TrenvoqRestoredPredecessor(
    [hashtable]$Previous,[hashtable]$Next,[string]$ExpectedClaim,
    [AllowNull()][string]$Prepared,[AllowNull()][string]$Committed,[AllowNull()][string]$Restored,
    [string]$ActualLive,[string]$ActualBackup,[string]$ActualQuarantine,[string]$ActualPriorStage
) {
    Assert-TrenvoqComponentReplaceSpec $Previous
    Assert-TrenvoqComponentReplaceSpec $Next
    $previousOld="$($Previous.old_bytes):$($Previous.old_sha256)"
    $previousNew="$($Previous.new_bytes):$($Previous.new_sha256)"
    $nextBase="$($Next.old_bytes):$($Next.old_sha256)"
    return (-not [string]::IsNullOrEmpty($ExpectedClaim) -and $Prepared -ceq $ExpectedClaim -and
        [string]::IsNullOrEmpty($Committed) -and $Restored -ceq $ExpectedClaim -and
        $Previous.base_version -ceq $Next.base_version -and $previousOld -ceq $nextBase -and
        $Previous.nonce -cne $Next.nonce -and $ActualLive -ceq $nextBase -and
        $ActualBackup -ceq '' -and $ActualQuarantine -ceq $previousNew -and $ActualPriorStage -ceq '')
}

# The app has already verified the archived publisher signature before
# passing this descriptor. Rebind its exact manifest bytes under the lease.
function Assert-TrenvoqArchivedManifest([string]$Path,[string]$Expected) {
    $stream=[TrenvoqComponentReplaceIO]::Observe($Path)
    try {
        if ($stream.Length -lt 137 -or $stream.Length -gt 8396808) { throw 'Archived authorization size invalid.' }
        $reader=[IO.BinaryReader]::new($stream)
        try {
            $body=$reader.ReadUInt32()
            $sig=$reader.ReadUInt32()
            if ($body -lt 1 -or $body -gt 8388608 -or $sig -lt 128 -or $sig -gt 8192 -or 8L+$body+$sig -ne $stream.Length) {
                throw 'Archived authorization shape invalid.'
            }
            $sha=[Security.Cryptography.SHA256]::Create()
            try { $actual=([BitConverter]::ToString($sha.ComputeHash($reader.ReadBytes([int]$body)))).Replace('-','').ToLowerInvariant() }
            finally { $sha.Dispose() }
            if ($actual -cne $Expected) { throw 'Archived authorization differs from verified manifest.' }
        } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
}

function Resolve-TrenvoqComponentGeneration(
    [string]$Txn,[string]$Live,[string]$Stage,[hashtable]$Next,
    [AllowNull()][hashtable]$VerifiedPrevious,[switch]$PreviewOnly
) {
    # Only called under the shared per-install lease. Existing fixed layout
    # remains generation zero. Later layouts are append-only and bounded.
    $head=$Txn
    $count=0
    $latestSelection=$null
    $desired=Get-TrenvoqComponentClaimJson $Next $Live $Stage
    $generations=@([IO.Directory]::EnumerateDirectories($Txn) | Sort-Object)
    if ($generations.Count -gt 8) { throw 'Unexpected updater generation count.' }
    foreach($generation in $generations) {
        $count++
        if ([IO.Path]::GetFileName($generation) -cne ('generation-{0:d4}' -f $count)) { throw 'Unrecognized updater generation sequence.' }
        $pins=[TrenvoqComponentReplaceIO]::PinDirectories($generation)
        try {
            Assert-TrenvoqComponentReplaceAcl $generation $true
            $record=Read-TrenvoqComponentRecord (Join-Path $generation 'selection.json')
            if ($null -eq $record) { throw 'Incomplete generation creation; preserve all evidence.' }
            $selection=ConvertFrom-Json -InputObject $record
            $oldCommit=Read-TrenvoqComponentRecord (Join-Path $head 'committed.json')
            $oldPrepared=Read-TrenvoqComponentRecord (Join-Path $head 'prepared.json')
            $oldRestore=Read-TrenvoqComponentRecord (Join-Path $head 'restored.json')
            $oldTerminal=$null
            $sealedHash=$null
            if ($selection.schema -eq 1 -and $null -eq $oldRestore) {
                $oldTerminal=$oldCommit
                $sealedHash=$selection.prior_commit_sha256
            } elseif ($selection.schema -eq 2 -and $selection.prior_terminal -ceq 'restored' -and $null -eq $oldCommit) {
                $oldTerminal=$oldRestore
                $sealedHash=$selection.prior_terminal_sha256
                if (-not [string]::IsNullOrEmpty($oldRestore)) {
                    $oldClaim=ConvertFrom-Json -InputObject $oldRestore
                    if (([TrenvoqComponentReplaceIO]::Seen((Join-Path $head 'failed.exe'))) -cne $oldClaim.new -or
                        ([TrenvoqComponentReplaceIO]::Seen((Join-Path $head 'previous.exe'))) -cne '') {
                        throw 'Historical restored artifacts do not match the sealed claim.'
                    }
                }
            }
            if ($selection.generation -ne $count -or
                $selection.claim -isnot [string] -or [string]::IsNullOrEmpty($selection.claim) -or
                [string]::IsNullOrEmpty($oldTerminal) -or $oldTerminal -cne $oldPrepared -or
                $sealedHash -cne (Get-TrenvoqGenerationRecordHash $oldTerminal) -or
                ($null -ne $latestSelection -and $latestSelection.claim -cne $oldTerminal)) {
                throw 'Generation history is incomplete or inconsistent.'
            }
            $head=$generation
            $latestSelection=$selection
        } finally { foreach($h in $pins) { $h.Dispose() } }
    }
    $prepared=Read-TrenvoqComponentRecord (Join-Path $head 'prepared.json')
    $committed=Read-TrenvoqComponentRecord (Join-Path $head 'committed.json')
    $restored=Read-TrenvoqComponentRecord (Join-Path $head 'restored.json')
    if (($null -ne $latestSelection -and $latestSelection.claim -ceq $desired) -or
        ($count -eq 0 -and $prepared -ceq $desired)) { return $head }
    if ($count -eq 0 -and $null -eq $prepared -and $null -eq $committed -and $null -eq $restored) {
        if (([TrenvoqComponentReplaceIO]::Seen((Join-Path $head 'previous.exe'))) -cne '' -or
            ([TrenvoqComponentReplaceIO]::Seen((Join-Path $head 'failed.exe'))) -cne '') { throw 'Unjournaled rollback bytes; preserve every file.' }
        return $head
    }

    # Advancing a head is explicitly requested by a trusted caller with both
    # signed descriptors. Never infer signed identity from on-disk JSON.
    if ($null -eq $VerifiedPrevious -or ($null -eq $committed -and $null -eq $restored) -or $count -ge 8) {
        throw 'Prior terminal descriptor required, or generation storage limit reached.'
    }
    $prior=ConvertFrom-Json -InputObject $(if ($null -ne $committed) {$committed} else {$restored})
    $priorStage=$prior.stage
    if ($priorStage -isnot [string] -or [IO.Path]::GetFileName($priorStage) -cne 'AuroraFox.exe' -or
        [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($priorStage)) -cnotmatch '^\.trenvoq-staging-[a-f0-9]{32}\z' -or
        -not [string]::Equals([IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($priorStage)),[IO.Path]::GetDirectoryName($Txn),[StringComparison]::OrdinalIgnoreCase) -or
        -not [string]::Equals([IO.Path]::GetFullPath($priorStage),$priorStage,[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Invalid prior stage evidence.'
    }
    $expected=Get-TrenvoqComponentClaimJson $VerifiedPrevious $Live $priorStage
    $actualLive=[TrenvoqComponentReplaceIO]::Seen($Live)
    $actualBackup=[TrenvoqComponentReplaceIO]::Seen((Join-Path $head 'previous.exe'))
    $actualQuarantine=[TrenvoqComponentReplaceIO]::Seen((Join-Path $head 'failed.exe'))
    $approved=Test-TrenvoqCommittedPredecessor $VerifiedPrevious $Next $expected $prepared $committed $restored $actualLive $actualBackup $actualQuarantine
    $approvedRestore=$false
    if ($null -ne $restored) {
        Assert-TrenvoqArchivedManifest (Join-Path $head 'signed-input.bin') $VerifiedPrevious.manifest_sha256
        $priorStageDirectory=[IO.Path]::GetDirectoryName($priorStage)
        $priorPins=[TrenvoqComponentReplaceIO]::PinDirectories($priorStageDirectory)
        try {
            Assert-TrenvoqComponentReplaceAcl $priorStageDirectory $true
            $approvedRestore=Test-TrenvoqRestoredPredecessor $VerifiedPrevious $Next $expected $prepared $committed $restored $actualLive $actualBackup $actualQuarantine ([TrenvoqComponentReplaceIO]::Seen($priorStage))
        } finally { foreach($h in $priorPins) { $h.Dispose() } }
    }
    if (($null -ne $latestSelection -and $latestSelection.claim -cne $expected) -or (-not $approved -and -not $approvedRestore) -or
        ([TrenvoqComponentReplaceIO]::Seen($Stage)) -cne "$($Next.new_bytes):$($Next.new_sha256)") {
        throw 'Prior terminal, exact installed base or stage proof failed; no retirement.'
    }
    # Logical retirement only: reserve a new child with an authoritative
    # receipt to its verified predecessor. All previous backups remain intact.
    $nextNumber=$count+1
    $nextRoot=Join-Path $Txn ('generation-{0:d4}' -f $nextNumber)
    if ($PreviewOnly) {
        if (Test-Path -LiteralPath $nextRoot) { throw 'Unexpected prospective generation.' }
        return $nextRoot
    }
    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($nextRoot)
    $nextPins=[TrenvoqComponentReplaceIO]::PinDirectories($nextRoot)
    try {
        Assert-TrenvoqComponentReplaceAcl $nextRoot $true
        if (@([IO.Directory]::EnumerateFileSystemEntries($nextRoot)).Count -ne 0) { throw 'Unrecognized existing generation.' }
        if ($approvedRestore) {
            $seal=[ordered]@{schema=2; generation=$nextNumber; prior_terminal='restored'; prior_terminal_sha256=(Get-TrenvoqGenerationRecordHash $restored); claim=$desired}
        } else {
            $seal=[ordered]@{schema=1; generation=$nextNumber; prior_commit_sha256=(Get-TrenvoqGenerationRecordHash $committed); claim=$desired}
        }
        Write-TrenvoqComponentRecord (Join-Path $nextRoot 'selection.json') (ConvertTo-Json -Compress -InputObject $seal)
    } finally { foreach($h in $nextPins) { $h.Dispose() } }
    return $nextRoot
}

function Open-TrenvoqComponentReplaceLease([string]$InstallRoot,[string]$StageRoot,[hashtable]$VerifiedSpec,[hashtable]$VerifiedPrevious,[switch]$PreviewOnly) {
    Assert-TrenvoqComponentReplaceSpec $VerifiedSpec
    Initialize-TrenvoqComponentReplaceIO
    $parent=[IO.Path]::GetDirectoryName($InstallRoot)
    if (-not [string]::Equals($parent,[IO.Path]::GetDirectoryName($StageRoot),[StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetFileName($StageRoot) -cnotmatch '^\.trenvoq-staging-[a-f0-9]{32}\z') { throw 'Expected the isolated same-parent component stage.' }
    $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($InstallRoot))
    if ($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -cne 'NTFS') { throw 'Expected a fixed NTFS volume.' }
    $parentPins=[TrenvoqComponentReplaceIO]::PinDirectories($parent)
    $installPins=$null; $stagePins=$null; $txPins=$null; $generationPins=$null; $handle=$null
    try {
        $installPins=[TrenvoqComponentReplaceIO]::PinDirectories($InstallRoot)
        $stagePins=[TrenvoqComponentReplaceIO]::PinDirectories($StageRoot)
        Assert-TrenvoqComponentReplaceAcl $parent $false
        Assert-TrenvoqComponentReplaceAcl $InstallRoot $false
        Assert-TrenvoqComponentReplaceAcl $StageRoot $true
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $identity=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($InstallRoot.ToLowerInvariant())))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
        $tx=Join-Path $parent ('.tq-upd-'+$identity.Substring(0,32))
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($tx)
        $txPins=[TrenvoqComponentReplaceIO]::PinDirectories($tx)
        Assert-TrenvoqComponentReplaceAcl $tx $true
        $handle=[TrenvoqComponentReplaceIO]::Lease((Join-Path $tx 'lease'))
        $live=Join-Path $InstallRoot 'AuroraFox.exe'
        $stageExe=Join-Path $StageRoot 'AuroraFox.exe'
        $generation=Resolve-TrenvoqComponentGeneration $tx $live $stageExe $VerifiedSpec $VerifiedPrevious -PreviewOnly:$PreviewOnly
        $pins=$parentPins.ToArray()+$installPins.ToArray()+$stagePins.ToArray()+$txPins.ToArray()
        if (-not $PreviewOnly) {
            $generationPins=[TrenvoqComponentReplaceIO]::PinDirectories($generation)
            $pins+=$generationPins.ToArray()
        }
        return @{
            Handle=$handle; Pins=$pins; TxnRoot=$tx; PreviewOnly=[bool]$PreviewOnly;
            Spec=$VerifiedSpec.Clone(); Root=$generation; Live=$live; Stage=$stageExe;
            Backup=(Join-Path $generation 'previous.exe'); Quarantine=(Join-Path $generation 'failed.exe');
            Prepared=(Join-Path $generation 'prepared.json'); Committed=(Join-Path $generation 'committed.json'); Restored=(Join-Path $generation 'restored.json');
            Receipt=(Join-Path $generation ('r-'+$VerifiedSpec.nonce.Substring(0,32)+'.ok'));
        }
    } catch {
        if ($handle) { $handle.Dispose() }
        foreach($group in @($generationPins,$txPins,$stagePins,$installPins,$parentPins)) { if ($group) { foreach($h in $group) { $h.Dispose() } } }
        throw
    }
}

function Complete-TrenvoqComponentReplaceLeaseReservation([hashtable]$Lease,[hashtable]$VerifiedPrevious) {
    if (-not $Lease.Handle -or $Lease.Handle.IsClosed -or $Lease.Handle.IsInvalid -or -not $Lease.PreviewOnly) {
        throw 'Exclusive preview lease required.'
    }
    $generation=Resolve-TrenvoqComponentGeneration $Lease.TxnRoot $Lease.Live $Lease.Stage $Lease.Spec $VerifiedPrevious
    if ($generation -cne $Lease.Root) { throw 'Generation changed during owner handoff.' }
    $pins=[TrenvoqComponentReplaceIO]::PinDirectories($generation)
    $Lease.Pins+=$pins.ToArray()
    $Lease.PreviewOnly=$false
}

function Close-TrenvoqComponentReplaceLease([hashtable]$Lease) {
    if ($Lease.Handle) { $Lease.Handle.Dispose() }
    foreach($h in $Lease.Pins) { if ($h) { $h.Dispose() } }
}

function Write-TrenvoqComponentRecord([string]$Path,[string]$Value) {
    $bytes=[Text.Encoding]::UTF8.GetBytes($Value)
    if ($bytes.Length -gt 8192) { throw 'Updater record too large.' }
    $stream=[IO.File]::Open($Path,'CreateNew','Write','None')
    try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}

function Read-TrenvoqComponentRecord([string]$Path) {
    $stream=$null
    try {
        $stream=[TrenvoqComponentReplaceIO]::Observe($Path)
        if ($stream.Length -le 0 -or $stream.Length -gt 8192) { throw 'Invalid updater record size.' }
        $reader=[IO.StreamReader]::new($stream,[Text.UTF8Encoding]::new($false,$true),$false,1024,$true)
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    } catch {
        $cause=$_.Exception
        while ($cause.InnerException) { $cause=$cause.InnerException }
        if ($cause -is [ComponentModel.Win32Exception] -and $cause.NativeErrorCode -eq 2) { return $null }
        throw
    } finally { if ($stream) { $stream.Dispose() } }
}

function Get-TrenvoqComponentObservedState([string]$Live,[string]$Stage,[string]$Backup,[string]$Quarantine,[string]$Old,[string]$New) {
    if ($Live -ceq $Old -and $Stage -ceq $New -and $Backup -ceq '' -and $Quarantine -ceq '') { return 'idle_old' }
    if ($Live -ceq $New -and $Stage -ceq '' -and $Backup -ceq $Old -and $Quarantine -ceq '') { return 'restore_replace' }
    if ($Live -ceq '' -and $Stage -cin @('',$New) -and $Backup -ceq $Old -and $Quarantine -ceq '') { return 'restore_absent' }
    if ($Live -ceq $Old -and $Stage -ceq '' -and $Backup -ceq '' -and $Quarantine -ceq $New) { return 'restored_old' }
    return 'hold'
}

function Invoke-TrenvoqComponentReplace {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][hashtable]$Lease,
        [Parameter(Mandatory=$true)][ValidateSet('Begin','Accept','Recover')][string]$Action,
        [Diagnostics.Process]$Candidate
    )
    if (-not $Lease.Handle -or $Lease.Handle.IsClosed -or $Lease.Handle.IsInvalid) { throw 'Exclusive updater lease required.' }
    if ($Lease.PreviewOnly) { throw 'Owner-approved reservation required.' }
    $spec=$Lease.Spec
    Assert-TrenvoqComponentReplaceSpec $spec
    $old="$($spec.old_bytes):$($spec.old_sha256)"
    $new="$($spec.new_bytes):$($spec.new_sha256)"
    $state=Get-TrenvoqComponentObservedState ([TrenvoqComponentReplaceIO]::Seen($Lease.Live)) ([TrenvoqComponentReplaceIO]::Seen($Lease.Stage)) ([TrenvoqComponentReplaceIO]::Seen($Lease.Backup)) ([TrenvoqComponentReplaceIO]::Seen($Lease.Quarantine)) $old $new
    $claimJson=Get-TrenvoqComponentClaimJson $spec $Lease.Live $Lease.Stage
    $prepared=Read-TrenvoqComponentRecord $Lease.Prepared
    $committed=Read-TrenvoqComponentRecord $Lease.Committed
    $restored=Read-TrenvoqComponentRecord $Lease.Restored
    if (($null -ne $prepared -and $prepared -cne $claimJson) -or
        ($null -ne $committed -and ($committed -cne $claimJson -or $prepared -cne $claimJson)) -or
        ($null -ne $restored -and ($restored -cne $claimJson -or $prepared -cne $claimJson -or $null -ne $committed))) { throw 'Unrecognized transaction evidence; preserve every file.' }
    if ($null -ne $restored) {
        if ($Action -ne 'Recover' -or ([TrenvoqComponentReplaceIO]::Seen($Lease.Live)) -cne $old -or
            ([TrenvoqComponentReplaceIO]::Seen($Lease.Backup)) -cne '') { throw 'Restored evidence conflicts with files; preserve every file.' }
        return @{state='old_ready_to_relaunch'; executable=$Lease.Live}
    }

    if ($Action -eq 'Begin') {
        if ($state -ne 'idle_old' -or $null -ne $prepared -or $null -ne $committed -or $null -ne (Read-TrenvoqComponentRecord $Lease.Receipt)) { throw 'Not a clean component transaction.' }
        Assert-TrenvoqComponentReplaceAcl $Lease.Live $false
        Assert-TrenvoqComponentReplaceAcl $Lease.Stage $false
        $oldId=[TrenvoqComponentReplaceIO]::Identify($Lease.Live)
        $newId=$null
        try {
            $newId=[TrenvoqComponentReplaceIO]::Identify($Lease.Stage)
            Write-TrenvoqComponentRecord $Lease.Prepared $claimJson
            if (([TrenvoqComponentReplaceIO]::Seen($Lease.Live)) -cne $old -or ([TrenvoqComponentReplaceIO]::Seen($Lease.Stage)) -cne $new -or
                ([TrenvoqComponentReplaceIO]::Seen($Lease.Backup)) -cne '') { throw 'Files changed before swap; recover conservatively.' }
            $liveCheck=[TrenvoqComponentReplaceIO]::Identify($Lease.Live)
            $stageCheck=$null
            try {
                $stageCheck=[TrenvoqComponentReplaceIO]::Identify($Lease.Stage)
                if (([TrenvoqComponentReplaceIO]::Identity($oldId)) -cne ([TrenvoqComponentReplaceIO]::Identity($liveCheck)) -or
                    ([TrenvoqComponentReplaceIO]::Identity($newId)) -cne ([TrenvoqComponentReplaceIO]::Identity($stageCheck))) { throw 'Executable identities changed before swap.' }
                [IO.File]::Replace($Lease.Stage,$Lease.Live,$Lease.Backup,$false)
            } finally { if ($stageCheck) { $stageCheck.Dispose() }; $liveCheck.Dispose() }
        } finally { if ($newId) { $newId.Dispose() }; $oldId.Dispose() }
        if (([TrenvoqComponentReplaceIO]::Seen($Lease.Live)) -cne $new -or ([TrenvoqComponentReplaceIO]::Seen($Lease.Backup)) -cne $old) { throw 'Post-swap verification failed; recover conservatively.' }
        return @{state='await_bound_startup'; executable=$Lease.Live; receipt=$Lease.Receipt; version=$spec.target_version; nonce=$spec.nonce}
    }

    if ($null -ne $committed) {
        if ($state -ne 'restore_replace') { throw 'Committed evidence conflicts with files; preserve every file.' }
        return @{state='already_committed'; retained_backup=$Lease.Backup}
    }
    if ($prepared -cne $claimJson) { throw 'No exact prepared transaction; no recovery mutation.' }

    if ($Action -eq 'Accept') {
        if ($state -ne 'restore_replace') { throw "Prepared target and rollback state not confirmed ($state)." }
        if ($null -eq $Candidate) { throw 'Candidate process was never launched.' }
        if ($Candidate.HasExited) { throw "Candidate process exited before readiness (code $($Candidate.ExitCode))." }
        if (-not [string]::Equals($Candidate.MainModule.FileName,$Lease.Live,[StringComparison]::OrdinalIgnoreCase)) { throw 'Candidate process image did not match the verified target.' }
        $expected="ok|$($spec.target_version)|$($spec.nonce)|$($Candidate.Id)"
        if ((Read-TrenvoqComponentRecord $Lease.Receipt) -cne $expected -or $Candidate.HasExited -or
            ([TrenvoqComponentReplaceIO]::Seen($Lease.Live)) -cne $new) { throw 'Bound startup proof not verified.' }
        Write-TrenvoqComponentRecord $Lease.Committed $claimJson
        return @{state='committed'; retained_backup=$Lease.Backup}
    }

    # Caller must stop any known candidate and wait before requesting recovery.
    # No force flag, clobber fallback, or unconditional cleanup is permitted.
    switch -CaseSensitive ($state) {
        'restore_replace' { [IO.File]::Replace($Lease.Backup,$Lease.Live,$Lease.Quarantine,$false) }
        'restore_absent' { [IO.File]::Move($Lease.Backup,$Lease.Live) }
        'restored_old' {}
        'idle_old' {}
        default { throw 'Uncertain executable state; preserve every artifact.' }
    }
    if (([TrenvoqComponentReplaceIO]::Seen($Lease.Live)) -cne $old) { throw 'Rollback verification failed; do not relaunch.' }
    Write-TrenvoqComponentRecord $Lease.Restored $claimJson
    return @{state='old_ready_to_relaunch'; executable=$Lease.Live}
}
