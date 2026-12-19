[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Native Windows required.' }

$root = Join-Path ([IO.Path]::GetTempPath()) "TRENVOQ inventory job $([Guid]::NewGuid().ToString('N'))"
$install = Join-Path $root 'install dir'
$job = Join-Path $root 'job dir'
try {
    New-Item -ItemType Directory -Path $install,$job -Force | Out-Null
    $app = Join-Path $install 'AuroraFox.exe'
    [IO.File]::WriteAllText($app, 'synthetic app bytes, never executed')
    $permit = @(@{path='AuroraFox.exe';size=(Get-Item -LiteralPath $app).Length;sha256=(Get-FileHash -LiteralPath $app).Hash.ToLowerInvariant()})
    $input = Join-Path $job 'permit.json'
    [IO.File]::WriteAllText($input, (ConvertTo-Json -InputObject $permit -Compress))
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\update\windows_component_scan_job.ps1') -Destination $job
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\update\windows_component_inventory.ps1') -Destination $job
    $driver = Join-Path $job 'windows_component_scan_job.ps1'
    $output = Join-Path $job 'proof.json'
    $nonce = 'a' * 64
    & $driver -InstallRoot $install -Nonce $nonce
    $proof = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json
    if ($proof.ok -ne $true -or $proof.phase -cne 'Scan' -or $proof.nonce -cne $nonce -or
        @($proof.files).Count -ne 1 -or $proof.files[0].sha256 -cne $permit[0].sha256) { throw 'Scanner output is not bound to the fixture.' }
    Remove-Item -LiteralPath $output
    [IO.File]::WriteAllText($app, 'changed synthetic bytes, never executed')
    $rejected = $false
    try { & $driver -InstallRoot $install -Nonce $nonce } catch { $rejected = $true }
    if (-not $rejected -or (Test-Path -LiteralPath $output)) { throw 'Scanner created proof for a changed installation.' }
    Write-Output 'WINDOWS_COMPONENT_SCAN_JOB_OK'
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
