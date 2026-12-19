param(
    [Parameter(Mandatory=$true)][string]$Package,
    [Parameter(Mandatory=$true)][string]$InstallDir,
    [Parameter(Mandatory=$true)][int]$ParentPid,
    [Parameter(Mandatory=$true)][string]$ExeName,
    [Parameter(Mandatory=$true)][string]$ExpectedSha256,
    [Parameter(Mandatory=$true)][string]$HealthFile,
    [string]$ExpectedVersion = '',
    [string]$HealthNonce = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Keep this process on the modules that ship with its own PowerShell.
# Inherited PowerShell 7/user paths are not used by the Windows update helper.
$systemModules = [IO.Path]::Combine($PSHOME, 'Modules')
$env:PSModulePath = $systemModules

function Get-UpdateSha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant()
        } finally {
            $sha.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
}

function Test-UpdateHealthReceipt([string]$Path, [string]$Version, [string]$Nonce, [int]$ProcessId) {
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
        $expected = "ok|$Version|$Nonce|$ProcessId"
        if ($item.Length -ne $expected.Length) { return $false }
        $buffer = New-Object byte[] ($expected.Length + 1)
        $stream = [IO.File]::OpenRead($Path)
        try {
            $count = 0
            while ($count -lt $buffer.Length) {
                $read = $stream.Read($buffer, $count, $buffer.Length - $count)
                if ($read -eq 0) { break }
                $count += $read
            }
            return $count -eq $expected.Length -and [Text.Encoding]::ASCII.GetString($buffer, 0, $count) -ceq $expected
        } finally { $stream.Dispose() }
    } catch { return $false }
}

function Write-UpdateLog([string]$Message) {
    try {
        $logDir = Split-Path -Parent $HealthFile
        New-Item -ItemType Directory -Force -Path $logDir | Out-Null
        Add-Content -Path (Join-Path $logDir 'windows_updater.log') -Value "[$(Get-Date -Format s)] $Message" -Encoding UTF8
    } catch {}
}

function Wait-ForExit([int]$ProcessId, [int]$TimeoutSec = 90) {
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        if (-not $process) { return $true }
        Start-Sleep -Milliseconds 300
    }
    return $false
}

function Stop-AuroraRuntimeProcesses([string]$Root) {
    try {
        $prefix = ([IO.Path]::GetFullPath($Root).TrimEnd('\') + '\').ToLowerInvariant()
        $selfPid = $PID
        $processes = Get-CimInstance Win32_Process -ErrorAction Stop
        foreach ($process in $processes) {
            if ([int]$process.ProcessId -eq $selfPid) { continue }
            $path = [string]$process.ExecutablePath
            if ([string]::IsNullOrWhiteSpace($path)) { continue }
            $full = ([IO.Path]::GetFullPath($path)).ToLowerInvariant()
            if ($full.StartsWith($prefix)) {
                Write-UpdateLog "Stopping locked AuroraFox runtime pid=$($process.ProcessId) path=$path"
                Stop-Process -Id ([int]$process.ProcessId) -Force -ErrorAction SilentlyContinue
            }
        }
        Start-Sleep -Milliseconds 650
    } catch {
        Write-UpdateLog "Runtime process cleanup warning: $($_.Exception.Message)"
        Start-Sleep -Milliseconds 650
    }
}

function Preserve-LocalRuntime([string]$OldRoot, [string]$NewRoot) {
    $paths = @(
        'voice\.venv',
        'voice\models',
        'computer\.venv',
        'computer\models',
        'file_intelligence\.venv',
        'runtime\windows\python',
        'runtime\windows\cache'
    )
    foreach ($relative in $paths) {
        try {
            $source = Join-Path $OldRoot $relative
            $target = Join-Path $NewRoot $relative
            if (-not (Test-Path -LiteralPath $source)) { continue }
            if (Test-Path -LiteralPath $target) {
                $sourcePrefix = [IO.Path]::GetFullPath($source).TrimEnd('\') + '\'
                $reused = 0
                $copied = 0
                Get-ChildItem -LiteralPath $source -Force -Recurse -ErrorAction Stop | ForEach-Object {
                    $entry = $_
                    if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                        throw "Runtime preservation contains a link: $relative"
                    }
                    $destination = Join-Path $target $entry.FullName.Substring($sourcePrefix.Length)
                    if ($entry.PSIsContainer) {
                        New-Item -ItemType Directory -Force -Path $destination | Out-Null
                    } else {
                        $same = $false
                        if (Test-Path -LiteralPath $destination -PathType Leaf) {
                            $existing = Get-Item -LiteralPath $destination -ErrorAction Stop
                            if ($existing.Length -eq $entry.Length) {
                                $same = (Get-UpdateSha256 $entry.FullName) -eq (Get-UpdateSha256 $destination)
                            }
                        }
                        if ($same) {
                            $reused++
                        } else {
                            if (Test-Path -LiteralPath $destination -PathType Container) { throw "Runtime preservation path collision: $relative" }
                            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
                            Copy-Item -LiteralPath $entry.FullName -Destination $destination -Force -ErrorAction Stop
                            $copied++
                        }
                    }
                }
                Write-UpdateLog "Preserved $relative (reused=$reused copied=$copied)"
            } else {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
                Copy-Item -LiteralPath $source -Destination $target -Recurse -Force -ErrorAction Stop
                Write-UpdateLog "Preserved $relative"
            }
        } catch {
            Write-UpdateLog "Runtime preservation warning for $relative : $($_.Exception.Message)"
            throw "Runtime preservation failed for $relative : $($_.Exception.Message)"
        }
    }
}

function Start-AuroraProcess([string]$Executable, [string[]]$Arguments = @(), [switch]$PassThru) {
    $extension = [IO.Path]::GetExtension($Executable).ToLowerInvariant()
    if ($extension -in @('.cmd', '.bat')) {
        $escapedArgs = @($Arguments | ForEach-Object { '"' + ([string]$_).Replace('"', '""') + '"' })
        $commandLine = '"' + $Executable + '"'
        if ($escapedArgs.Count -gt 0) { $commandLine += ' ' + ($escapedArgs -join ' ') }
        $params = @{
            FilePath = $env:ComSpec
            ArgumentList = @('/d', '/s', '/c', ('"' + $commandLine + '"'))
            WindowStyle = 'Hidden'
        }
        if ($PassThru) { $params.PassThru = $true }
        return Start-Process @params
    }
    $params = @{
        FilePath = $Executable
    }
    # Windows Start-Process rejects an explicitly supplied empty ArgumentList.
    # Rollback has no arguments; the candidate still needs its health arguments.
    if ($Arguments -and $Arguments.Count -gt 0) { $params.ArgumentList = $Arguments }
    if ($PassThru) { $params.PassThru = $true }
    return Start-Process @params
}

$Package = [IO.Path]::GetFullPath($Package)
$InstallDir = [IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
$ExpectedSha256 = $ExpectedSha256.ToLowerInvariant()
$parentDir = Split-Path -Parent $InstallDir
$name = Split-Path -Leaf $InstallDir
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$staging = Join-Path $parentDir ($name + '.__new_' + $stamp)
$backup = Join-Path $parentDir ($name + '.__old_' + $stamp)
$newExe = Join-Path $InstallDir $ExeName
$previousActive = $true
$parentExited = $false

Write-UpdateLog "Updater started package=$Package install=$InstallDir parent=$ParentPid"

try {
    $boundReceipt = -not [string]::IsNullOrEmpty($ExpectedVersion) -or -not [string]::IsNullOrEmpty($HealthNonce)
    if ($boundReceipt -and ($ExpectedVersion -cnotmatch '^\d{1,8}(\.\d{1,8}){3}$' -or $HealthNonce -cnotmatch '^[a-f0-9]{64}$')) {
        throw 'Invalid version or nonce for update health receipt'
    }
    # Godot launches this helper from its own install directory. PowerShell's
    # Set-Location does not update the native process working directory, which
    # would keep the installation locked during Move-Item.
    [Environment]::CurrentDirectory = $parentDir
    Set-Location -LiteralPath $parentDir
    if (-not (Test-Path -LiteralPath $Package -PathType Leaf)) { throw 'Update package is missing' }
    $actual = Get-UpdateSha256 $Package
    if ($actual -ne $ExpectedSha256) { throw "SHA-256 mismatch: $actual" }

    $archive = Join-Path $systemModules 'Microsoft.PowerShell.Archive\Microsoft.PowerShell.Archive.psd1'
    Import-Module -Name $archive -ErrorAction Stop
    $parentExited = Wait-ForExit -ProcessId $ParentPid
    if (-not $parentExited) { throw 'AuroraFox did not exit in time' }
    Stop-AuroraRuntimeProcesses -Root $InstallDir

    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $staging | Out-Null
    Microsoft.PowerShell.Archive\Expand-Archive -LiteralPath $Package -DestinationPath $staging -Force

    if (-not (Test-Path -LiteralPath (Join-Path $staging $ExeName))) {
        $entries = @(Get-ChildItem -LiteralPath $staging -Force)
        if ($entries.Count -eq 1 -and $entries[0].PSIsContainer -and (Test-Path -LiteralPath (Join-Path $entries[0].FullName $ExeName))) {
            $inner = $entries[0].FullName
            Get-ChildItem -LiteralPath $inner -Force | ForEach-Object { Move-Item -LiteralPath $_.FullName -Destination $staging -Force }
            Remove-Item -LiteralPath $inner -Recurse -Force
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $staging $ExeName))) { throw "New package does not contain $ExeName" }

    # Preserve into the uninstalled staging tree. A copy failure (including
    # disk exhaustion) leaves the existing installation intact for retry.
    Preserve-LocalRuntime -OldRoot $InstallDir -NewRoot $staging

    if (Test-Path -LiteralPath $HealthFile) { Remove-Item -LiteralPath $HealthFile -Force }
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }

    Write-UpdateLog 'Switching application directories'
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            Move-Item -LiteralPath $InstallDir -Destination $backup -ErrorAction Stop
            $previousActive = $false
            break
        } catch {
            if ($attempt -eq 5) { throw }
            Write-UpdateLog "Install directory still busy, retry $attempt/5: $($_.Exception.Message)"
            Stop-AuroraRuntimeProcesses -Root $InstallDir
            Start-Sleep -Seconds 2
        }
    }
    try {
        Move-Item -LiteralPath $staging -Destination $InstallDir
    } catch {
        if (Test-Path -LiteralPath $InstallDir) { Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction SilentlyContinue }
        Move-Item -LiteralPath $backup -Destination $InstallDir
        $previousActive = $true
        throw
    }

    $newProcess = $null
    try {
        if (-not (Test-Path -LiteralPath $newExe -PathType Leaf)) { throw 'Updated executable disappeared after switch' }
        Write-UpdateLog 'Launching updated AuroraFox for health confirmation'
        $healthArgument = $HealthFile
        # Start-Process joins an argument array on Windows. The native executable
        # needs explicit quotes for a file path containing whitespace; the .cmd
        # fixture path is quoted by Start-AuroraProcess itself.
        if ([IO.Path]::GetExtension($newExe).ToLowerInvariant() -notin @('.cmd', '.bat') -and $HealthFile -match '\s') {
            $healthArgument = '"' + $HealthFile + '"'
        }
        $launchArguments = @('--', '--aurora-update-health', $healthArgument)
        if ($boundReceipt) {
            $launchArguments += @('--aurora-update-version', $ExpectedVersion, '--aurora-update-nonce', $HealthNonce)
        }
        $newProcess = Start-AuroraProcess -Executable $newExe -Arguments $launchArguments -PassThru

        $deadline = (Get-Date).AddSeconds(45)
        $healthy = $false
        while ((Get-Date) -lt $deadline) {
            if ($boundReceipt) {
                if ($newProcess -and -not $newProcess.HasExited -and (Test-UpdateHealthReceipt $HealthFile $ExpectedVersion $HealthNonce $newProcess.Id)) {
                    $healthy = $true
                    break
                }
            } elseif (Test-Path -LiteralPath $HealthFile -PathType Leaf) {
                # An older Update button supplies no bound receipt arguments.
                $healthy = $true
                break
            }
            if ($newProcess -and $newProcess.HasExited) { break }
            Start-Sleep -Milliseconds 350
        }
        if (-not $healthy) { throw 'Updated AuroraFox did not pass startup health check' }
    } catch {
        $startupError = $_.Exception.Message
        Write-UpdateLog "Startup failed, rolling back: $startupError"
        try { if ($newProcess -and -not $newProcess.HasExited) { Stop-Process -Id $newProcess.Id -Force -ErrorAction SilentlyContinue } } catch {}
        Stop-AuroraRuntimeProcesses -Root $InstallDir
        if ($boundReceipt -and (Test-Path -LiteralPath $HealthFile -PathType Leaf)) {
            Remove-Item -LiteralPath $HealthFile -Force -ErrorAction SilentlyContinue
        }

        # Do not destroy the failed tree until the old tree is back in place.
        # If either move fails, the backup remains intact for offline recovery.
        if (Test-Path -LiteralPath $InstallDir) {
            Move-Item -LiteralPath $InstallDir -Destination $staging -ErrorAction Stop
        }
        Move-Item -LiteralPath $backup -Destination $InstallDir -ErrorAction Stop
        $previousActive = $true
        throw "Updated AuroraFox startup failed; rollback completed: $startupError"
    }

    Write-UpdateLog 'Update health check passed'
    Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $Package -Force -ErrorAction SilentlyContinue
    Write-UpdateLog 'Update completed successfully'
    exit 0
}
catch {
    Write-UpdateLog ("ERROR: " + $_.Exception.Message)
    try {
        if ((Test-Path -LiteralPath $InstallDir) -and -not (Test-Path -LiteralPath $backup) -and (Test-Path -LiteralPath $staging)) {
            Remove-Item -LiteralPath $staging -Recurse -Force
        }
    } catch {
        Write-UpdateLog ("Staging cleanup failed: " + $_.Exception.Message)
    }
    try {
        if ((Test-Path -LiteralPath $backup) -and -not (Test-Path -LiteralPath $InstallDir)) {
            Move-Item -LiteralPath $backup -Destination $InstallDir -ErrorAction Stop
            $previousActive = $true
        }
    } catch {
        Write-UpdateLog ("Rollback recovery failed: " + $_.Exception.Message)
    }
    if ($previousActive -and (Test-Path -LiteralPath $newExe -PathType Leaf)) {
        try {
            # Godot quits immediately after handoff. Recover even when verification
            # failed before any swap, but do not launch a duplicate of a live parent.
            if ($parentExited -or (Wait-ForExit -ProcessId $ParentPid -TimeoutSec 15)) {
                Start-AuroraProcess -Executable $newExe | Out-Null
                Write-UpdateLog 'Previous AuroraFox restarted after update failure'
            } else {
                Write-UpdateLog 'Previous AuroraFox process is still running'
            }
        } catch {
            Write-UpdateLog ("Previous AuroraFox did not restart: " + $_.Exception.Message)
        }
    }
    exit 1
}
