$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'Isolated Windows Actions only.' }
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
$desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
$old = Join-Path $desktop 'AuroraFox.lnk'
$new = Join-Path $desktop 'TRENVOQ AI.lnk'
$residueBefore = @(Get-ChildItem -LiteralPath $desktop -Force | Where-Object { $_.Name -like '.trenvoq-shortcut-*' -or $_.Name -like '.trenvoq-legacy-*' } | Select-Object -ExpandProperty Name | Sort-Object)
if ((Test-Path -LiteralPath $key) -or (Test-Path -LiteralPath $old) -or (Test-Path -LiteralPath $new)) { throw 'Existing state must not be modified.' }
$root = Join-Path $env:RUNNER_TEMP ('trenvoq-shortcut-' + [Guid]::NewGuid().ToString('N'))
$exe = Join-Path $root 'AuroraFox.exe'
$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\update\windows_desktop_shortcut_repair.ps1'))
$q = "'" + $exe.Replace("'", "''") + "'"
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("& {`n$source`n} $q"))
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
function Invoke-Repair([int]$Expected) {
    & $ps -NoProfile -NonInteractive -EncodedCommand $encoded
    if ($LASTEXITCODE -ne $Expected) { throw "Expected $Expected; got $LASTEXITCODE" }
}
function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
try {
    [void][IO.Directory]::CreateDirectory($root)
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\cmd.exe') -Destination $exe
    $exeHash = Get-Hash $exe
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -LiteralPath $key -Name InstallLocation -Value $root | Out-Null
    $shell = New-Object -ComObject WScript.Shell
    Invoke-Repair 0
    $link = $shell.CreateShortcut($new)
    if ($link.TargetPath -ne $exe -or $link.WorkingDirectory -ne $root -or $link.Arguments -or $link.IconLocation -notmatch (('^' + [regex]::Escape($exe) + '\s*,\s*0$'))) { throw 'Installed link mismatch.' }
    $newHash = Get-Hash $new
    Invoke-Repair 13
    if ((Get-Hash $new) -ne $newHash -or (Test-Path -LiteralPath $old)) { throw 'Idempotence failed.' }
    $link = $shell.CreateShortcut($old); $link.TargetPath = $exe; $link.WorkingDirectory = $root; $link.Save()
    Invoke-Repair 0
    if ((Get-Hash $new) -ne $newHash -or (Test-Path -LiteralPath $old)) { throw 'Legacy cleanup failed.' }
    [IO.File]::Delete($new)
    $link = $shell.CreateShortcut($old); $link.TargetPath = $exe; $link.WorkingDirectory = $root; $link.Save()
    Invoke-Repair 0
    if ((Test-Path -LiteralPath $old) -or -not [IO.File]::Exists($new)) { throw 'Legacy migration failed.' }
    $link = $shell.CreateShortcut($old); $link.TargetPath = $exe; $link.WorkingDirectory = $root; $link.Arguments = '--custom'; $link.Save()
    $before = Get-Hash $old; $newHash = Get-Hash $new
    Invoke-Repair 14
    if ((Get-Hash $old) -ne $before -or (Get-Hash $new) -ne $newHash) { throw 'Custom old touched.' }
    [IO.File]::Delete($new)
    $link = $shell.CreateShortcut($new); $link.TargetPath = (Join-Path $env:SystemRoot 'System32\cmd.exe'); $link.WorkingDirectory = $root; $link.Save()
    $newHash = Get-Hash $new
    Invoke-Repair 11
    if ((Get-Hash $old) -ne $before -or (Get-Hash $new) -ne $newHash) { throw 'Foreign collision changed.' }
    [IO.File]::Delete($new)
    Invoke-Repair 14
    if ((Get-Hash $old) -ne $before -or -not [IO.File]::Exists($new)) { throw 'Unexpected old change.' }
    if ((Get-Hash $exe) -ne $exeHash) { throw 'Application bytes changed.' }
    $residueAfter = @(Get-ChildItem -LiteralPath $desktop -Force | Where-Object { $_.Name -like '.trenvoq-shortcut-*' -or $_.Name -like '.trenvoq-legacy-*' } | Select-Object -ExpandProperty Name | Sort-Object)
    if (($residueBefore -join '|') -cne ($residueAfter -join '|')) { throw 'Unexpected staging or legacy quarantine residue.' }
    Write-Output 'TRENVOQ_WINDOWS_SHORTCUT_REPAIR_OK'
} finally {
    foreach ($path in @($old,$new)) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
    if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key -ErrorAction SilentlyContinue }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
# Expected no-op child exit codes are tested above, not workflow failures.
exit 0
