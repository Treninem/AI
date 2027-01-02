[CmdletBinding()]
param([Parameter(Mandatory)][string]$Offer,[Parameter(Mandatory)][string]$Source)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$file) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() }
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-completion-observation-qualification') 'Wrong closed native rollback environment.'
Need ([string]::IsNullOrEmpty($env:UPDATE_KEY_B64)) 'Sign key must not be inherited.'
$manifest=Join-Path $Offer 'update.json'
$sig=Join-Path $Offer 'update.sig'
$public=Join-Path $Source 'update/release_public.pub'
# Independent verifier, no key material. No untrusted arguments or signature output.
& openssl dgst -sha256 -verify $public -signature $sig $manifest
Need ($LASTEXITCODE -eq 0 -and (Sha $manifest) -ceq $env:TQ_UNSIGNED_MANIFEST_SHA) 'Signed input identity failed.'
$m=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$r=$m.windows_components
$d=$r.descriptor
Need ($m.version -ceq '1.6.1.0' -and $d.base_version -ceq '1.6.0.3' -and $d.target_version -ceq '1.6.1.0' -and $d.target_commit -ceq '918842fc6cd1aff191f3bd169b7036d11715e3eb') 'Signed exact transition.'
$old=@($r.base_files | Where-Object path -CEQ 'AuroraFox.exe')
$new=@($d.files | Where-Object path -CEQ 'AuroraFox.exe')
Need ($old.Count -eq 1 -and $new.Count -eq 1) 'Executable-only scope.'
$prior=Join-Path $Offer 'prior.exe'
$zip=Join-Path $Offer 'TRENVOQ-AI-Windows-components.zip'
Need ((Sha $prior) -ceq $old[0].sha256 -and (Get-Item -LiteralPath $prior).Length -eq $old[0].size -and (Sha $zip) -ceq $d.overlay.sha256 -and (Get-Item -LiteralPath $zip).Length -eq $d.overlay.size) 'Signed bytes mismatch.'
. (Join-Path $Source 'update/windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
# Owned private fixture, no real install or model download.
$root=Join-Path $env:RUNNER_TEMP ('tq-closed-'+[Guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $root)) 'Fixture collision.'
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($root)
$install=Join-Path $root 'install'
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($install)
$lease=$null; $model=$null
try {
    $live=Join-Path $install 'AuroraFox.exe'
    Copy-Item -LiteralPath $prior -Destination $live
    $sentinel=Join-Path $install 'model-sentinel.txt'
    $history=Join-Path $install 'history-sentinel.txt'
    $uninstaller=Join-Path $install 'unins000.dat'
    [IO.File]::WriteAllText($sentinel,'synthetic model preservation sentinel, not model bytes')
    [IO.File]::WriteAllText($history,'synthetic history preservation sentinel')
    [IO.File]::WriteAllText($uninstaller,'synthetic installer registration data')
    $pins=@((Sha $sentinel),(Sha $history),(Sha $uninstaller))
    $targetJson=ConvertTo-Json -Compress -InputObject @([ordered]@{path='AuroraFox.exe';size=[long]$new[0].size;sha256=$new[0].sha256})
    $staged=& (Join-Path $Source 'update/windows_component_stage.ps1') -InstallRoot $install -Package $zip -PackageSize $d.overlay.size -PackageSha256 $d.overlay.sha256 -VerifiedTargetJson $targetJson -ChangedPathsJson '["AuroraFox.exe"]' -VerifiedAppPathsJson '["AuroraFox.exe"]' -Mode ExecutableOnly | ConvertFrom-Json
    Need ($staged.ok -eq $true -and $staged.phase -ceq 'VerifyStaging' -and @($staged.files).Count -eq 1 -and $staged.files[0].sha256 -ceq $new[0].sha256) 'Exact stage verification failed.'
    $stage=[string]$staged.staged_root
    $spec=@{manifest_sha256=(Sha $manifest);base_version='1.6.0.3';target_version='1.6.1.0';old_bytes=[long]$old[0].size;old_sha256=$old[0].sha256;new_bytes=[long]$new[0].size;new_sha256=$new[0].sha256;nonce=([Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N'))}
    $lease=Open-TrenvoqComponentReplaceLease -InstallRoot $install -StageRoot $stage -VerifiedSpec $spec
    $model=[IO.File]::Open($sentinel,'Open','Read','None')
    $started=Invoke-TrenvoqComponentReplace -Lease $lease -Action Begin
    Need ($started.state -ceq 'await_bound_startup' -and (Sha $live) -ceq $spec.new_sha256 -and (Sha $lease.Backup) -ceq $spec.old_sha256) 'Real executable replacement/backup failed.'
    $rejected=$false
    try { $null=Invoke-TrenvoqComponentReplace -Lease $lease -Action Accept } catch { $rejected=$true }
    Need ($rejected -and !(Test-Path -LiteralPath $lease.Committed)) 'Missing startup receipt accepted.'
    Close-TrenvoqComponentReplaceLease -Lease $lease; $lease=$null
    $lease=Open-TrenvoqComponentReplaceLease -InstallRoot $install -StageRoot $stage -VerifiedSpec $spec
    $restored=Invoke-TrenvoqComponentReplace -Lease $lease -Action Recover
    Need ($restored.state -ceq 'old_ready_to_relaunch' -and (Sha $live) -ceq $spec.old_sha256 -and (Sha $lease.Quarantine) -ceq $spec.new_sha256) 'Real executable rollback failed.'
    $model.Dispose();$model=$null
    Need ((Sha $sentinel) -ceq $pins[0] -and (Sha $history) -ceq $pins[1] -and (Sha $uninstaller) -ceq $pins[2]) 'Synthetic preservation sentinels changed.'
    Write-Host 'TRENVOQ_M3550_REAL_EXE_STAGE_SWAP_REFUSAL_ROLLBACK_OK SYNTHETIC_DATA_ONLY NO_FULL_INSTALL NO_RUNTIME_START'
} finally {
    if($model) { $model.Dispose() }
    if($lease) { Close-TrenvoqComponentReplaceLease -Lease $lease }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
}
