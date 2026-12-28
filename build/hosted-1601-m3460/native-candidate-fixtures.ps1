[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Exe,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedSha256,
    [Parameter(Mandatory)][string]$Source
)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
Need ($IsWindows -and $env:CI -ceq 'true' -and $env:GITHUB_ACTIONS -ceq 'true' -and
    $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and
    $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-hosted-unsigned-m3460' -and
    $env:GITHUB_EVENT_NAME -ceq 'push') 'Disposable native test job only.'
foreach($secret in @('AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64','AURORA_ANDROID_KEYSTORE_BASE64','GH_TOKEN','GITHUB_TOKEN')) {
    Need (![Environment]::GetEnvironmentVariable($secret,'Process')) 'Credentials prohibited for native test.'
}
$runner=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot($runner))
Need ($drive.DriveType -eq [IO.DriveType]::Fixed -and $drive.AvailableFreeSpace -ge 1073741824) 'Need at least 1 GiB disposable space for native fixtures.'
$exeFull=(Resolve-Path -LiteralPath $Exe).Path
Need ($exeFull.StartsWith($runner,[StringComparison]::OrdinalIgnoreCase) -and (Sha $exeFull) -ceq $ExpectedSha256) 'Not the exact same-run unsigned build.'
Need ((Get-AuthenticodeSignature -LiteralPath $exeFull).Status -eq 'NotSigned') 'Expected unsigned build only.'
$sourceFull=(Resolve-Path -LiteralPath $Source).Path
Need ($sourceFull.StartsWith($runner,[StringComparison]::OrdinalIgnoreCase)) 'Source not on disposable runner.'
$sourcePin='294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8'
Need ((& git -C $sourceFull rev-parse HEAD).Trim() -ceq $sourcePin) 'Wrong source.'
$fixturePins=[ordered]@{
    'tests/windows_installed_knowledge_pack_smoke.ps1'='8db2f916b33ea32c80c7504dc99809f391b019e90af5a8dc4bbe16d9408f0745'
    'tests/windows_update_restart_native_smoke.ps1'='14d95f78c2a3ea97792e15baf637ba32fe9263cafe61ba33172d4fe45c8d5dd6'
    'tests/windows_updater_preservation_failure_test.ps1'='6e4a9bf455839dd0fe291b28b54e59207255b07bee85d529a2c01f6caae7694c'
    'update/windows_updater.ps1'='abacb3bc4653d8b4bfd09dede24fe915f248f4fbcb97529cb6b89d57c8d7ecd2'
}
foreach($entry in $fixturePins.GetEnumerator()) {
    $file=Join-Path $sourceFull $entry.Key
    Need ((Sha $file) -ceq $entry.Value) ('Fixture source differs: '+$entry.Key)
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
    Need ($errors.Count -eq 0) ('Fixture parse failure: '+$entry.Key)
}
# No existing product state is modified. Native admission uses Windows KnownFolder,
# not APPDATA/LOCALAPPDATA; check managed workspace and registration before starting.
$knownLocal=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
Need (![string]::IsNullOrWhiteSpace($knownLocal) -and [IO.Directory]::Exists($knownLocal)) 'Known LocalAppData unavailable.'
Need (!(Test-Path -LiteralPath (Join-Path $knownLocal 'TRENVOQ.ManagedUpdate'))) 'Managed workspace already exists; refuse fixture.'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
Need (!(Test-Path -LiteralPath $key)) 'Existing product registration must not be changed.'
$root=Join-Path $runner ('tq-m3460-'+[Guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'custom install'
$installed=Join-Path $install 'AuroraFox.exe'
$rule='TRENVOQ-M3460-'+[Guid]::NewGuid().ToString('N')
$createdKey=$false
$createdRule=$false
[void][IO.Directory]::CreateDirectory($install)
function Invoke-Held([string]$case) {
    $caseRoot=Join-Path $root $case
    $roaming=Join-Path $caseRoot 'Roaming'
    $local=Join-Path $caseRoot 'Local'
    [void][IO.Directory]::CreateDirectory($roaming)
    [void][IO.Directory]::CreateDirectory($local)
    $report=Join-Path $caseRoot 'result.json'
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$installed; $psi.WorkingDirectory=$install
    $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $psi.ArgumentList.Add('--headless')
    $psi.Environment['APPDATA']=$roaming
    $psi.Environment['LOCALAPPDATA']=$local
    $psi.Environment['AURORAFOX_INSTALLED_SMOKE_MODE']='knowledge-pack-v1'
    $psi.Environment['AURORAFOX_KNOWLEDGE_SMOKE_RESULT']=$report
    $process=[Diagnostics.Process]::Start($psi)
    try {
        $stdout=$process.StandardOutput.ReadToEndAsync()
        $stderr=$process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(30000)) { $process.Kill($true); [void]$process.WaitForExit(5000); throw "Held startup timed out: $case" }
        $output=$stdout.GetAwaiter().GetResult()+$stderr.GetAwaiter().GetResult()
        Need ($process.ExitCode -eq 78 -and $output -notmatch 'SCRIPT ERROR:|Parse Error:' -and
              !$output.Contains('AURORA_KNOWLEDGE_PACK_INSTALLER_OK') -and ![IO.File]::Exists($report)) "Expected native startup refusal: $case exit=$($process.ExitCode)"
        Need (@(Get-ChildItem -LiteralPath $roaming,$local -Recurse -File -Force | Where-Object { $_.FullName -match '[\\/]knowledge[\\/]|knowledge_pack_installer_smoke' }).Count -eq 0) "Held startup changed test knowledge state: $case"
        Write-Host "TRENVOQ_M3460_NATIVE_HELD case=$case exit=78 no_knowledge_proof=true"
    } finally { $process.Dispose() }
}
function Invoke-Knowledge([string]$case) {
    $reportDir=Join-Path $root $case
    & (Join-Path $sourceFull 'tests/windows_installed_knowledge_pack_smoke.ps1') -InstallDir $install -ReportDir $reportDir
    $reportFile=Join-Path $reportDir 'report.json'
    Need ([IO.File]::Exists($reportFile)) 'Missing nested smoke report.'
    $report=Get-Content -LiteralPath $reportFile -Raw | ConvertFrom-Json
    $proof=Get-Content -LiteralPath (Join-Path $reportDir 'knowledge-pack.result.json') -Raw | ConvertFrom-Json
    Need ($report.passed -eq $true -and $report.offline -eq $true -and $report.outbound_firewall_block -eq $true -and
          $report.durable_completion_observed -eq $true -and $report.production_floor_rejection_exercised -eq $true -and
          $report.completed_shards -eq 1 -and $report.status -ceq 'ready' -and $proof.schema -ceq 'aurorafox.installed-knowledge-smoke.v1') 'Invalid positive installed knowledge proof.'
    foreach($kind in @('state','manifest','shard')) {
        $path=[IO.Path]::GetFullPath([string]$proof.("${kind}_path"))
        $prefix=[IO.Path]::GetFullPath($reportDir).TrimEnd('\')+'\'
        Need ($path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($path) -and
              (Sha $path) -ceq [string]$proof.("${kind}_sha256")) 'Proof outside fixture or changed.'
    }
    Need ((Sha $installed) -ceq $ExpectedSha256) 'Native fixture modified product bytes.'
    Write-Host "TRENVOQ_M3460_NATIVE_KNOWLEDGE_OK case=$case sha256=$ExpectedSha256 durable=true offline=true resume=true"
}
try {
    [IO.File]::Copy($exeFull,$installed,$false)
    Need ((Sha $installed) -ceq $ExpectedSha256) 'Copy not exact.'
    New-NetFirewallRule -DisplayName $rule -Direction Outbound -Program $installed -Action Block -Profile Any | Out-Null
    $createdRule=$true
    Invoke-Held 'unregistered'
    # CreateSubKey creates missing ancestors, unlike the registry provider's New-Item
    # without -Force. Never replace an existing product registration.
    Need (!(Test-Path -LiteralPath $key)) 'Existing product registration appeared; refusing.'
    $relativeKey=$key.Substring('HKCU:\'.Length)
    $registry=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryView]::Registry64)
    try {
        $entry=$registry.CreateSubKey($relativeKey)
        Need ($null -ne $entry) 'Could not create fixture registration.'
        $createdKey=$true
        try {
            $entry.SetValue('InstallLocation',$install,[Microsoft.Win32.RegistryValueKind]::String)
            Need ([string]$entry.GetValue('InstallLocation') -ceq $install) 'Fixture registration value differs.'
        } finally { $entry.Dispose() }
    } finally { $registry.Dispose() }
    Need ((Get-ItemPropertyValue -LiteralPath $key -Name InstallLocation -ErrorAction Stop) -ceq $install) 'Fixture registry provider readback differs.'
    Write-Host 'TRENVOQ_M3460_NATIVE_REGISTRATION_OK'
    Invoke-Knowledge 'registered-clean'
    [IO.File]::WriteAllText((Join-Path $install 'active'),'unverified fixture only')
    Invoke-Held 'unverified-active'
    [IO.File]::Delete((Join-Path $install 'active'))
    Invoke-Knowledge 'registered-second-profile'
    Need ((Sha $exeFull) -ceq $ExpectedSha256) 'Original byte identity changed.'
} finally {
    if($createdKey) { Remove-Item -LiteralPath $key -Force -ErrorAction Stop }
    if($createdRule) { Remove-NetFirewallRule -DisplayName $rule -ErrorAction Stop }
    Need ($root.StartsWith($runner,[StringComparison]::OrdinalIgnoreCase)) 'Unsafe cleanup root.'
    if([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
Need (!(Test-Path -LiteralPath $key)) 'Fixture registration not removed.'
Need (!(Test-Path -LiteralPath (Join-Path $knownLocal 'TRENVOQ.ManagedUpdate'))) 'Unexpected managed workspace created.'
# Separate synthetic updater fixture, not a signed update of the newly built EXE.
& (Join-Path $sourceFull 'tests/windows_updater_preservation_failure_test.ps1')
& (Join-Path $sourceFull 'tests/windows_update_restart_native_smoke.ps1')
Need ((Sha $exeFull) -ceq $ExpectedSha256) 'Candidate SHA changed after fixtures.'
Write-Host 'TRENVOQ_M3460_NATIVE_FIXTURE_COMPLETE registered_exact_exe_two_passes=true refused_two_cases=true synthetic_rollback_separate=true no_signed_update=true'
