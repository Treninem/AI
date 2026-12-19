# Test the production project entry, without applying the CI fixture overlay.
param([Parameter(Mandatory)][string] $GodotConsole)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}
$GodotConsole = (Resolve-Path $GodotConsole).Path
if (-not (Select-String -LiteralPath 'project.godot' -Pattern '^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"$' -Quiet) -or
    -not (Select-String -LiteralPath 'project.godot' -Pattern '^config/name="AuroraFox"$' -Quiet)) {
    throw 'This smoke needs the production startup project, not the opt-in fixture overlay.'
}
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$root = Join-Path $env:RUNNER_TEMP ('tqstartup-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($root)))
if ($ntfs.DriveType -ne 'Fixed' -or $ntfs.DriveFormat -ne 'NTFS') { throw 'Fixed local NTFS required' }
$presets = Join-Path (Get-Location) 'export_presets.cfg'
$baseline = [IO.File]::ReadAllText($presets)
$feature = [regex]::new('(?m)^custom_features=""(?=\r?$)')
if (-not [regex]::IsMatch($baseline, '(?s)\A\[preset\.0\]\s+name="Windows Desktop"')) {
    throw 'Expected Windows Desktop as first preset.'
}
$envNames = @('APPDATA','LOCALAPPDATA','AURORAFOX_PROMOTION_API_URL','AURORAFOX_PROMOTION_API_TOKEN','AURORAFOX_INSTALLED_SMOKE_MODE')
$before = @{}
foreach ($key in $envNames) { $before[$key] = [Environment]::GetEnvironmentVariable($key) }

function Export-Fixture([string] $Dir,[bool] $Secondary) {
    [void][IO.Directory]::CreateDirectory($Dir)
    $cfg = if ($Secondary) { $feature.Replace($baseline,'custom_features="trenvoq_generation_secondary"',1) } else { $baseline }
    if ($Secondary -and $cfg -ceq $baseline) { throw 'Secondary export feature was not selected' }
    [IO.File]::WriteAllText($presets,$cfg)
    & $GodotConsole --headless --path . --export-debug 'Windows Desktop' (Join-Path $Dir 'AuroraFox.exe')
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $Dir 'AuroraFox.console.exe'))) {
        throw 'Expected Windows Debug executable and console wrapper.'
    }
}

try {
    [void][IO.Directory]::CreateDirectory($root)
    $stable = Join-Path $root 'built-stable'
    $secondary = Join-Path $root 'built-secondary'
    Export-Fixture $stable $false
    Export-Fixture $secondary $true
    Remove-Item Env:AURORAFOX_PROMOTION_API_URL,Env:AURORAFOX_PROMOTION_API_TOKEN,Env:AURORAFOX_INSTALLED_SMOKE_MODE -ErrorAction SilentlyContinue
    $directPathDeniedBy = ''
    foreach ($case in @('legacy-root','legacy-root-with-private-sibling-preparation','root-with-v2-state',
            'root-with-interrupted-preparation','root-with-orphan-owner-lease','reserved-generation',
            'relocated-secondary','direct-main-secondary')) {
        $caseRoot = Join-Path $root $case
        $install = Join-Path $caseRoot 'test-install'
        if ($case -eq 'reserved-generation') { $install = Join-Path $install '.tq-generations/generation-0000000000000009' }
        [void][IO.Directory]::CreateDirectory($install)
        $build = if ($case -in @('relocated-secondary','direct-main-secondary')) { $secondary } else { $stable }
        foreach ($name in @('AuroraFox.exe','AuroraFox.console.exe')) {
            [IO.File]::Copy((Join-Path $build $name),(Join-Path $install $name))
        }
        if ($case -eq 'root-with-v2-state') {
            # No parsing of v2 pointer bytes and no root fallback.
            [IO.File]::WriteAllText((Join-Path $install 'active'),'unverified-v2-state',$utf8)
        }
        if ($case -eq 'root-with-interrupted-preparation') {
            # Reopen the unchanged previous stock executable with only
            # preparation residue under its install root; no active pointer.
            $stageStore = Join-Path $install '.tq-generations'
            [void][IO.Directory]::CreateDirectory((Join-Path $stageStore 'generation-0000000000000009'))
            [IO.File]::WriteAllText((Join-Path $stageStore 'pending.v2'),'prepared fixture; no pointer or authority',$utf8)
        }
        if ($case -eq 'root-with-orphan-owner-lease') {
            # A crash releases actual handles, not the lease filename.
            $leaseFile = [IO.File]::Open((Join-Path $install 'owner.lease'),'CreateNew','ReadWrite','None')
            $leaseFile.Dispose()
        }
        if ($case -eq 'legacy-root-with-private-sibling-preparation') {
            # Topology only, no positive v2 grant: previous-root restart
            # does not inspect a native-owned workspace outside its root.
            $sibling = Join-Path $caseRoot 'separate-preparation'
            [void][IO.Directory]::CreateDirectory((Join-Path $sibling '.tq-generations/generation-0000000000000009'))
            [IO.File]::WriteAllText((Join-Path $sibling '.tq-generations/pending.v2'),'prepared fixture',$utf8)
            [IO.File]::WriteAllBytes((Join-Path $sibling 'owner.lease'),[byte[]]@())
        }
        $env:APPDATA = Join-Path $caseRoot 'roaming'
        $env:LOCALAPPDATA = Join-Path $caseRoot 'local'
        [void](New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA)
        $normal = $case -in @('legacy-root','legacy-root-with-private-sibling-preparation')
        if ($normal) {
            # Prevent real update checks in the normal continuity case.
            $dummyProfile = Join-Path $env:APPDATA 'Godot/app_userdata/AuroraFox'
            [void][IO.Directory]::CreateDirectory($dummyProfile)
            [IO.File]::WriteAllText((Join-Path $dummyProfile 'aurora_update_settings.json'),'{"auto_check":false}',$utf8)
        }
        $stdout = Join-Path $caseRoot 'stdout.txt'
        $stderr = Join-Path $caseRoot 'stderr.txt'
        $argsForEntry = @('--headless','--quit-after','240')
        if ($case -eq 'direct-main-secondary') { $argsForEntry += 'res://main.tscn' }
        # A fake receipt cannot take an unverified secondary out of HOLD.
        if (-not $normal) { $argsForEntry += @('--','--aurora-update-health','ignored-receipt') }
        $process = Start-Process -FilePath (Join-Path $install 'AuroraFox.console.exe') -WorkingDirectory $install -ArgumentList $argsForEntry -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
        if (-not $process.WaitForExit(30000)) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
            throw "Production startup timed out: $case"
        }
        $output = [IO.File]::ReadAllText($stdout) + [Environment]::NewLine + [IO.File]::ReadAllText($stderr)
        Write-Output $output
        if ($output -match 'SCRIPT ERROR:|Parse Error:') { throw "Production script failure: $case" }
        $held = $output.Contains('TRENVOQ_WINDOWS_STARTUP_HELD')
        $main = $output.Contains('TRENVOQ_WINDOWS_STARTUP_DIRECT_ROOT_OK')
        if ($normal) {
            if ($process.ExitCode -ne 0 -or $held -or -not $main) { throw 'Legacy root did not enter the real Main scene' }
        } else {
            # Official Windows templates refuse a CLI scene override before GDScript.
            # Accept that exact engine refusal only for this case, not a generic error.
            $engineDenial = $case -eq 'direct-main-secondary' -and $process.ExitCode -ne 0 -and
                -not $main -and $output.Contains('Scene path was specified on the command line, but this Godot binary was compiled without support for path overrides.')
            if (-not $engineDenial -and ($process.ExitCode -ne 78 -or -not $held -or $main)) { throw "Expected held production startup: $case" }
            if ($case -eq 'direct-main-secondary') {
                $directPathDeniedBy = if ($engineDenial) { 'export_template' } else { 'application_gate' }
            }
            if (@(Get-ChildItem -LiteralPath $env:APPDATA,$env:LOCALAPPDATA -Recurse -Force -File).Count -ne 0) {
                throw "Held startup created profile files: $case"
            }
        }
        if (Test-Path -LiteralPath (Join-Path $install 'ignored-receipt')) { throw 'Untrusted receipt path was honored' }
    }
    Write-Output 'TRENVOQ_WINDOWS_PREPARED_RESTART_GATE_OK in_root_prepared=hold orphan_lease=hold sibling_preparation=prior_main blocked_profile_writes=true v2_admission=false'
    Write-Output "TRENVOQ_WINDOWS_INSTALLED_STARTUP_GATE_OK real_main_legacy_root=true denied_variants=6 direct_path_denied_by=$directPathDeniedBy blocked_profile_writes=true v2_positive_admission=false"
} finally {
    [IO.File]::WriteAllText($presets,$baseline)
    foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key,$before[$key]) }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
