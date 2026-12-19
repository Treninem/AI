# Disposable Windows integration: real lease/files/image handles/rename; test-only readiness.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}
$native = @('generation_image_native_fixture.cs','generation_transaction_native_fixture.cs','generation_readiness_native_fixture.cs','generation_godot_preflight_native_fixture.cs') |
    ForEach-Object { Join-Path (Join-Path $PSScriptRoot 'fixtures') $_ }
Add-Type -Path $native
function Assert-Fixture([bool] $Condition, [string] $Failure) {
    if (-not $Condition) { throw $Failure }
}
function Expect-FixtureFailure([scriptblock] $Action, [string] $Reason) {
    try { & $Action } catch {
        if ($_.Exception.GetBaseException().Message -ceq $Reason) { return }
        throw
    }
    throw "Expected fixture failure: $Reason"
}
function StringHash([string] $Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($Text))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Write-DurableFixture([string] $Path, [string] $Text) {
    $stream = [IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
    try { $bytes = $utf8.GetBytes($Text); $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}
function Stage-Fixture([string] $Name, [string] $Version) {
    $destination = Join-Path $store $Name
    [void][IO.Directory]::CreateDirectory((Join-Path $destination 'api'))
    [void][IO.Directory]::CreateDirectory((Join-Path $destination 'computer'))
    $a = '# fixture API-' + $Version
    $b = '# fixture computer-' + $Version
    $to = [IO.FileStream]::new((Join-Path $destination 'AuroraFox.exe'),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
    try {
        $from = [IO.File]::OpenRead($sourcePath)
        try { $from.CopyTo($to); $to.Flush($true) } finally { $from.Dispose() }
    } finally { $to.Dispose() }
    Write-DurableFixture (Join-Path $destination 'api/install_api.ps1') $a
    Write-DurableFixture (Join-Path $destination 'computer/install_computer.ps1') $b
    return [string[]]@($source.Hash, (StringHash $a), (StringHash $b))
}

$utf8 = [Text.UTF8Encoding]::new($false,$true)
$fixture = Join-Path $env:RUNNER_TEMP ('tqtx-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($fixture)))
Assert-Fixture ($ntfs.DriveType -eq 'Fixed' -and $ntfs.DriveFormat -eq 'NTFS') 'Fixed local NTFS required'
$rootName = Join-Path $fixture 'AuroraFox'
$store = Join-Path $rootName '.tq-generations'
$sourcePath = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
$oldName = [TrenvoqNativeTransactionFixture]::OldName
$newName = [TrenvoqNativeTransactionFixture]::NewName
$protected = @{
    'core_runtime/engine/aurorafox-core.gguf' = 'small-original-model-sentinel'
    'profile/chat.sqlite' = 'synthetic-profile-sentinel'
    'unins000.exe' = 'synthetic-uninstaller-sentinel'
}
$source = $null
$tx = $null
$old = $null
$new = $null
$otherChild = $null
$goodChild = $null
try {
    [void][IO.Directory]::CreateDirectory($store)
    foreach ($subpath in $protected.Keys) {
        $path = Join-Path $rootName $subpath
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path,$protected[$subpath],$utf8)
    }
    $source = [TrenvoqGenerationImageFixtureNative]::Open($sourcePath,$false,$true,$true)
    $oldCatalog = Stage-Fixture $oldName '5'
    Write-DurableFixture (Join-Path $rootName 'active') ($oldName + [char]10)
    $tx = [TrenvoqNativeTransactionFixture]::new($rootName)
    $leaseBlocked = $false
    try {
        $otherLease = [IO.File]::Open((Join-Path $rootName 'owner.lease'),[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $otherLease.Dispose()
    } catch [IO.IOException] { $leaseBlocked = $true }
    Assert-Fixture $leaseBlocked 'Second writer obtained the retained lease'
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Old pointer not selected before staging'
    $old = $tx.Pin($oldName,$oldCatalog)

    $newCatalog = Stage-Fixture $newName '9'
    $new = $tx.Pin($newName,$newCatalog)
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Staging itself changed the pointer'

    $otherChild = [TrenvoqGenerationImageFixtureNative]::CreateFixtureProbe($old.ExecutablePath,$old.Executable,$old.ExecutableVersion)
    $goodChild = [TrenvoqGenerationImageFixtureNative]::CreateFixtureProbe($new.ExecutablePath,$new.Executable,$new.ExecutableVersion)
    Assert-Fixture ($otherChild.ProcessId -ne $goodChild.ProcessId) 'Fixture workers not independent'
    Expect-FixtureFailure { [void]$tx.IssueSubstitutedReceipt($old,$new,$otherChild) } 'Image does not match held artifact identity'
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Wrong child changed the pointer'

    $receipt = $tx.IssueSubstitutedReceipt($old,$new,$goodChild)
    Expect-FixtureFailure { $tx.Commit($receipt,$otherChild) } 'Receipt not issued for this lease and child'
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Wrong claimant changed the pointer'
    $tx.Commit($receipt,$goodChild)
    Assert-Fixture ($tx.Current() -ceq $newName) 'Exact commit not visible'

    $tx.RollbackCommittedFixture()
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Rollback did not restore exact old pointer'
    Expect-FixtureFailure { $tx.Commit($receipt,$goodChild) } 'Receipt not issued for this lease and child'
    Assert-Fixture ($tx.Timeline() -ceq 'exclusive-lease,owned-exact-child:fixture-readiness-issued,final-complete-and-exact-worker,committed,fenced-exact-worker,restored-exact-previous') 'Native transition ordering differs'
    foreach ($subpath in $protected.Keys) {
        $after = [IO.File]::ReadAllText((Join-Path $rootName $subpath),$utf8)
        Assert-Fixture ($after -ceq $protected[$subpath]) 'Protected synthetic content changed'
    }
    Write-Output 'TRENVOQ_WINDOWS_GENERATION_TRANSACTION_NATIVE_FIXTURE_OK ntfs=true lease=true wrong_worker_denied=true pointer_cas=true rollback=true child_suspended=true readiness=substituted_fixture app_code_run=false'
} finally {
    try {
        try { if ($null -ne $goodChild) { $goodChild.Dispose() } }
        finally { if ($null -ne $otherChild) { $otherChild.Dispose() } }
    } finally {
        if ($null -ne $new) { $new.Dispose() }
        if ($null -ne $old) { $old.Dispose() }
        if ($null -ne $tx) { $tx.Dispose() }
        if ($null -ne $source) { $source.Dispose() }
        if ([IO.Directory]::Exists($fixture)) { [IO.Directory]::Delete($fixture, $true) }
    }
}
