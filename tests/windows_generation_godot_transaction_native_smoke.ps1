# Real inert Godot readiness -> real native transaction, only in disposable CI.
param([Parameter(Mandatory)][string] $GodotConsole)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}
$GodotConsole = (Resolve-Path $GodotConsole).Path
if (-not (Select-String -LiteralPath 'project.godot' -Pattern '^config/name="TRENVOQ Generation CI Fixture"$' -Quiet) -or
    -not (Select-String -LiteralPath 'project.godot' -Pattern '^run/main_scene="res://fixture/boot_fixture.tscn"$' -Quiet)) {
    throw 'Expected disposable Godot boot fixture overlay.'
}
$native = @('generation_image_native_fixture.cs','generation_readiness_native_fixture.cs','generation_godot_preflight_native_fixture.cs','generation_transaction_native_fixture.cs') |
    ForEach-Object { Join-Path (Join-Path $PSScriptRoot 'fixtures') $_ }
Add-Type -Path $native
function Assert-Fixture([bool] $Condition,[string] $Reason) {
    if (-not $Condition) { throw $Reason }
}
function Expect-FixtureFailure([scriptblock] $Action,[string] $Reason) {
    try { & $Action } catch {
        if ($_.Exception.GetBaseException().Message -ceq $Reason) { return }
        throw
    }
    throw "Expected fixture failure: $Reason"
}

function Write-FixtureFile([string] $Path,[string] $Text) {
    $stream = [IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
    try { $bytes = $utf8.GetBytes($Text); $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}
function StringHash([string] $Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($Text))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Stage-GodotFixture([string] $Name,[string] $Tag) {
    $destination = Join-Path $store $Name
    [void][IO.Directory]::CreateDirectory((Join-Path $destination 'api'))
    [void][IO.Directory]::CreateDirectory((Join-Path $destination 'computer'))
    $a = '# synthetic API ' + $Tag
    $b = '# synthetic computer ' + $Tag
    $from = [IO.File]::OpenRead($exe)
    try {
        $to = [IO.FileStream]::new((Join-Path $destination 'AuroraFox.exe'),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
        try { $from.CopyTo($to); $to.Flush($true) } finally { $to.Dispose() }
    } finally { $from.Dispose() }
    Write-FixtureFile (Join-Path $destination 'api/install_api.ps1') $a
    Write-FixtureFile (Join-Path $destination 'computer/install_computer.ps1') $b
    return [string[]]@($image.Hash,(StringHash $a),(StringHash $b))
}

$root = Join-Path $env:RUNNER_TEMP ('tqgdp-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($root)))
Assert-Fixture ($ntfs.DriveType -eq 'Fixed' -and $ntfs.DriveFormat -eq 'NTFS') 'Fixed local NTFS required'
$exeDir = Join-Path $root 'stage'
$exe = Join-Path $exeDir 'AuroraFox.exe'
$version = '1.5.0.5'
$install = Join-Path $root 'test-install'
$store = Join-Path $install '.tq-generations'
$pointer = Join-Path $install 'active'
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$oldName = [TrenvoqNativeTransactionFixture]::OldName
$newName = [TrenvoqNativeTransactionFixture]::NewName
$presets = Join-Path (Get-Location) 'export_presets.cfg'
$baseline = [IO.File]::ReadAllText($presets)
$firstPreset = [regex]::new('(?s)\A(\[preset\.0\].*?)(?=\[preset\.1\])')
$m = $firstPreset.Match($baseline)
Assert-Fixture ($m.Success -and $m.Value.Contains('name="Windows Desktop"')) 'Expected first Windows preset'
$windows = $m.Value
$feature = [regex]::new('(?m)^custom_features=""(?=\r?$)')
$windowsNew = $feature.Replace($windows,'custom_features="trenvoq_generation_ci,trenvoq_generation_ci_native_preflight"',1)
Assert-Fixture ($windowsNew -cne $windows) 'Windows feature line did not change'
foreach ($name in @('file_version','product_version','modify_resources')) {
    $rx = [regex]::new("(?m)^application/$name=.*(?:\r?\n|\z)")
    $windowsNew = $rx.Replace($windowsNew,'')
}
# Only this temporary debug preset is edited; the Windows exporter writes PE version metadata.
$windowsNew = $windowsNew.TrimEnd() + [Environment]::NewLine + "application/file_version=" + '"' + $version + '"' + [Environment]::NewLine +
    "application/product_version=" + '"' + $version + '"' + [Environment]::NewLine + "application/modify_resources=true" + [Environment]::NewLine + [Environment]::NewLine
$environment = @{}
foreach ($key in @('APPDATA','LOCALAPPDATA','AURORAFOX_PROMOTION_API_URL','AURORAFOX_PROMOTION_API_TOKEN')) {
    $environment[$key] = [Environment]::GetEnvironmentVariable($key)
}
$tx = $null
$dirPin = $null
$rootPin = $null
$image = $null
$old = $null
$new = $null
$negative = $null
$positive = $null
try {
    [void][IO.Directory]::CreateDirectory($exeDir)
    [void][IO.Directory]::CreateDirectory($store)
    $protected = @{
        'core_runtime/engine/aurorafox-core.gguf' = 'unchanged-model';
        'profile/chat.sqlite' = 'unchanged-profile';
        'unins000.exe' = 'unchanged-uninstaller'
    }
    foreach ($key in $protected.Keys) {
        $sentinel = Join-Path $install $key
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($sentinel))
        Write-FixtureFile $sentinel $protected[$key]
    }
    [IO.File]::WriteAllText($presets,($windowsNew + $baseline.Substring($m.Length)))
    & $GodotConsole --headless --path . --export-debug 'Windows Desktop' $exe
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) { throw 'Disposable Debug export failed' }
    Assert-Fixture (-not (Test-Path -LiteralPath (Join-Path $exeDir 'AuroraFox.pck'))) 'Expected one embedded debug executable'
    $rootPin = [TrenvoqGenerationImageFixtureNative]::Open($root,$true,$false)
    $dirPin = [TrenvoqGenerationImageFixtureNative]::Open($exeDir,$true,$false)
    $image = [TrenvoqGenerationImageFixtureNative]::Open($exe,$false,$true)
    Assert-Fixture ($image.Key -ceq ($dirPin.Key + '/AuroraFox.exe') -and $dirPin.Key -ceq ($rootPin.Key + '/stage') -and
        $image.Volume -ceq $rootPin.Volume -and $dirPin.Volume -ceq $rootPin.Volume) 'Wrong native export image ancestry'
    $oldCatalog = Stage-GodotFixture $oldName 'previous'
    Write-FixtureFile $pointer ($oldName + [char]10)
    $tx = [TrenvoqNativeTransactionFixture]::new($install)

    # Real file-handle exclusivity while the new generation is staged, launches,
    # attests, switches, and rolls back. The previous pointer does not move early.
    $leaseBlocked = $false
    try {
        $otherLease = [IO.File]::Open((Join-Path $install 'owner.lease'),[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $otherLease.Dispose()
    } catch [IO.IOException] { $leaseBlocked = $true }
    Assert-Fixture $leaseBlocked 'Second writer obtained the retained lease'
    $old = $tx.Pin($oldName,$oldCatalog)
    $newCatalog = Stage-GodotFixture $newName 'candidate'
    $new = $tx.Pin($newName,$newCatalog)
    Assert-Fixture ($new.Executable.Hash -ceq $old.Executable.Hash -and
        $new.Executable.FileId -cne $old.Executable.FileId -and
        $new.ExecutableVersion.ArtifactVersion.ToString() -ceq $version) 'Wrong fixture catalog identities'
    Assert-Fixture ($tx.Current() -ceq $oldName) 'Staging itself changed the pointer'

    Remove-Item Env:AURORAFOX_PROMOTION_API_URL,Env:AURORAFOX_PROMOTION_API_TOKEN -ErrorAction SilentlyContinue
    foreach ($case in @('silent','ready')) {
        $caseDir = Join-Path $root $case
        $env:APPDATA = Join-Path $caseDir 'roaming'
        $env:LOCALAPPDATA = Join-Path $caseDir 'local'
        [void](New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA)
        $log = Join-Path $caseDir 'engine.log'
        if ($case -eq 'silent') {
            $negative = $tx.BeginGodotPreflight($old,$new,$version,$true,$log)
            Expect-FixtureFailure { [void]$tx.IssueGodotPreflightReceipt($negative,4500) } 'Owned Godot fixture did not report inert preflight'
            [void]$negative.ConfirmStillOwned()
            $tx.AbandonGodotPreflight($negative)
            $negative = $null
            Assert-Fixture ($tx.Current() -ceq $oldName) 'Failed actual Godot preflight changed pointer'
        } else {
            $positive = $tx.BeginGodotPreflight($old,$new,$version,$false,$log)
            $receipt = $tx.IssueGodotPreflightReceipt($positive,12000)
            Assert-Fixture ($tx.Current() -ceq $oldName) 'Observed readiness bypassed the commit'
            Expect-FixtureFailure { [void]$tx.IssueGodotPreflightReceipt($positive,1000) } 'Godot inert readiness not owned by this lease'
            $tx.CommitGodotPreflightReceipt($receipt,$positive)
            Assert-Fixture ($tx.Current() -ceq $newName) 'Native forward CAS did not select exact target'
            $tx.RollbackCommittedFixture()
            Assert-Fixture ($tx.Current() -ceq $oldName) 'Native inverse CAS did not restore exact previous'
            Expect-FixtureFailure { $tx.CommitGodotPreflightReceipt($receipt,$positive) } 'Receipt not issued for this lease and child'
            $positive.Dispose()
            $positive = $null
        }
        if (Test-Path -LiteralPath $log) {
            $output = [IO.File]::ReadAllText($log)
            Assert-Fixture ($output -notmatch 'SCRIPT ERROR:|Parse Error:') 'Fixture had script errors'
        }
        Assert-Fixture (@(Get-ChildItem -LiteralPath $env:APPDATA,$env:LOCALAPPDATA -Recurse -Force -File).Count -eq 0) 'Inert test modified isolated profile'
    }
    Assert-Fixture ($tx.Timeline() -ceq 'exclusive-lease,owned-exact-child:actual-godot-inert-preflight,final-complete-and-exact-worker,committed,fenced-exact-worker,restored-exact-previous') 'Native transaction ordering differs'
    foreach ($key in $protected.Keys) {
        Assert-Fixture ([IO.File]::ReadAllText((Join-Path $install $key),$utf8) -ceq $protected[$key]) 'Protected sentinel changed'
    }
    Write-Output 'TRENVOQ_WINDOWS_GODOT_NATIVE_TRANSACTION_OK readiness=actual_inert_godot native_pid=true same_lease=true missing_ready_denied=true pointer_cas=true rollback=true main=false profile=false'
} finally {
    try {
        if ($null -ne $tx) { $tx.Dispose() }
    } finally {
        foreach ($handle in @($new,$old,$image,$dirPin,$rootPin)) { if ($null -ne $handle) { $handle.Dispose() } }
        [IO.File]::WriteAllText($presets,$baseline)
        foreach ($key in $environment.Keys) { [Environment]::SetEnvironmentVariable($key,$environment[$key]) }
        if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
    }
}
