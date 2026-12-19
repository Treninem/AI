[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Native Windows required.' }
. (Join-Path $PSScriptRoot '..\update\windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
$temp = [IO.Path]::GetTempPath().TrimEnd('\')
$root = Join-Path $temp ('TRENVOQ component library ' + [Guid]::NewGuid().ToString('N'))
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($root)
$install = Join-Path $root 'install holder'
$stage = Join-Path $root ('.trenvoq-staging-' + [Guid]::NewGuid().ToString('N'))
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($install)
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($stage)
$oldPath = Join-Path $install 'AuroraFox.exe'
$newPath = Join-Path $stage 'AuroraFox.exe'
$modelPath = Join-Path $install 'model.gguf'
$uninstallPath = Join-Path $install 'unins000.dat'
[IO.File]::WriteAllText($oldPath,'synthetic old bytes never executed')
[IO.File]::WriteAllText($newPath,'synthetic replacement bytes never executed')
[IO.File]::WriteAllText($modelPath,'synthetic immutable model')
[IO.File]::WriteAllText($uninstallPath,'synthetic installer registration data')
$oldHash = (Get-FileHash -LiteralPath $oldPath).Hash.ToLowerInvariant()
$newHash = (Get-FileHash -LiteralPath $newPath).Hash.ToLowerInvariant()
$spec = @{
    manifest_sha256=('0'*64); old_sha256=$oldHash; new_sha256=$newHash; nonce=('a'*64)
    old_bytes=(Get-Item -LiteralPath $oldPath).Length; new_bytes=(Get-Item -LiteralPath $newPath).Length
    base_version='1.5.0.4'; target_version='1.5.0.5'
}
$lease = $null; $model = $null
try {
    $lease = Open-TrenvoqComponentReplaceLease -InstallRoot $install -StageRoot $stage -VerifiedSpec $spec
    $model = [IO.File]::Open($modelPath,'Open','Read','None')
    $started = Invoke-TrenvoqComponentReplace -Lease $lease -Action Begin
    if ($started.state -cne 'await_bound_startup' -or
        (Get-FileHash -LiteralPath $oldPath).Hash.ToLowerInvariant() -cne $newHash -or
        (Get-FileHash -LiteralPath $lease.Backup).Hash.ToLowerInvariant() -cne $oldHash) { throw 'Native replacement did not prove both files.' }
    $rejected = $false
    try { $null = Invoke-TrenvoqComponentReplace -Lease $lease -Action Accept } catch { $rejected = $true }
    if (-not $rejected -or (Test-Path -LiteralPath $lease.Committed)) { throw 'Accepted an update without a running process and bound startup receipt.' }
    Close-TrenvoqComponentReplaceLease -Lease $lease
    $lease = $null
    $lease = Open-TrenvoqComponentReplaceLease -InstallRoot $install -StageRoot $stage -VerifiedSpec $spec
    $restored = Invoke-TrenvoqComponentReplace -Lease $lease -Action Recover
    if ($restored.state -cne 'old_ready_to_relaunch' -or
        (Get-FileHash -LiteralPath $oldPath).Hash.ToLowerInvariant() -cne $oldHash -or
        (Get-FileHash -LiteralPath $lease.Quarantine).Hash.ToLowerInvariant() -cne $newHash -or
        [IO.File]::ReadAllText($uninstallPath) -cne 'synthetic installer registration data') { throw 'Uncommitted replacement was not conservatively restored.' }
    $model.Dispose(); $model = $null
    if ([IO.File]::ReadAllText($modelPath) -cne 'synthetic immutable model') { throw 'Model was changed.' }
    Write-Output 'TRENVOQ_NATIVE_COMPONENT_REPLACE_LIBRARY_OK'
} finally {
    if ($model) { $model.Dispose() }
    if ($lease) { Close-TrenvoqComponentReplaceLease -Lease $lease }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
