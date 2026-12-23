[CmdletBinding()]
param(
 [Parameter(Mandatory)][ValidateSet('Package','Default','Alternate','Blocked','CommittedBlocked')][string]$Mode,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$CandidateSha,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$CandidateCommit,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$CandidateTree,
 [long]$CandidateBytes
)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') { throw 'Disposable hosted Windows is required' }
. ./tests/windows_bounded_process.ps1
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Pin([string]$p,[string]$h,[long]$b){Need (((Get-Item -LiteralPath $p).Length -eq $b) -and (Hash $p) -ceq $h) ('Exact input mismatch: '+$p)}
$here=$PSScriptRoot; $product='TRENVOQ-1.5.1.5-Windows-Maintenance.exe'
$setup=Join-Path $here ('out/'+$product)
$baselineSha='5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a'
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
$engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
if ($Mode -eq 'Package') {
 $raw=(Resolve-Path '.ci/candidate/AuroraFox.exe').Path
 $proof=Get-Content '.ci/candidate/provenance.json' -Raw | ConvertFrom-Json
 Need ($proof.schema -ceq 'trenvoq.windows.unsigned.hosted-review.v1' -and $proof.source_commit -ceq $CandidateCommit -and $proof.source_tree -ceq $CandidateTree -and $proof.maintenance_revision -ceq '1.5.1.5' -and $proof.win32_file_version -ceq '1.5.1.5' -and $proof.executable_sha256 -ceq $CandidateSha -and $proof.executable_bytes -eq $CandidateBytes -and $proof.signed -eq $false -and $proof.weights_bundled -eq $false -and $proof.brand_icon_resource -ceq 'exact_seven_images') 'Candidate proof mismatch'
 Pin $raw $CandidateSha $CandidateBytes
 $payload=Join-Path $here 'payload'
 Need (-not(Test-Path -LiteralPath $payload)) 'Expected fresh payload'
 New-Item -ItemType Directory -Path $payload|Out-Null
 Copy-Item -LiteralPath $raw -Destination (Join-Path $payload 'AuroraFox.exe')
 choco install innosetup --no-progress -y
 Need ($LASTEXITCODE -eq 0) 'Inno Setup install failed'
 & 'C:/Program Files (x86)/Inno Setup 6/ISCC.exe' ("/DNewHash="+$CandidateSha) (Join-Path $here 'maintenance.iss')
 Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $setup -PathType Leaf)) 'Small installation package failed'
 $h=Hash $setup
 Set-Content -LiteralPath ($setup+'.sha256') -Value "$h  $product" -Encoding ascii
 Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "setup_sha256=$h"
 Write-Host "MAINTENANCE_1515_PACKAGE_READY sha256=$h bytes=$((Get-Item -LiteralPath $setup).Length)"
 exit 0
}
Need ((Hash $setup) -ceq $env:SETUP_SHA) 'Maintenance installer hash mismatch'
$local=[Environment]::GetFolderPath('LocalApplicationData')
$profile=Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Godot/app_userdata/AuroraFox'
$dest=Join-Path $local 'Programs/AuroraFox'
$alternate=Join-Path $local 'Programs/TRENVOQ AI'
$managed=Join-Path $local 'TRENVOQ.ManagedUpdate'
$blocked=($Mode -in @('Blocked','CommittedBlocked'))
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
$instArgs=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS')
if ($Mode -eq 'CommittedBlocked'){
 Need (-not(Test-Path -LiteralPath $dest) -and (Test-Path -LiteralPath $alternate) -and (Test-Path -LiteralPath $profile) -and -not(Test-Path -LiteralPath $managed)) 'Not the exact committed predecessor fixture'
 $dest=$alternate
 Need ((Get-ItemProperty -LiteralPath $key).InstallLocation.TrimEnd('\') -ceq $dest) 'Prior committed installation registration mismatch'
} else {
 Need (-not(Test-Path -LiteralPath $dest) -and -not(Test-Path -LiteralPath $alternate) -and -not(Test-Path -LiteralPath $profile) -and -not(Test-Path -LiteralPath $managed)) 'Not clean hosted test profile'
 $base=(Resolve-Path '.ci/base1514/TRENVOQ-1.5.1.4-Windows-Full-Setup.exe').Path
 Pin $base 'd0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47' 2755425673
 $rc=Invoke-AuroraBoundedProcess -FilePath $base -ArgumentList $instArgs -Phase 'exact-full-1514' -TimeoutSeconds 1200
 Need ($rc -eq 0) 'Prior full install failed'
 Need ((Get-ItemProperty -LiteralPath $key).InstallLocation.TrimEnd('\') -ceq $dest) 'Prior install registration mismatch'
 if($Mode -eq 'Alternate'){
  Move-Item -LiteralPath $dest -Destination $alternate
  Set-ItemProperty -LiteralPath $key -Name InstallLocation -Value ($alternate+'\')
  $dest=$alternate
 }
 
}
$app=Join-Path $dest 'AuroraFox.exe'
$model=Join-Path $dest 'core_runtime/engine/aurorafox-core.gguf'
$engine=Join-Path $dest 'core_runtime/engine/llama-server.exe'
Pin $app $baselineSha 107835512;Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
$uninstaller=(Get-ChildItem -LiteralPath $dest -File -Filter 'unins*.exe'|Select-Object -First 1).FullName
$uninstallerHash=Hash $uninstaller
$chat=Join-Path $profile 'aurorafox_chats.json'
if($Mode -ne 'CommittedBlocked'){
 New-Item -ItemType Directory -Path $profile -Force|Out-Null
 $fixture=@{active_chat_id='maintenance-1515';chats=@(@{id='maintenance-1515';title='Maintenance synthetic profile';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
 Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
 Set-Content -LiteralPath (Join-Path $profile 'aurora_update_settings.json') -Value '{"auto_check":false,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
 
}
$chatHash=Hash $chat
$backup=Join-Path $local 'TRENVOQ-1.5.1.4-before-1.5.1.5.exe'
if($Mode -eq 'Blocked'){
 $id=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($dest.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant()
 $journal=Join-Path (Split-Path -Parent $dest) ('.tq-upd-'+$id)
 New-Item -ItemType Directory -Path $journal|Out-Null
 $sentinel=Join-Path $journal 'synthetic-evidence.txt'
 Set-Content -LiteralPath $sentinel -Value 'test only unresolved transaction' -Encoding utf8NoBOM
 $sentinelHash=Hash $sentinel
} elseif($Mode -eq 'CommittedBlocked'){
 $id=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($dest.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant()
 $journal=Join-Path (Split-Path -Parent $dest) ('.tq-upd-'+$id)
 $priorHashes=@{}
 foreach($leaf in @('prepared.json','committed.json','previous.exe','signed-input.bin')){$priorHashes[$leaf]=Hash (Join-Path $journal $leaf)}
 Need ($priorHashes['prepared.json'] -ceq $priorHashes['committed.json']) 'Not an exact terminal predecessor'
 Pin (Join-Path $journal 'previous.exe') 'a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0' 107738080
}
$rc=Invoke-AuroraBoundedProcess -FilePath $setup -ArgumentList $instArgs -Phase ('maintenance-1515-'+$Mode) -TimeoutSeconds 300
if($blocked){
 Need ($rc -ne 0) 'Unresolved journal must block small installer'
 Pin $app $baselineSha 107835512
 Need (-not(Test-Path -LiteralPath $backup)) 'Rejected operation wrote backup'
 if($Mode -eq 'Blocked'){Need ((Hash $sentinel) -ceq $sentinelHash) 'Rejected operation changed evidence'}
 else {foreach($leaf in $priorHashes.Keys){Need ((Hash (Join-Path $journal $leaf)) -ceq $priorHashes[$leaf]) 'Rejected operation changed committed evidence'}}
}else {
 Need ($rc -eq 0) 'Maintenance installer failed'
 Pin $app $CandidateSha $CandidateBytes;Pin $backup $baselineSha 107835512
}
Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
Need ((Hash $chat) -ceq $chatHash -and (Hash $uninstaller) -ceq $uninstallerHash -and (Get-ItemProperty -LiteralPath $key).InstallLocation.TrimEnd('\') -ceq $dest) 'Installer modified unrelated state'
if(-not $blocked){
 $logdir=Join-Path $env:RUNNER_TEMP 'tq1515-maintenance-launch';New-Item -ItemType Directory -Path $logdir|Out-Null
 $rc=Invoke-AuroraBoundedProcess -FilePath $app -ArgumentList @('--headless','--quit-after','600') -Phase 'maintenance-actual-launch' -TimeoutSeconds 120 -FailureLogDirectory $logdir
 Need ($rc -eq 0) 'New actual executable did not start'
 $saved=Get-Content -LiteralPath $chat -Raw|ConvertFrom-Json
 Need (@($saved.chats|Where-Object {$_.id -ceq 'maintenance-1515' -and $_.title -ceq 'Maintenance synthetic profile'}).Count -eq 1) 'Synthetic profile missing after launch'
}
Write-Host "TRENVOQ_1515_MAINTENANCE_QUALIFIED mode=$Mode model_unchanged=true engine_unchanged=true"
