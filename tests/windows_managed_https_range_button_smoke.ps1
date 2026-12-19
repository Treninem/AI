[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Godot)
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'Dedicated Windows fixture runner only.'
}
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$godotPath = (Resolve-Path -LiteralPath $Godot).Path
$python = (Get-Command python.exe).Source
$work = Join-Path $env:RUNNER_TEMP ('trenvoq-range-wire-' + [Guid]::NewGuid().ToString('N'))
$profile = Join-Path $work 'trenvoq-managed-bridge-test-profile'
$port = Join-Path $work 'port.txt'
$server = $null
$app = $null
$oldAppData = $env:APPDATA
$oldPort = $env:TRENVOQ_SHORT_RANGE_PORT
function Q([string]$Value) { '"' + $Value + '"' }
try {
    [void][IO.Directory]::CreateDirectory($profile)
    $wire = Join-Path $PSScriptRoot 'windows_managed_https_range_wire.py'
    $server = Start-Process -FilePath $python -ArgumentList @((Q $wire),(Q $port)) -PassThru -WindowStyle Hidden
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $number = 0
    while (-not $server.HasExited -and $clock.Elapsed.TotalSeconds -lt 10) {
        if ((Test-Path -LiteralPath $port -PathType Leaf) -and
            [int]::TryParse(([IO.File]::ReadAllText($port)).Trim(), [ref]$number) -and $number -gt 0 -and $number -le 65535) { break }
        Start-Sleep -Milliseconds 50
    }
    if ($server.HasExited -or $number -lt 1 -or $number -gt 65535) { throw 'Range fixture did not start.' }
    $env:APPDATA = $profile
    $env:TRENVOQ_SHORT_RANGE_PORT = [string]$number
    $out = Join-Path $work 'godot.out'
    $err = Join-Path $work 'godot.err'
    $app = Start-Process -FilePath $godotPath -ArgumentList @('--headless','--path',(Q $root),'--script','res://tests/windows_managed_https_range_button_smoke.gd') -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err
    if (-not $app.WaitForExit(30000)) { throw 'Range button fixture timed out.' }
    $app.Refresh()
    $log = Get-Content -LiteralPath $out,$err
    $log | Write-Output
    if ($app.ExitCode -ne 0 -or -not ($log | Select-String -SimpleMatch 'WINDOWS_MANAGED_NATIVE_RANGE_BUTTON_OK requests=2 offset=11 transfer_bytes=32 cache_only=true')) {
        throw 'Range button fixture failed.'
    }
} finally {
    $env:APPDATA = $oldAppData
    $env:TRENVOQ_SHORT_RANGE_PORT = $oldPort
    foreach ($process in @($app,$server)) {
        if ($null -ne $process) {
            if (-not $process.HasExited) { $process.Kill(); [void]$process.WaitForExit(5000) }
            $process.Dispose()
        }
    }
    if (Test-Path -LiteralPath $work -PathType Container) { Remove-Item -LiteralPath $work -Recurse -Force }
}
