[CmdletBinding()]
param([string]$ContenderAnchor)
$ErrorActionPreference='Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP -or $PSVersionTable.PSEdition -cne 'Desktop') {
    throw 'Dedicated native Windows Actions runner with Windows PowerShell only.'
}
. (Join-Path $PSScriptRoot '..\update\windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'windows_managed_cache_native_fixture.cs'))) -Language CSharp
$runner=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
function Open-Cache($anchor,$pins) {
    return [TrenvoqManagedCacheProof]::new((Join-Path $anchor 'managed-cache'),$pins[$pins.Count-1])
}
function Assert($truth,[string]$message) { if (-not $truth) { throw $message } }
function ExpectRefusal([scriptblock]$action,[string]$label) {
    try { & $action | Out-Null } catch { return }
    throw "$label unexpectedly accepted"
}
function ExpectSharingFence([scriptblock]$action,[string]$label) {
    try { & $action | Out-Null } catch {
        $e=$_.Exception.GetBaseException()
        if ($e -is [IO.IOException] -and ($e.HResult -band 0xFFFF) -in @(32,33)) { return }
        throw
    }
    throw "$label bypassed the held file handle"
}
if ($ContenderAnchor) {
    $ContenderAnchor=[IO.Path]::GetFullPath($ContenderAnchor).TrimEnd('\')
    if (-not [string]::Equals([IO.Path]::GetDirectoryName($ContenderAnchor),$runner,[StringComparison]::OrdinalIgnoreCase) -or
        [IO.Path]::GetFileName($ContenderAnchor) -cnotmatch '^tq-cache-proof-[a-f0-9]{32}$') { throw 'Invalid fixture challenger path.' }
    $pins=[TrenvoqComponentReplaceIO]::PinDirectories($ContenderAnchor)
    try {
        try {
            $other=Open-Cache $ContenderAnchor $pins
            $other.Dispose()
            exit 0
        } catch {
            $e=$_.Exception.GetBaseException()
            if ($e -is [ComponentModel.Win32Exception] -and $e.NativeErrorCode -in @(32,33)) { exit 32 }
            throw
        }
    } finally { foreach ($h in $pins) { $h.Dispose() } }
}

$anchor=Join-Path $runner ('tq-cache-proof-'+[Guid]::NewGuid().ToString('N'))
$root=Join-Path $anchor 'managed-cache'
$digest='a'*64
$content=Join-Path $root $digest
$canonical=Join-Path $content 'p-000.partial'
$secondary=Join-Path $content 'p-001.partial'
$outsider=Join-Path $anchor 'outside.txt'
$lease=$null
$pins=$null
try {
    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($anchor)
    $pins=[TrenvoqComponentReplaceIO]::PinDirectories($anchor)
    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($root)
    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($content)
    $lease=Open-Cache $anchor $pins
    $first=$lease.AppendFixture($digest,0,0,[byte[]]@(1,2))
    Assert ($first -eq 2) 'First exact partial write failed'
    ExpectRefusal { $lease.AppendFixture($digest,0,0,[byte[]]@(99)) } 'offset zero on existing bytes'
    $second=$lease.AppendFixture($digest,0,2,[byte[]]@(3,4))
    Assert ($second -eq 4 -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($canonical)) -ceq 'AQIDBA==') 'Resume wrote wrong bytes'

    # Retain exactly one handle while a synthetic source checks open/rename fencing.
    $streamPartial=Join-Path $content 'p-002.partial'
    $streamFinal=Join-Path $content 'p-002.ok'
    $attemptedMove=Join-Path $content 'attacker-rename.fixture'
    $streamBytes=[byte[]]@(1,2,3,4)
    $hasher=[Security.Cryptography.SHA256]::Create()
    try { $streamHash=[BitConverter]::ToString($hasher.ComputeHash($streamBytes)).Replace('-','').ToLowerInvariant() }
    finally { $hasher.Dispose() }
    [void]$lease.AppendFixture($digest,2,0,[byte[]]@(1,2))
    $during=[Action]{
        ExpectSharingFence { $other=[IO.File]::Open($streamPartial,'Open','ReadWrite','ReadWrite,Delete'); $other.Dispose() } 'other writer open'
        ExpectSharingFence { [IO.File]::Move($streamPartial,$attemptedMove) } 'same-directory path rename'
    }
    $synthetic=[TrenvoqCacheFixtureReadStream]::new([byte[]]@(3,4),$during)
    try { $promoted=$lease.StreamVerifyPromoteFixture($digest,2,2,4,$streamHash,$synthetic) }
    finally { $synthetic.Dispose() }
    Assert ($promoted -eq 4 -and -not [IO.File]::Exists($streamPartial) -and -not [IO.File]::Exists($attemptedMove) -and
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($streamFinal)) -ceq 'AQIDBA==') 'Verified handle-owned promotion did not preserve the exact bytes'

    $collision=Join-Path $content 'p-003.ok'
    [IO.File]::WriteAllText($collision,'do not replace')
    $synthetic=[IO.MemoryStream]::new($streamBytes,$false)
    try {
        $collisionRefused=$false
        try { [void]$lease.StreamVerifyPromoteFixture($digest,3,0,4,$streamHash,$synthetic) }
        catch {
            $e=$_.Exception.GetBaseException()
            if ($e -isnot [ComponentModel.Win32Exception] -or $e.NativeErrorCode -notin @(80,183)) { throw }
            $collisionRefused=$true
        }
        Assert ($collisionRefused -and [IO.File]::ReadAllText($collision) -ceq 'do not replace' -and
            [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $content 'p-003.partial'))) -ceq 'AQIDBA==') 'Native promotion overwrote collision or changed verified partial'
    } finally { $synthetic.Dispose() }

    $synthetic=[IO.MemoryStream]::new($streamBytes,$false)
    try { ExpectRefusal { $lease.StreamVerifyPromoteFixture($digest,4,0,4,('0'*64),$synthetic) } 'wrong completed part SHA' }
    finally { $synthetic.Dispose() }
    $synthetic=[IO.MemoryStream]::new([byte[]]@(1,2,3),$false)
    try { ExpectRefusal { $lease.StreamVerifyPromoteFixture($digest,5,0,4,$streamHash,$synthetic) } 'short part stream' }
    finally { $synthetic.Dispose() }
    $synthetic=[IO.MemoryStream]::new([byte[]]@(1,2,3,4,5),$false)
    try { ExpectRefusal { $lease.StreamVerifyPromoteFixture($digest,6,0,4,$streamHash,$synthetic) } 'overlong part stream' }
    finally { $synthetic.Dispose() }
    foreach ($index in @(4,5,6)) {
        Assert (-not [IO.File]::Exists((Join-Path $content ('p-{0:d3}.ok' -f $index)))) 'Unverified stream was promoted'
    }
    Assert ((Get-Item -LiteralPath (Join-Path $content 'p-006.partial')).Length -eq 4) 'Overlong source exceeded bounded writer length'
    Write-Output 'TRENVOQ_WINDOWS_MANAGED_STREAM_PROOF_OK handle=true resume=true other_writer_fenced=true rename_fence=true no_overwrite=true bad_digest=true bounds=true'

    $heldPartial=Join-Path $content 'p-010.partial'
    $heldFinal=Join-Path $content 'p-010.ok'
    $part=$lease.OpenIncrementalPart($digest,10,4,$streamHash)
    try {
        Assert ($part.Offset() -eq 0) 'Fresh incremental part was not empty'
        ExpectRefusal { $lease.OpenIncrementalPart($digest,11,4,$streamHash) } 'parallel part on one lease'
        $part.Append(0,[byte[]]@(1,2))
        ExpectRefusal { $part.Append(0,[byte[]]@(3)) } 'stale incremental offset'
        ExpectRefusal { $part.Finish() } 'truncated incremental finish'
        ExpectSharingFence { $other=[IO.File]::Open($heldPartial,'Open','ReadWrite','ReadWrite,Delete'); $other.Dispose() } 'writer between API calls'
        ExpectSharingFence { [IO.File]::Move($heldPartial,$attemptedMove) } 'rename between API calls'
    } finally { $part.Dispose() }
    $lease.Dispose()
    $lease=Open-Cache $anchor $pins
    $part=$lease.OpenIncrementalPart($digest,10,4,$streamHash)
    try {
        Assert ($part.Offset() -eq 2) 'Incremental part did not resume after writer close'
        ExpectRefusal { $part.Append(2,[byte[]]@(3,4,5)) } 'incremental part overrun'
        $part.Append(2,[byte[]]@(3,4))
        $part.Finish()
        ExpectRefusal { $part.Append(4,[byte[]]@(5)) } 'append after seal'
    } finally { $part.Dispose() }
    $part=$lease.OpenIncrementalPart($digest,10,4,$streamHash)
    try {
        Assert ($part.Offset() -eq 4) 'Sealed part did not report complete verified size'
        $part.Finish()
    } finally { $part.Dispose() }
    ExpectRefusal { $lease.OpenIncrementalPart($digest,10,4,('0'*64)) } 'different digest on sealed cache'
    Assert (-not [IO.File]::Exists($heldPartial) -and -not [IO.File]::Exists($attemptedMove) -and
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($heldFinal)) -ceq 'AQIDBA==') 'Incremental seal changed fixture bytes'
    $part=$lease.OpenIncrementalPart($digest,11,4,('0'*64))
    try {
        $part.Append(0,$streamBytes)
        ExpectRefusal { $part.Finish() } 'incorrect incremental content hash'
    } finally { $part.Dispose() }
    Assert (-not [IO.File]::Exists((Join-Path $content 'p-011.ok'))) 'Bad incremental content promoted'
    Write-Output 'TRENVOQ_WINDOWS_MANAGED_INCREMENTAL_PART_OK resume=true held_between_calls=true seal=true corrupt_refused=true'

    $nativePS=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    & $nativePS -NoProfile -NonInteractive -File $PSCommandPath -ContenderAnchor $anchor
    Assert ($LASTEXITCODE -eq 32) 'A second native process did not encounter the writer lock'
    [IO.File]::WriteAllText($outsider,'never overwrite')
    New-Item -ItemType HardLink -Path $secondary -Target $outsider | Out-Null
    ExpectRefusal { $lease.AppendFixture($digest,1,15,[byte[]]@(7)) } 'hard-linked partial'
    Assert ([IO.File]::ReadAllText($outsider) -ceq 'never overwrite') 'Outside file bytes changed'
    Remove-Item -LiteralPath $secondary

    [void]$lease.AppendFixture($digest,1,0,[byte[]]@(8))
    Set-Content -LiteralPath $secondary -Stream 'fixture' -Value 'not cache content'
    ExpectRefusal { $lease.AppendFixture($digest,1,1,[byte[]]@(7)) } 'ADS leaf'
    Remove-Item -LiteralPath $secondary -Stream 'fixture'
    Move-Item -LiteralPath $secondary -Destination (Join-Path $content 'alias-case.tmp')
    Move-Item -LiteralPath (Join-Path $content 'alias-case.tmp') -Destination (Join-Path $content 'P-001.partial')
    ExpectRefusal { $lease.AppendFixture($digest,1,1,[byte[]]@(7)) } 'case alias'
    Remove-Item -LiteralPath (Join-Path $content 'P-001.partial')

    [IO.File]::WriteAllBytes($secondary,[byte[]]@(8))
    ExpectRefusal { $lease.AppendFixture($digest,1,1,[byte[]]@(7)) } 'unknown inherited ACL partial'
    Remove-Item -LiteralPath $secondary
    New-Item -ItemType SymbolicLink -Path $secondary -Target $outsider | Out-Null
    ExpectRefusal { $lease.AppendFixture($digest,1,15,[byte[]]@(7)) } 'symlink leaf'
    Remove-Item -LiteralPath $secondary
    $redirected=Join-Path $root ('b'*64)
    New-Item -ItemType Junction -Path $redirected -Target $content | Out-Null
    try { ExpectRefusal { $lease.AppendFixture(('b'*64),0,4,[byte[]]@(7)) } 'digest junction' }
    finally { & (Join-Path $env:SystemRoot 'System32\cmd.exe') /d /c ('rmdir "'+$redirected+'"'); if ($LASTEXITCODE -ne 0) { throw 'Fixture junction cleanup failed.' } }
    $lease.Dispose()
    $lease=$null
    & $nativePS -NoProfile -NonInteractive -File $PSCommandPath -ContenderAnchor $anchor
    Assert ($LASTEXITCODE -eq 0) 'Writer lease did not release across processes'
    Assert ([Convert]::ToBase64String([IO.File]::ReadAllBytes($canonical)) -ceq 'AQIDBA==') 'Refused cache cases mutated valid partial'
    Write-Output 'TRENVOQ_WINDOWS_MANAGED_CACHE_PROOF_OK private=true single_writer=true handle_write=true resume=true ads=true hardlink=true reparse=true'
    exit 0
} finally {
    if ($lease) { $lease.Dispose() }
    if ($pins) { foreach ($h in $pins) { $h.Dispose() } }
    if ([IO.Directory]::Exists($anchor)) { [IO.Directory]::Delete($anchor,$true) }
}
