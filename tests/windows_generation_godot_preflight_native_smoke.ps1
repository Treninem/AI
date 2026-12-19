# Apply ONLY in disposable Windows debug export workspace; never ship these files.
param([Parameter(Mandatory)][string] $GodotConsole,[switch] $ProductionInert)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}
$GodotConsole = (Resolve-Path $GodotConsole).Path
if ($ProductionInert) {
    if (-not (Select-String -LiteralPath 'project.godot' -Pattern '^config/name="AuroraFox"$' -Quiet) -or
        -not (Select-String -LiteralPath 'project.godot' -Pattern '^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"$' -Quiet)) {
        throw 'Expected production Boot project with no disposable export overlay.'
    }
} elseif (-not (Select-String -LiteralPath 'project.godot' -Pattern '^config/name="TRENVOQ Generation CI Fixture"$' -Quiet) -or
    -not (Select-String -LiteralPath 'project.godot' -Pattern '^run/main_scene="res://fixture/boot_fixture.tscn"$' -Quiet)) {
    throw 'Expected disposable Godot boot fixture overlay.'
}
$native = @('generation_image_native_fixture.cs','generation_godot_preflight_native_fixture.cs') |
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

$root = Join-Path $env:RUNNER_TEMP ('tqgdp-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($root)))
Assert-Fixture ($ntfs.DriveType -eq 'Fixed' -and $ntfs.DriveFormat -eq 'NTFS') 'Fixed local NTFS required'
$exeDir = Join-Path $root 'stage'
$exe = Join-Path $exeDir 'AuroraFox.exe'
$version = '1.5.0.5'
$pointer = Join-Path $root 'active'
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$oldPointer = "fixture-old" + [char]10
$presets = Join-Path (Get-Location) 'export_presets.cfg'
$baseline = [IO.File]::ReadAllText($presets)
$firstPreset = [regex]::new('(?s)\A(\[preset\.0\].*?)(?=\[preset\.1\])')
$m = $firstPreset.Match($baseline)
Assert-Fixture ($m.Success -and $m.Value.Contains('name="Windows Desktop"')) 'Expected first Windows preset'
$windows = $m.Value
$feature = [regex]::new('(?m)^custom_features=""(?=\r?$)')
$flags = if ($ProductionInert) { 'trenvoq_generation_secondary' } else { 'trenvoq_generation_ci,trenvoq_generation_ci_native_preflight' }
$windowsNew = $feature.Replace($windows,('custom_features="' + $flags + '"'),1)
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
$lease = $null
$dirPin = $null
$rootPin = $null
$image = $null
$modeFixture = $null
$wrong = $null
try {
    [void][IO.Directory]::CreateDirectory($exeDir)
    [IO.File]::WriteAllText($pointer,$oldPointer,$utf8)
    $protected = @{ 'synthetic-model.gguf' = 'unchanged-model'; 'synthetic-profile.sqlite' = 'unchanged-profile' }
    foreach ($key in $protected.Keys) { [IO.File]::WriteAllText((Join-Path $root $key),$protected[$key],$utf8) }
    [IO.File]::WriteAllText($presets,($windowsNew + $baseline.Substring($m.Length)))
    & $GodotConsole --headless --path . --export-debug 'Windows Desktop' $exe
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) { throw 'Disposable Debug export failed' }
    Assert-Fixture (-not (Test-Path -LiteralPath (Join-Path $exeDir 'AuroraFox.pck'))) 'Expected one embedded debug executable'
    $lease = [IO.File]::Open((Join-Path $root 'preflight.lease'),[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $rootPin = [TrenvoqGenerationImageFixtureNative]::Open($root,$true,$false)
    $dirPin = [TrenvoqGenerationImageFixtureNative]::Open($exeDir,$true,$false)
    $image = [TrenvoqGenerationImageFixtureNative]::Open($exe,$false,$true)
    Assert-Fixture ($image.Key -ceq ($dirPin.Key + '/AuroraFox.exe') -and $dirPin.Key -ceq ($rootPin.Key + '/stage') -and
        $image.Volume -ceq $rootPin.Volume -and $dirPin.Volume -ceq $rootPin.Volume) 'Wrong native generation image ancestry'
    $catalog = [TrenvoqGenerationImageFixtureNative]::PinFixtureArtifact($exe,$image,$image.Hash,$image.Length)
    # Pin is test authority over this just-built Debug artifact, not release authority.
    Remove-Item Env:AURORAFOX_PROMOTION_API_URL,Env:AURORAFOX_PROMOTION_API_TOKEN -ErrorAction SilentlyContinue
    foreach ($case in @('ready','silent','wrong-peer')) {
        $caseDir = Join-Path $root $case
        $env:APPDATA = Join-Path $caseDir 'roaming'
        $env:LOCALAPPDATA = Join-Path $caseDir 'local'
        [void](New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA)
        $log = Join-Path $caseDir 'engine.log'
        $modeFixture = [TrenvoqGodotPreflightNativeFixture]::new($exe,$image,$catalog,$version,($case -ne 'ready'),$log,[bool]$ProductionInert)
        if ($case -eq 'ready') {
            $receipt = $modeFixture.ObserveOnce(12000)
            Assert-Fixture ($receipt.ProcessId -gt 0 -and $receipt.CreationFileTime -gt 0 -and
                $receipt.Image.FinalKey -ceq $image.Key -and $receipt.Image.ArtifactVersion.ToString() -ceq $version) 'Wrong retained process/version proof'
            Expect-FixtureFailure { [void]$modeFixture.ObserveOnce(1000) } 'Invalid or repeated fixture observation'
        } elseif ($case -eq 'silent') {
            Expect-FixtureFailure { [void]$modeFixture.ObserveOnce(4500) } 'Owned Godot fixture did not report inert preflight'
            if (-not $ProductionInert) { [void]$modeFixture.ConfirmStillOwned() }
        } else {
            $wrong = $modeFixture.ConnectWrongPeerFixture()
            Expect-FixtureFailure { [void]$modeFixture.ObserveOnce(8000) } 'Wrong native Godot loopback peer'
            $wrong.Dispose()
            $wrong = $null
        }
        if ($ProductionInert) { Assert-Fixture ($modeFixture.AwaitInertExit(9000) -eq 78) "Production secondary did not finish in HOLD: $case" }
        $modeFixture.Dispose()
        $modeFixture = $null
        if (Test-Path -LiteralPath $log) {
            $output = [IO.File]::ReadAllText($log)
            Assert-Fixture ($output -notmatch 'SCRIPT ERROR:|Parse Error:') 'Fixture had script errors'
        }
        Assert-Fixture (@(Get-ChildItem -LiteralPath $env:APPDATA,$env:LOCALAPPDATA -Recurse -Force -File).Count -eq 0) 'Inert test modified isolated profile'
        Assert-Fixture ([IO.File]::ReadAllText($pointer,$utf8) -ceq $oldPointer) 'Inert preflight promoted or altered pointer'
    }
    foreach ($key in $protected.Keys) {
        Assert-Fixture ([IO.File]::ReadAllText((Join-Path $root $key),$utf8) -ceq $protected[$key]) 'Protected sentinel changed'
    }
    if ($ProductionInert) {
        Write-Output 'TRENVOQ_WINDOWS_PRODUCTION_INERT_PREFLIGHT_OK actual_boot=true native_pid=true domain_separated=true main=false pointer_unchanged=true'
    } else {
        Write-Output 'TRENVOQ_WINDOWS_GODOT_NATIVE_PREFLIGHT_OK receipt=real_inert_boot native_pid=true version_nonce=true wrong_peer_denied=true no_ready_denied=true main=false pointer_unchanged=true'
    }
} finally {
    try { if ($null -ne $wrong) { $wrong.Dispose() } }
    finally {
        try { if ($null -ne $modeFixture) { $modeFixture.Dispose() } }
        finally {
            foreach ($handle in @($image,$dirPin,$rootPin,$lease)) { if ($null -ne $handle) { $handle.Dispose() } }
            [IO.File]::WriteAllText($presets,$baseline)
            foreach ($key in $environment.Keys) { [Environment]::SetEnvironmentVariable($key,$environment[$key]) }
            # All owned processes and handles above are closed before cleanup.
            # Windows may retain a short-lived sharing lock on the exported PE.
            # Retry only that specific error, and never turn a persistent lock green.
            for ($attempt=0; [IO.Directory]::Exists($root); $attempt++) {
                try { [IO.Directory]::Delete($root,$true); break }
                catch {
                    $err=$_.Exception.GetBaseException()
                    $win32=$err.HResult -band 65535
                    if ($err -isnot [IO.IOException] -or $win32 -notin @(32,33)) { throw }
                    if ($attempt -ge 15) {
                        throw "Disposable Windows preflight cleanup remained locked after a bounded wait (Windows code $win32)."
                    }
                    Start-Sleep -Milliseconds 200
                }
            }
        }
    }
}
