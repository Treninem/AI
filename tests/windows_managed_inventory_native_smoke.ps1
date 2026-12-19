[CmdletBinding()]
param([string]$ProbePath)
$ErrorActionPreference='Stop'
if (-not $ProbePath) { $ProbePath = Join-Path $PSScriptRoot '..\update\windows_component_inventory.ps1' }
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'Dedicated native Windows Actions runner only.'
}
$root=Join-Path $env:RUNNER_TEMP ('ManagedProbe-'+[Guid]::NewGuid().ToString('N'))
$apiDir=Join-Path $root 'api'
$computerDir=Join-Path $root 'computer'
$exe=Join-Path $root 'AuroraFox.exe'
$api=Join-Path $apiDir 'install_api.ps1'
$computer=Join-Path $computerDir 'install_computer.ps1'
$source=Join-Path $root 'Fixture.cs'
$outside=Join-Path $root 'outside'
$owner=$null
$originalAcl=$null
function Assert($truth,[string]$what) {
    if (-not $truth) { throw $what }
}
function Hash([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Invoke-Probe([int]$pidValue) {
    & $ProbePath -Root $root -ManagedProbe -OwnerPid $pidValue | ConvertFrom-Json
}
function Row($data,[string]$path) { $data.files | Where-Object { $_.path -ceq $path } }
function ExpectUnsafeComputer($probe,[string]$case) {
    $row=Row $probe 'computer/install_computer.ps1'
    Assert (-not $probe.ok -and -not $probe.reparse_free -and $row.state -ceq 'error') "$case was not a hard error"
}
try {
    foreach ($dir in @($apiDir,$computerDir,$outside)) { [void][IO.Directory]::CreateDirectory($dir) }
    $csc=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    [IO.File]::WriteAllText($source, 'class Fixture { static void Main() { System.Threading.Thread.Sleep(90000); } }')
    & $csc /nologo /target:exe "/out:$exe" $source
    if ($LASTEXITCODE -ne 0) { throw 'Fixture compile failed.' }
    [IO.File]::WriteAllText($api,'local API bytes; never execute this file')
    $owner=Start-Process -FilePath $exe -WorkingDirectory $root -PassThru -WindowStyle Hidden
    $baseline=Invoke-Probe $owner.Id
    Assert ($baseline.ok -and $baseline.files.Count -eq 3) ('Baseline managed proof missing: ' + ($baseline | ConvertTo-Json -Depth 4 -Compress))
    foreach ($name in @('AuroraFox.exe','api/install_api.ps1')) {
        $row=Row $baseline $name
        $expected=Join-Path $root $name
        Assert ($row.state -ceq 'present' -and $row.sha256 -ceq (Hash $expected) -and $row.size -eq (Get-Item -LiteralPath $expected).Length) "Incorrect baseline $name"
    }
    $missing=Row $baseline 'computer/install_computer.ps1'
    Assert ($missing.state -ceq 'missing' -and @($missing.PSObject.Properties).Count -eq 2) 'Optional safe absence not proven'
    $wrongOwner=Invoke-Probe $PID
    Assert (-not $wrongOwner.ok) 'Unexpected same-user PowerShell process was accepted'
    $permit=ConvertTo-Json -Compress -InputObject @([ordered]@{path='AuroraFox.exe';size=(Get-Item -LiteralPath $exe).Length;sha256=(Hash $exe)})
    $legacy=& $ProbePath -Root $root -PermitListJson $permit -Phase Scan | ConvertFrom-Json
    Assert ($legacy.ok -and $legacy.phase -ceq 'Scan' -and $legacy.files.Count -eq 1 -and $legacy.files[0].sha256 -ceq (Hash $exe)) 'Legacy exact scan changed'

    [IO.File]::WriteAllBytes($computer,[byte[]]@())
    $empty=Row (Invoke-Probe $owner.Id) 'computer/install_computer.ps1'
    Assert ($empty.state -ceq 'present' -and $empty.size -eq 0 -and $empty.sha256 -ceq (Hash $computer)) 'Empty/damaged permitted file not identified'
    [IO.File]::WriteAllText($computer,'computer bytes; never execute')
    $open=[IO.File]::Open($computer,'Open','ReadWrite','None')
    try { ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'exclusive sharing' } finally { $open.Dispose() }

    $originalAcl=Get-Acl -LiteralPath $computer
    $denied=Get-Acl -LiteralPath $computer
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::ReadData,'Deny')
    $denied.AddAccessRule($rule)
    Set-Acl -LiteralPath $computer -AclObject $denied
    try { ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'ACL deny' } finally {
        Set-Acl -LiteralPath $computer -AclObject $originalAcl
        $originalAcl=$null
    }

    Set-Content -LiteralPath $computer -Stream 'fixture-ads' -Value 'must not be read'
    ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'named stream'
    Remove-Item -LiteralPath $computer -Stream 'fixture-ads'

    Remove-Item -LiteralPath $computer
    $shadow=Join-Path $computerDir 'Install_computer.ps1'
    [IO.File]::WriteAllText($shadow,'case alias')
    ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'case alias'
    Remove-Item -LiteralPath $shadow

    $outsideFile=Join-Path $outside 'install_computer.ps1'
    [IO.File]::WriteAllText($outsideFile,'linked sentinel')
    $before=Hash $outsideFile
    New-Item -ItemType HardLink -Path $computer -Target $outsideFile | Out-Null
    ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'hardlink'
    Remove-Item -LiteralPath $computer
    New-Item -ItemType SymbolicLink -Path $computer -Target $outsideFile | Out-Null
    ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'symlink'
    Remove-Item -LiteralPath $computer
    Remove-Item -LiteralPath $computerDir
    $noParent=Invoke-Probe $owner.Id
    ExpectUnsafeComputer $noParent 'missing parent'
    New-Item -ItemType Junction -Path $computerDir -Target $outside | Out-Null
    ExpectUnsafeComputer (Invoke-Probe $owner.Id) 'junction parent'
    Assert ((Hash $outsideFile) -ceq $before) 'Linked sentinel was mutated'
    Write-Output 'TRENVOQ_WINDOWS_MANAGED_PROBE_OK exact_v1=true safe_missing=true zero_file=true acl=true ads=true case=true junction=true hardlink=true'
} finally {
    if ($null -ne $originalAcl) { Set-Acl -LiteralPath $computer -AclObject $originalAcl -ErrorAction SilentlyContinue }
    if ($owner) {
        if (-not $owner.HasExited) { Stop-Process -Id $owner.Id -Force -ErrorAction SilentlyContinue }
        $owner.Dispose()
    }
    $l=Get-Item -LiteralPath $computerDir -Force -ErrorAction SilentlyContinue
    if ($l -and ($l.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        & (Join-Path $env:SystemRoot 'System32\cmd.exe') /d /c ('rmdir "'+$computerDir+'"')
    }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
