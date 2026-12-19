[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InstallDir,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9]+(\.[0-9]+){3}$')][string]$Version
)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'Only an isolated GitHub Windows runner is supported.'
}
$root=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
$installed=[IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
if (-not $installed.StartsWith($root + '\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture requires an isolated installed application.' }
$exe=Join-Path $installed 'AuroraFox.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Installed Windows executable is missing.' }
$sha=[Security.Cryptography.SHA256]::Create()
try { $installId=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($installed.ToLowerInvariant())))).Replace('-','').ToLowerInvariant().Substring(0,32) }
finally { $sha.Dispose() }
$dir=Join-Path ([IO.Path]::GetDirectoryName($installed)) ('.tq-upd-'+$installId)
if (Test-Path -LiteralPath $dir) { throw 'Installed readiness fixture will not overwrite a transaction.' }
$nonce=[Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N')
$profile=Join-Path $root ('TQ profile '+[Guid]::NewGuid().ToString('N'))
$prepared=Join-Path $dir 'prepared.json'
$receipt=Join-Path $dir ('r-'+$nonce.Substring(0,32)+'.ok')
$oldAppData=$env:APPDATA
$oldSmokeMode=$env:AURORAFOX_INSTALLED_SMOKE_MODE
$beforeHash=(Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant()
$size=(Get-Item -LiteralPath $exe).Length
$process=$null
$madeTransaction=$false
try {
    New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
    $madeTransaction=$true
    New-Item -ItemType Directory -Path $profile -ErrorAction Stop | Out-Null
    $env:APPDATA=$profile
    $env:AURORAFOX_INSTALLED_SMOKE_MODE=$null
    # Deliberately only tests the actual packaged app's startup acknowledgement,
    # never pretends that this fixture is a signed/manually downloaded update.
    $claim=[ordered]@{
        manifest=('a'*64);base='1.5.0.3';target=$Version;nonce=$nonce
        old=('10:'+('b'*64));new=("$size"+":"+$beforeHash);live=$exe;stage='fixture-only, no stage or live file replacement'
    }
    [IO.File]::WriteAllText($prepared,(ConvertTo-Json -Compress -InputObject $claim))
    $stdout=Join-Path $profile 'installed-component-stdout.log'
    $stderr=Join-Path $profile 'installed-component-stderr.log'
    $process=Start-Process -FilePath $exe -WorkingDirectory $installed -ArgumentList @('--headless','--','--trenvoq-component-ready',$Version,$nonce) -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while (-not $process.HasExited -and $timer.Elapsed.TotalSeconds -lt 30 -and -not (Test-Path -LiteralPath $receipt -PathType Leaf)) {
        Start-Sleep -Milliseconds 100
    }
    $expected='ok|'+$Version+'|'+$nonce+'|'+$process.Id
    if ($process.HasExited -or -not (Test-Path -LiteralPath $receipt -PathType Leaf) -or [IO.File]::ReadAllText($receipt) -cne $expected) {
        Get-Content -LiteralPath $stdout,$stderr -ErrorAction SilentlyContinue
        throw 'Installed TRENVOQ did not confirm the real main scene with a bound process-specific receipt.'
    }
    if ((Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant() -cne $beforeHash) { throw 'Readiness fixture changed the installed executable.' }
    Write-Output "TRENVOQ_INSTALLED_COMPONENT_READINESS_OK version=$Version"
} finally {
    if ($process) { if (-not $process.HasExited) { $process.Kill(); $null=$process.WaitForExit(5000) }; $process.Dispose() }
    $env:APPDATA=$oldAppData
    $env:AURORAFOX_INSTALLED_SMOKE_MODE=$oldSmokeMode
    if ($madeTransaction) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $profile -Recurse -Force -ErrorAction SilentlyContinue
}
