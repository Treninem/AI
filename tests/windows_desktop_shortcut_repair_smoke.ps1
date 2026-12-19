$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'Isolated Windows Actions only.' }
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
$desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
$old = Join-Path $desktop 'AuroraFox.lnk'
$new = Join-Path $desktop 'TRENVOQ AI.lnk'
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
    Invoke-Repair 10
    $link = $shell.CreateShortcut($old); $link.TargetPath = $exe; $link.WorkingDirectory = $root; $link.Save()
    $before = Get-Hash $old
    Invoke-Repair 0
    if ((Get-Hash $old) -ne $before) { throw 'Legacy link changed.' }
    $link = $shell.CreateShortcut($new)
    if ($link.TargetPath -ne $exe -or $link.WorkingDirectory -ne $root -or $link.Arguments -or $link.IconLocation -notmatch (('^' + [regex]::Escape($exe) + '\s*,\s*0$'))) { throw 'Installed link mismatch.' }
    $newHash = Get-Hash $new
    Invoke-Repair 11
    if ((Get-Hash $old) -ne $before -or (Get-Hash $new) -ne $newHash) { throw 'Collision changed existing links.' }
    [IO.File]::Delete($new)
    $link = $shell.CreateShortcut($old); $link.Arguments = '--custom'; $link.Save()
    $before = Get-Hash $old
    Invoke-Repair 10
    if ((Get-Hash $old) -ne $before -or (Test-Path -LiteralPath $new)) { throw 'Customized link was touched.' }
    if ((Get-Hash $exe) -ne $exeHash) { throw 'Application bytes changed.' }
    Write-Output 'TRENVOQ_WINDOWS_SHORTCUT_REPAIR_OK'
} finally {
    foreach ($path in @($old,$new)) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
    if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key -ErrorAction SilentlyContinue }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
# Expected no-op child exit codes are tested above, not workflow failures.
exit 0
