param(
    [string]$UpdaterPath = (Join-Path $PSScriptRoot '..\update\windows_updater.ps1')
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'This smoke requires native Windows.' }
$updater = (Resolve-Path -LiteralPath $UpdaterPath).Path
$csc = @(
    (Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
if (-not $csc) { throw 'Windows .NET Framework C# compiler not found.' }
$powerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$root = Join-Path ([IO.Path]::GetTempPath()) "TRENVOQ updater smoke $([Guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $root
$previousReceipt = $env:TRENVOQ_CI_OLD_RESTART_RECEIPT
$previousCandidateReceipt = $env:TRENVOQ_CI_CANDIDATE_RECEIPT
$previousHealthCase = $env:TRENVOQ_CI_HEALTH_CASE

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Quote-Single([string]$Value) {
    return "'" + $Value.Replace("'", "''") + "'"
}

function Wait-Receipt([string]$Path) {
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline) {
        try {
            if ([IO.File]::Exists($Path) -and [IO.File]::ReadAllText($Path) -ceq 'old-restarted') { return $true }
        } catch {
            # The old process can create the receipt before it closes its writer.
            $cause = $_.Exception.GetBaseException()
            if ($cause -isnot [IO.IOException] -or ($cause.HResult -band 0xFFFF) -notin @(32, 33)) { throw }
        }
        Start-Sleep -Milliseconds 100
    }
    return $false
}

function Invoke-NativeUpdateCase([string]$Case, [string]$OldExe, [string]$Replacement) {
    $caseDir = Join-Path $root $Case
    $install = Join-Path $caseDir 'installed program'
    $stagingInput = Join-Path $caseDir 'zip content'
    $profile = Join-Path $caseDir 'isolated profile'
    $runtime = Join-Path $install 'voice\models'
    $core = Join-Path $install 'core_runtime\engine'
    $candidateCore = Join-Path $stagingInput 'core_runtime\engine'
    foreach ($directory in @($stagingInput, $profile, $runtime, $core, $candidateCore)) {
        $null = New-Item -ItemType Directory -Force -Path $directory
    }
    $settings = Join-Path $profile 'settings fixture.json'
    $health = Join-Path $profile 'expected health.ok'
    $receipt = Join-Path $profile 'old restart.ok'
    $candidateReceipt = Join-Path $profile 'candidate started.ok'
    $runtimeMarker = Join-Path $runtime 'fixture.bin'
    $exe = Join-Path $install 'AuroraFox.exe'
    $package = Join-Path $caseDir 'next package.zip'
    [IO.File]::WriteAllText($settings, '{"standby":true,"fixture":"unchanged"}')
    [IO.File]::WriteAllText($runtimeMarker, 'locally-preserved')
    $model = Join-Path $core 'aurorafox-core.gguf'
    [IO.File]::WriteAllText($model, 'synthetic unchanged model bytes')
    Copy-Item -LiteralPath $model -Destination $candidateCore
    $modelSha = (Get-FileHash -LiteralPath $model -Algorithm SHA256).Hash
    [IO.File]::WriteAllText($health, 'stale marker must not count')
    $settingsSha = (Get-FileHash -LiteralPath $settings -Algorithm SHA256).Hash
    $runtimeSha = (Get-FileHash -LiteralPath $runtimeMarker -Algorithm SHA256).Hash
    Copy-Item -LiteralPath $OldExe -Destination $exe
    $oldSha = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
    $candidate = Join-Path $stagingInput 'AuroraFox.exe'
    if ($Replacement) {
        Copy-Item -LiteralPath $Replacement -Destination $candidate
    } else {
        # Regular file, included in a valid ZIP with the correct digest; Windows
        # must refuse to start it, rather than a preflight rejecting the package.
        [IO.File]::WriteAllText($candidate, 'not a native executable')
    }
    $newSha = (Get-FileHash -LiteralPath $candidate -Algorithm SHA256).Hash
    Compress-Archive -Path (Join-Path $stagingInput '*') -DestinationPath $package
    $packageSha = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash
    $badHash = $Case -eq 'wrong hash'
    $bound = $Case.StartsWith('bound ')
    $success = $Case -in @('success', 'bound success')
    $version = '1.5.0.4'
    $nonce = [Guid]::NewGuid().ToString('N') + [Guid]::NewGuid().ToString('N')
    $env:TRENVOQ_CI_HEALTH_CASE = $Case
    $expectedSha = if ($badHash) { '0' * 64 } else { $packageSha }
    $env:TRENVOQ_CI_OLD_RESTART_RECEIPT = $receipt
    $env:TRENVOQ_CI_CANDIDATE_RECEIPT = $candidateReceipt

    $parent = Start-Process -FilePath $exe -ArgumentList '--fixture-parent' -WorkingDirectory $install -WindowStyle Hidden -PassThru
    $helper = $null
    try {
        $command = "& $(Quote-Single $updater) -Package $(Quote-Single $package) -InstallDir $(Quote-Single $install) -ParentPid $($parent.Id) -ExeName 'AuroraFox.exe' -ExpectedSha256 '$expectedSha' -HealthFile $(Quote-Single $health)"
        if ($bound) { $command += " -ExpectedVersion '$version' -HealthNonce '$nonce'" }
        $command += "; exit `$LASTEXITCODE"
        if ($Case -eq 'success') {
            # Simulate a child with the wrong inherited module search path. Do
            # this inside the child, avoiding PowerShell launch-time cleanup
            # and leaving the runner and user's module configuration unchanged.
            $foreignModulePath = Join-Path $caseDir 'foreign module path'
            $null = New-Item -ItemType Directory -Path $foreignModulePath
            $command = "`$env:PSModulePath = $(Quote-Single $foreignModulePath); $command"
        }
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $helper = Start-Process -FilePath $powerShell -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded" -WorkingDirectory $install -WindowStyle Hidden -PassThru
        if (-not $helper.WaitForExit(120000)) { throw "$Case updater helper timed out." }
        $exitCode = $helper.ExitCode
        Write-Host "WINDOWS_UPDATE_NATIVE_RESULT case=$Case helper_exit=$exitCode"
        # This is generated test data only. Emit it before assertions/cleanup,
        # so a failure in the native helper can be diagnosed from the CI run.
        $logPath = Join-Path $profile 'windows_updater.log'
        if (-not [IO.File]::Exists($logPath)) { throw "$Case updater did not create its fixture log." }
        $log = [IO.File]::ReadAllText($logPath)
        foreach ($line in ($log -split '\r?\n')) {
            if ($line) { Write-Host "WINDOWS_UPDATE_NATIVE_HELPER case=$Case $line" }
        }
        Assert-True ($log.Contains('Switching application directories') -ne $badHash) "$Case did not exercise the expected switch boundary."
        Assert-True ($log.Contains('Launching updated AuroraFox for health confirmation') -ne $badHash) "$Case did not exercise the expected candidate restart boundary."
        Assert-True ((Get-FileHash -LiteralPath $settings -Algorithm SHA256).Hash -eq $settingsSha) "$Case altered settings."
        if ($success) {
            Assert-True ($exitCode -eq 0) 'Successful update did not return zero.'
            Assert-True ([IO.File]::Exists($health)) 'Candidate did not write the expected spaced health path.'
            $marker = [IO.File]::ReadAllText($health)
            if ($bound) {
                Assert-True ($marker -cmatch ("^ok\|$([regex]::Escape($version))\|$nonce\|\d+$")) 'Candidate bound marker payload mismatch.'
                $child = Get-Process -Id ([int]($marker.Split('|')[-1])) -ErrorAction SilentlyContinue
                if ($child) { Assert-True ($child.WaitForExit(5000)) 'Healthy fixture candidate did not exit.' }
            } else {
                Assert-True ($marker -eq 'ok fixture-candidate') 'Candidate legacy marker payload mismatch.'
            }
            Assert-True ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -eq $newSha) 'Success did not keep the new executable.'
            Assert-True (-not [IO.File]::Exists($package)) 'Successful update did not clean package.'
            Assert-True (-not [IO.File]::Exists($receipt)) 'Old executable unexpectedly relaunched on success.'
        } else {
            Assert-True ($exitCode -eq 1) "$Case helper should report rollback with exit 1."
            if ($badHash) {
                Assert-True ($log.Contains('SHA-256 mismatch')) 'The package was rejected for the wrong reason.'
            } else {
                Assert-True ($log.Contains('rollback completed')) "$Case missed the rollback completion message."
            }
            Assert-True ([IO.File]::Exists($candidateReceipt) -eq ($Case -eq 'missing health' -or $bound)) "$Case did not exercise the expected child launch boundary."
            if ($badHash) {
                Assert-True ([IO.File]::Exists($health) -and [IO.File]::ReadAllText($health) -eq 'stale marker must not count') 'Hash rejection altered the existing health marker.'
            } else {
                Assert-True (-not [IO.File]::Exists($health)) "$Case unexpectedly accepted health."
            }
            Assert-True ([IO.File]::Exists($package)) "$Case did not retain the downloaded package."
            Assert-True ((Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash -eq $packageSha) "$Case changed package bytes."
            Assert-True (Wait-Receipt $receipt) "$Case did not relaunch the old executable."
            Assert-True ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -eq $oldSha) "$Case did not restore the old executable."
        }
        Assert-True ((Get-FileHash -LiteralPath $model -Algorithm SHA256).Hash -eq $modelSha) "$Case altered unchanged synthetic model bytes."
        Assert-True ((Get-FileHash -LiteralPath $runtimeMarker -Algorithm SHA256).Hash -eq $runtimeSha) "$Case did not preserve local runtime files."
        Assert-True (@(Get-ChildItem -LiteralPath $caseDir -Force | Where-Object { $_.Name -like 'installed program.__*' }).Count -eq 0) "$Case left a staging or backup directory."
    } finally {
        foreach ($process in @($helper, $parent)) {
            if ($null -ne $process) {
                if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
                $process.Dispose()
            }
        }
    }
}

try {
    $source = Join-Path $root 'UpdateFixture.cs'
    @'
using System;
using System.IO;
using System.Threading;
static class UpdateFixture {
    public static int Main(string[] args) {
#if OLD
        if (args.Length == 1 && args[0] == "--fixture-parent") {
            Thread.Sleep(1800);
            return 0;
        }
        if (args.Length != 0) return 5;
        var receipt = Environment.GetEnvironmentVariable("TRENVOQ_CI_OLD_RESTART_RECEIPT");
        if (String.IsNullOrEmpty(receipt)) return 4;
        File.WriteAllText(receipt, "old-restarted");
        return 0;
#elif NOHEALTH
        var ran = Environment.GetEnvironmentVariable("TRENVOQ_CI_CANDIDATE_RECEIPT");
        if (String.IsNullOrEmpty(ran)) return 4;
        File.WriteAllText(ran, "candidate-started");
        return 9;
#elif BOUND
        if (args.Length != 7 || args[0] != "--" || args[1] != "--aurora-update-health" || args[3] != "--aurora-update-version" || args[5] != "--aurora-update-nonce") return 3;
        var scenario = Environment.GetEnvironmentVariable("TRENVOQ_CI_HEALTH_CASE");
        var ran = Environment.GetEnvironmentVariable("TRENVOQ_CI_CANDIDATE_RECEIPT");
        if (String.IsNullOrEmpty(ran)) return 4;
        File.WriteAllText(ran, "candidate-started");
        if (scenario == "bound missing health") {
            Thread.Sleep(1250);
            return 9;
        }
        var pid = System.Diagnostics.Process.GetCurrentProcess().Id;
        var version = scenario == "bound wrong version" ? "1.5.0.2" : args[4];
        var nonce = scenario == "bound wrong nonce" ? new String('f', 64) : args[6];
        var marker = "ok|" + version + "|" + nonce + "|" + (scenario == "bound wrong pid" ? pid + 1 : pid);
        if (scenario == "bound early legacy") marker = "ok fixture-candidate";
        File.WriteAllText(args[2], marker);
        Thread.Sleep(scenario == "bound success" ? 2500 : 1250);
        return 0;
#else
        if (args.Length != 3 || args[0] != "--" || args[1] != "--aurora-update-health") return 3;
        File.WriteAllText(args[2], "ok fixture-candidate");
        return 0;
#endif
    }
}
'@ | Set-Content -LiteralPath $source -Encoding UTF8
    $binaries = @{}
    foreach ($variant in @('OLD', 'HEALTHY', 'NOHEALTH', 'BOUND')) {
        $binary = Join-Path $root "$variant.exe"
        & $csc '/nologo' '/target:exe' "/define:$variant" "/out:$binary" $source
        if ($LASTEXITCODE -ne 0) { throw "C# fixture compilation failed for $variant." }
        $binaries[$variant] = $binary
    }
    Invoke-NativeUpdateCase 'success' $binaries.OLD $binaries.HEALTHY
    Invoke-NativeUpdateCase 'missing health' $binaries.OLD $binaries.NOHEALTH
    Invoke-NativeUpdateCase 'launch exception' $binaries.OLD ''
    Invoke-NativeUpdateCase 'wrong hash' $binaries.OLD $binaries.HEALTHY
    foreach ($case in @('bound success', 'bound missing health', 'bound wrong version', 'bound wrong nonce', 'bound wrong pid', 'bound early legacy')) {
        Invoke-NativeUpdateCase $case $binaries.OLD $binaries.BOUND
    }
    Write-Host 'TRENVOQ_WINDOWS_NATIVE_BOUND_RECEIPT_OK valid=true missing=true wrong_version=true wrong_nonce=true wrong_pid=true legacy_early=true model_hash=true'
    Write-Host 'TRENVOQ_WINDOWS_NATIVE_UPDATER_OK success=true missing_health=true launch_exception=true wrong_hash=true isolated_module_path=true settings=true payload_retained=true'
} finally {
    $env:TRENVOQ_CI_OLD_RESTART_RECEIPT = $previousReceipt
    $env:TRENVOQ_CI_CANDIDATE_RECEIPT = $previousCandidateReceipt
    $env:TRENVOQ_CI_HEALTH_CASE = $previousHealthCase
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
