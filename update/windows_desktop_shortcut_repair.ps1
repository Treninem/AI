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
$stage = $null
$status = 12
try {
    $root = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1').InstallLocation
    if ([string]::IsNullOrWhiteSpace($root) -or
        -not [string]::Equals([IO.Path]::Combine($root, 'AuroraFox.exe'), $AppExe, [StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-LocalPath $AppExe) -or -not [IO.File]::Exists($AppExe)) { exit 12 }
    $desk = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)
    if (-not (Test-LocalPath $desk) -or -not [IO.Directory]::Exists($desk)) { exit 12 }
    $old = Join-Path $desk 'AuroraFox.lnk'
    $new = Join-Path $desk 'TRENVOQ AI.lnk'
    if (Test-Path -LiteralPath $new) { exit 11 }
    if (-not [IO.File]::Exists($old) -or -not (Test-LocalPath $old)) { exit 10 }
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($old)
    if (-not [string]::Equals($link.TargetPath, $AppExe, [StringComparison]::OrdinalIgnoreCase) -or
        $link.Arguments -or -not [string]::Equals($link.WorkingDirectory, [IO.Path]::GetDirectoryName($AppExe), [StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-StandardIcon $link.IconLocation $AppExe)) { exit 10 }
    $stage = Join-Path $desk ('.trenvoq-shortcut-' + [Guid]::NewGuid().ToString('N') + '.lnk')
    if (Test-Path -LiteralPath $stage) { $stage = $null; exit 12 }
    $link = $shell.CreateShortcut($stage)
    $link.TargetPath = $AppExe
    $link.WorkingDirectory = [IO.Path]::GetDirectoryName($AppExe)
    $link.IconLocation = "$AppExe,0"
    $link.Save()
    if (-not (Test-LocalPath $stage) -or -not (Test-LocalPath $desk)) { exit 12 }
    # Same-directory move fails when the destination exists. Old link is never touched.
    [IO.File]::Move($stage, $new)
    $stage = $null
    $status = 0
} catch {
    $status = 12
} finally {
    if ($stage -and [IO.File]::Exists($stage)) { [IO.File]::Delete($stage) }
}
exit $status
