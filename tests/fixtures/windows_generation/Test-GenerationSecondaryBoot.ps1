param([Parameter(Mandatory)][string] $GodotConsole)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Windows disposable GitHub runner required.'
}
$GodotConsole = (Resolve-Path $GodotConsole).Path
if (-not (Select-String -LiteralPath 'project.godot' -Pattern '^config/name="TRENVOQ Generation CI Fixture"$' -Quiet)) {
    throw 'Apply the overlay only to a disposable copy before invoking this runner.'
}
$presets = Join-Path (Get-Location) 'export_presets.cfg'
$baseline = [IO.File]::ReadAllText($presets)
$featureRegex = [regex]::new('(?m)^custom_features=""(?=\r?$)')
if (-not [regex]::IsMatch($baseline, '(?s)\A\[preset\.0\]\s+name="Windows Desktop"')) {
    throw 'Windows Desktop must still be the first preset; refuse broad replacements.'
}
$root = Join-Path $env:RUNNER_TEMP ('tqgen-ci-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $root)
$previousEnv = @{}
foreach ($key in @('APPDATA','LOCALAPPDATA','AURORAFOX_PROMOTION_API_URL','AURORAFOX_PROMOTION_API_TOKEN')) {
    $previousEnv[$key] = [Environment]::GetEnvironmentVariable($key)
}
$cases = [ordered]@{
    'hold' = ''
    'probe' = ',trenvoq_generation_ci_probation'
    'normal_admit' = ',trenvoq_generation_ci_normal'
    'legacy_admit' = ',trenvoq_generation_ci_legacy'
    'conflict' = ',trenvoq_generation_ci_normal,trenvoq_generation_ci_legacy'
}
try {
    Remove-Item Env:AURORAFOX_PROMOTION_API_URL,Env:AURORAFOX_PROMOTION_API_TOKEN -ErrorAction SilentlyContinue
    foreach ($case in $cases.Keys) {
        $features = 'trenvoq_generation_ci' + $cases[$case]
        $cfg = $featureRegex.Replace($baseline, ('custom_features="' + $features + '"'), 1)
        if ($cfg -ceq $baseline) { throw 'Windows feature line did not change.' }
        [IO.File]::WriteAllText($presets,$cfg)
        $dest = Join-Path $root $case
        [void](New-Item -ItemType Directory -Path $dest)
        $exe = Join-Path $dest 'GenerationBootFixture.exe'
        & $GodotConsole --headless --path . --export-debug 'Windows Desktop' $exe
        if ($LASTEXITCODE -ne 0) { throw "Debug export failed: $case" }
        $wrapper = Join-Path $dest 'GenerationBootFixture.console.exe'
        if (-not (Test-Path -LiteralPath $wrapper)) { throw 'Capture requires the Windows debug console wrapper.' }
        $env:APPDATA = Join-Path $dest 'roaming'
        $env:LOCALAPPDATA = Join-Path $dest 'local'
        [void](New-Item -ItemType Directory -Path $env:APPDATA,$env:LOCALAPPDATA)
        $stdout = Join-Path $dest 'stdout.txt'
        $stderr = Join-Path $dest 'stderr.txt'
        # Deliberately append an unauthorized scenario token to every case.
        $proc = Start-Process -FilePath $wrapper -WorkingDirectory $dest -ArgumentList @('--headless','--disable-crash-handler','--log-file','engine.log','--','legacy_admit') -RedirectStandardOutput $stdout -RedirectStandardError $stderr -PassThru
        if (-not $proc.WaitForExit(30000)) {
            Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
            throw "Fixture timed out: $case"
        }
        $log = [IO.File]::ReadAllText($stdout) + [Environment]::NewLine + [IO.File]::ReadAllText($stderr)
        Write-Output $log
        $expectedMode = if ($case -eq 'conflict') { 'hold' } else { $case }
        $expectedMain = ($case -in @('normal_admit','legacy_admit')).ToString().ToLowerInvariant()
        $marker = "TRENVOQ_GENERATION_CI_BOOT_OK mode=$expectedMode windows=true fixture_facts=true main=$expectedMain"
        if ($proc.ExitCode -ne 0 -or -not $log.Contains($marker) -or $log -match 'SCRIPT ERROR:|Parse Error:') {
            throw "Fixture result not established: $case"
        }
        if ($expectedMain -eq 'false' -and @(
                Get-ChildItem -LiteralPath $env:APPDATA,$env:LOCALAPPDATA -Recurse -Force -File
            ).Count -ne 0) { throw "Parked fixture wrote private profile files: $case" }
        [Environment]::SetEnvironmentVariable('APPDATA',$previousEnv['APPDATA'])
        [Environment]::SetEnvironmentVariable('LOCALAPPDATA',$previousEnv['LOCALAPPDATA'])
    }
} finally {
    [IO.File]::WriteAllText($presets,$baseline)
    foreach ($key in $previousEnv.Keys) { [Environment]::SetEnvironmentVariable($key,$previousEnv[$key]) }
    Remove-Item -LiteralPath $root -Recurse -Force
}
