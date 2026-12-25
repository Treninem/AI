param([string]$AppExe)
$ErrorActionPreference = 'Stop'
function Test-LocalPath([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\') { return $false }
    $item = Get-Item -LiteralPath $Path -Force
    while ($null -ne $item) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        $item = if ($item -is [IO.DirectoryInfo]) { $item.Parent } else { $item.Directory }
    }
    return $true
}
function Test-StandardIcon([string]$Location, [string]$ExpectedExe) {
    if ([string]::IsNullOrWhiteSpace($Location)) { return $true }
    $comma = $Location.LastIndexOf(',')
    if ($comma -lt 0 -or $Location.Substring($comma + 1).Trim() -cne '0') { return $false }
    $file = $Location.Substring(0, $comma).Trim().Trim('"')
    return $file.Length -eq 0 -or [string]::Equals($file, $ExpectedExe, [StringComparison]::OrdinalIgnoreCase)
}
function Test-OwnedShortcut([string]$Path, [string]$ExpectedExe, $Shell) {
    if (-not [IO.File]::Exists($Path) -or -not (Test-LocalPath $Path)) { return $false }
    $entry = $Shell.CreateShortcut($Path)
    return ([string]::Equals($entry.TargetPath, $ExpectedExe, [StringComparison]::OrdinalIgnoreCase) -and
        [string]::Equals($entry.WorkingDirectory, [IO.Path]::GetDirectoryName($ExpectedExe), [StringComparison]::OrdinalIgnoreCase) -and
        ([string]$entry.Arguments).Length -eq 0 -and [string]::IsNullOrWhiteSpace($entry.Hotkey) -and
        $entry.WindowStyle -eq 1 -and $entry.Description -cin @('', 'AuroraFox', 'TRENVOQ AI') -and
        (Test-StandardIcon $entry.IconLocation $ExpectedExe))
}
function Get-LinkHash([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
function Repair-Shortcut {
    $root = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1').InstallLocation
    if ([string]::IsNullOrWhiteSpace($root) -or
        -not [string]::Equals([IO.Path]::Combine($root, 'AuroraFox.exe'), $AppExe, [StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-LocalPath $AppExe) -or -not [IO.File]::Exists($AppExe)) { return 12 }
    $desk = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
    if (-not (Test-LocalPath $desk) -or -not [IO.Directory]::Exists($desk)) { return 12 }
    $old = Join-Path $desk 'AuroraFox.lnk'
    $new = Join-Path $desk 'TRENVOQ AI.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $created = $false
    if (Test-Path -LiteralPath $new) {
        if (-not (Test-OwnedShortcut $new $AppExe $shell)) { return 11 }
    } else {
        $stage = Join-Path $desk ('.trenvoq-shortcut-' + [Guid]::NewGuid().ToString('N') + '.lnk')
        $stageHash = ''
        try {
            if ((Test-Path -LiteralPath $stage) -or -not (Test-LocalPath $desk)) { return 12 }
            $link = $shell.CreateShortcut($stage)
            $link.TargetPath = $AppExe
            $link.WorkingDirectory = [IO.Path]::GetDirectoryName($AppExe)
            $link.IconLocation = "$AppExe,0"
            $link.Save()
            if (-not (Test-OwnedShortcut $stage $AppExe $shell)) { return 12 }
            $stageHash = Get-LinkHash $stage
            [IO.File]::Move($stage, $new)
            if (-not (Test-OwnedShortcut $new $AppExe $shell) -or (Get-LinkHash $new) -cne $stageHash) { return 12 }
            $created = $true
        } finally {
            if ($stageHash -and [IO.File]::Exists($stage) -and (Test-OwnedShortcut $stage $AppExe $shell) -and (Get-LinkHash $stage) -ceq $stageHash) {
                [IO.File]::Delete($stage)
            }
        }
    }
    if (-not (Test-Path -LiteralPath $old)) { if ($created) { return 0 }; return 13 }
    if (-not (Test-OwnedShortcut $old $AppExe $shell)) { return 14 }
    $oldHash = Get-LinkHash $old
    $newHash = Get-LinkHash $new
    $quarantine = Join-Path $desk ('.trenvoq-legacy-' + [Guid]::NewGuid().ToString('N') + '.lnk')
    if ((Test-Path -LiteralPath $quarantine) -or -not (Test-LocalPath $desk)) { return 12 }
    [IO.File]::Move($old, $quarantine)
    try {
        if ((Test-OwnedShortcut $quarantine $AppExe $shell) -and (Get-LinkHash $quarantine) -ceq $oldHash -and
            (Test-OwnedShortcut $new $AppExe $shell) -and (Get-LinkHash $new) -ceq $newHash -and
            -not (Test-Path -LiteralPath $old)) {
            [IO.File]::Delete($quarantine)
            return 0
        }
    } catch { }
    try {
        if ([IO.File]::Exists($quarantine) -and -not (Test-Path -LiteralPath $old)) {
            [IO.File]::Move($quarantine, $old)
            return 12
        }
    } catch { }
    return 15
}
$status = 12
$mutex = $null
$locked = $false
try {
    $mutex = [Threading.Mutex]::new($false, 'Local\TRENVOQ-DesktopShortcutRepair-8C21F024')
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if ($locked) { $status = Repair-Shortcut }
} catch { $status = 12 }
finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}
exit $status
