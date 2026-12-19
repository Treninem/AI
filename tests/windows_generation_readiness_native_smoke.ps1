# Disposable Windows exact image, actual benign fixture readiness and pointer lifecycle.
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
function Build-FixtureChild([string] $Label, [string] $Version) {
    $assembly = Join-Path $fixture ("fixture-$Label-version.cs")
    $binary = Join-Path $fixture ("fixture-$Label.exe")
    $lines = 'using System.Reflection; [assembly: AssemblyVersion("{0}")] [assembly: AssemblyFileVersion("{0}")]' -f $Version
    Write-DurableFixture $assembly $lines
    $source = Join-Path (Join-Path $PSScriptRoot 'fixtures') 'generation_ready_fixture_child.cs'
    & $compiler /nologo /target:exe /optimize+ "/out:$binary" $source $assembly
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $binary)) { throw "Fixture compile failed: $Label" }
    return $binary
}
function Stage-Fixture([string] $Name, [string] $Version, [string] $SourcePath) {
    $sourcePin = [TrenvoqGenerationImageFixtureNative]::Open($SourcePath,$false,$true)
    try {
        $destination = Join-Path $store $Name
        [void][IO.Directory]::CreateDirectory((Join-Path $destination 'api'))
        [void][IO.Directory]::CreateDirectory((Join-Path $destination 'computer'))
        $a = '# fixture API-' + $Version
        $b = '# fixture computer-' + $Version
        $to = [IO.FileStream]::new((Join-Path $destination 'AuroraFox.exe'),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
        try {
            $from = [IO.File]::OpenRead($SourcePath)
            try { $from.CopyTo($to); $to.Flush($true) } finally { $from.Dispose() }
        } finally { $to.Dispose() }
        Write-DurableFixture (Join-Path $destination 'api/install_api.ps1') $a
        Write-DurableFixture (Join-Path $destination 'computer/install_computer.ps1') $b
        return [string[]]@($sourcePin.Hash, (StringHash $a), (StringHash $b))
    } finally { $sourcePin.Dispose() }
}

$utf8 = [Text.UTF8Encoding]::new($false,$true)
$fixture = Join-Path $env:RUNNER_TEMP ('tqtx-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($fixture)))
Assert-Fixture ($ntfs.DriveType -eq 'Fixed' -and $ntfs.DriveFormat -eq 'NTFS') 'Fixed local NTFS required'
$rootName = Join-Path $fixture 'AuroraFox'
$store = Join-Path $rootName '.tq-generations'
$windowsDir = [IO.Directory]::GetParent([Environment]::SystemDirectory).FullName
$compiler = Join-Path $windowsDir 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
if (-not (Test-Path -LiteralPath $compiler)) { throw 'Fixture requires in-box x64 csc.exe on disposable runner.' }
$oldName = [TrenvoqNativeTransactionFixture]::OldName
$newName = [TrenvoqNativeTransactionFixture]::NewName
$protected = @{
    'core_runtime/engine/aurorafox-core.gguf' = 'small-original-model-sentinel'
    'profile/chat.sqlite' = 'synthetic-profile-sentinel'
    'unins000.exe' = 'synthetic-uninstaller-sentinel'
}
$tx = $null
$old = $null
$new = $null
$otherChild = $null
$actual = $null
$silent = $null
$wrong = $null
try {
    [void][IO.Directory]::CreateDirectory($store)
    foreach ($subpath in $protected.Keys) {
        $path = Join-Path $rootName $subpath
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path,$protected[$subpath],$utf8)
    }
    $oldExe = Build-FixtureChild 'old' '1.5.0.5'
    $newExe = Build-FixtureChild 'new' '1.5.0.9'
    $oldCatalog = Stage-Fixture $oldName '5' $oldExe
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

    $newCatalog = Stage-Fixture $newName '9' $newExe
    $new = $tx.Pin($newName,$newCatalog)
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Staging itself changed the pointer'

    # The exact fixture runs but intentionally sends no readiness. No pointer handoff.
    $silent = $tx.BeginObservedFixture($old,$new,$true)
    Expect-FixtureFailure { [void]$tx.IssueObservedReceipt($silent,1500) } 'Fixture child did not report readiness'
    $tx.AbandonObservedFixture($silent)
    $silent = $null
    Assert-Fixture ($tx.Current() -ceq $oldName) 'No-ready case moved the stable pointer'

    # Same image, same protocol nonce, but a distinct OS process cannot report for the intended child.
    $wrong = $tx.BeginObservedFixture($old,$new,$true)
    $otherChild = $wrong.StartWrongFixturePeer($new.ExecutablePath,$new.Executable,$new.ExecutableVersion)
    Expect-FixtureFailure { [void]$tx.IssueObservedReceipt($wrong,10000) } 'Wrong native pipe peer'
    $otherChild.Dispose()
    $otherChild = $null
    $tx.AbandonObservedFixture($wrong)
    $wrong = $null
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Wrong peer moved the stable pointer'

    # The exact intended child itself sent a mismatching nonce.
    $wrong = $tx.BeginObservedFixture($old,$new,$false,$true)
    Expect-FixtureFailure { [void]$tx.IssueObservedReceipt($wrong,10000) } 'Wrong readiness nonce or version'
    $tx.AbandonObservedFixture($wrong)
    $wrong = $null
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Wrong nonce moved the stable pointer'

    $actual = $tx.BeginObservedFixture($old,$new,$false)
    $receipt = $tx.IssueObservedReceipt($actual,10000)
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Readiness alone moved the stable pointer'
    Expect-FixtureFailure { [void]$tx.IssueObservedReceipt($actual,10000) } 'Observed readiness out of sequence'
    $tx.CommitObservedReceipt($receipt,$actual)
    Assert-Fixture ($tx.Current() -ceq $newName) 'Exact commit not visible'

    $tx.RollbackCommittedFixture()
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Rollback did not restore exact old pointer'
    Expect-FixtureFailure { $tx.CommitObservedReceipt($receipt,$actual) } 'Receipt not issued for this lease and child'
    Assert-Fixture ($tx.Timeline() -ceq 'exclusive-lease,owned-exact-child:actual-fixture-pipe-readiness,final-complete-and-exact-worker,committed,fenced-exact-worker,restored-exact-previous') 'Native transition ordering differs'
    foreach ($subpath in $protected.Keys) {
        $after = [IO.File]::ReadAllText((Join-Path $rootName $subpath),$utf8)
        Assert-Fixture ($after -ceq $protected[$subpath]) 'Protected synthetic content changed'
    }
    Write-Output 'TRENVOQ_WINDOWS_GENERATION_READINESS_NATIVE_FIXTURE_OK readiness=actual_benign_child wrong_peer_denied=true wrong_nonce_denied=true no_ready_denied=true pointer_cas=true rollback=true product_code_run=false'
} finally {
    try { if ($null -ne $otherChild) { $otherChild.Dispose() } }
    finally {
        if ($null -ne $tx) { $tx.Dispose() }
        if ($null -ne $new) { $new.Dispose() }
        if ($null -ne $old) { $old.Dispose() }
        if ([IO.Directory]::Exists($fixture)) { [IO.Directory]::Delete($fixture, $true) }
    }
}
