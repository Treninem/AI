param([Parameter(Mandatory)][ValidateSet('Default','Alternate','Blocked','CommittedBlocked')][string]$Mode,[Parameter(Mandatory)][string]$InputRoot)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Pin([string]$p,[string]$h,[long]$bytes){$f=Get-Item -LiteralPath $p;Need ((-not $f.PSIsContainer) -and -not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $f.Length -eq $bytes -and (Hash $p) -ceq $h) ('Exact input mismatch: '+$p)}
function PE([string]$p){$v=[Diagnostics.FileVersionInfo]::GetVersionInfo($p);'{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart}
Need ($IsWindows -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-maintenance-qualification') 'Exact disposable Windows only'
Remove-Item Env:GH_TOKEN -ErrorAction SilentlyContinue
Remove-Item Env:GITHUB_TOKEN -ErrorAction SilentlyContinue
Need (-not(Test-Path Env:GH_TOKEN) -and -not(Test-Path Env:GITHUB_TOKEN)) 'No acquisition token for installer execution'
$repo=(Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
Set-Location -LiteralPath $repo
Need ((git rev-parse HEAD).Trim() -ceq $env:GITHUB_SHA -and (git rev-parse 'HEAD^1').Trim() -ceq '1e017d479dde52279a3e9e5d6741738ed52690f5' -and (git rev-parse 'HEAD^1^{tree}').Trim() -ceq '674b57f7302e7900fcf6d9557220f69f92bad211' -and (git rev-list --parents -n 1 HEAD).Trim().Split(' ').Count -eq 2) 'Exact package lineage required'
$runner=(Resolve-Path $env:RUNNER_TEMP).Path.TrimEnd('\')
$InputRoot=(Resolve-Path -LiteralPath $InputRoot).Path
Need ($InputRoot.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase)) 'Runner-owned verified acquisition only'
Pin (Join-Path $repo 'tests/windows_bounded_process.ps1') '59f89ef97ccef8c45c58ff90e841fe0b8f2f78a0093b5c9c0334967399c3e59a' 3769
. (Join-Path $repo 'tests/windows_bounded_process.ps1')
Pin (Join-Path $PSScriptRoot 'establish_prior.ps1') '0b2c49b3183b34c1bd95f70a2c99f65318dca4140221a2153402ab7fcd6a023b' 18451
Pin (Join-Path $PSScriptRoot 'legacy_base_chain.ps1') '9c93d50f204a155e5ed6ee0fa18be6dd48a79937a4713035d5c3b71059598174' 13121
$legacyPins=Join-Path $PSScriptRoot 'legacy-pins.json'
Need ((Hash $legacyPins) -ceq '8416684be47e8a3c97cfbb86a5b03957854226d064cb57e952b8993ba32df108') 'Old asset pins'
$setup=Join-Path $InputRoot 'maintenance/TRENVOQ-1.6.0.0-Windows-Maintenance.exe'
Pin $setup '7026fa0209f8a258a75ee2cf46878e5a9c982a8c869cfd765d642175aa522d19' 38382660
Pin ($setup+'.sha256') 'dbac0cb8691cbd20392cd1233abeb5115220da5dd6568dfad8e6d8e15121fd6f' 107
$local=[Environment]::GetFolderPath('LocalApplicationData')
$dest=Join-Path $local 'Programs/AuroraFox';$alternate=Join-Path $local 'Programs/TRENVOQ AI'
$profile=Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Godot/app_userdata/AuroraFox'
$managed=Join-Path $local 'TRENVOQ.ManagedUpdate'
$reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
foreach($p in @($dest,$alternate,$profile,$managed,$reg)){Need (-not(Test-Path -LiteralPath $p)) 'Clean disposable predecessor required'}
function Journal([string]$root){$id=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($root.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant();Join-Path (Split-Path -Parent $root) ('.tq-upd-'+$id)}
function Snapshot([string]$root){$out=@{};foreach($f in @(Get-ChildItem -LiteralPath $root -File -Recurse -Force)){Need (-not($f.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Journal reparse entry';$out[$f.FullName]=(Hash $f.FullName)};return $out}
function AssertSnapshot([string]$root,[hashtable]$old){$now=Snapshot $root;Need ($now.Count -eq $old.Count) 'Journal file count changed';foreach($p in $old.Keys){Need ($now.ContainsKey($p) -and $now[$p] -ceq $old[$p]) 'Journal bytes changed'}}
$inst=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS')
$oldJournal=$null;$oldProof=@{};$oldApp=$null
$base1515=Join-Path $InputRoot 'direct/TRENVOQ-1.5.1.5-Windows-Full-Setup.exe'
$prior=Join-Path $PSScriptRoot 'establish_prior.ps1'
if($Mode -eq 'Alternate'){
 $o11=Join-Path $InputRoot 'offer1511';$o15=Join-Path $InputRoot 'offer1515'
 & $prior -Mode Rollback -BaseVersion '1.5.1.0' -LegacyInputDir (Join-Path $InputRoot 'legacy') -LegacyPinsPath $legacyPins -LegacyPinsSha '8416684be47e8a3c97cfbb86a5b03957854226d064cb57e952b8993ba32df108' -PriorManifest (Join-Path $o15 'update.json') -PriorSignature (Join-Path $o15 'update.sig') -OfferDir $o11 -ManifestSha '98d24b59273df96ffdd41b7001a283a32257eef4646a35224f5bc7f1080031ba' -ManifestBytes 2359 -SignatureSha '191116b530b29013d93dd21a6ce53e9e448665b4bce63d514a7e29113a8964b6' -OverlaySha '1a4b60c1f7be7c763c8901185eee32989f699417097e8a968543aa30dea0e4bd' -OverlayBytes 47456594 -TargetSha '8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99' -TargetBytes 107720480
 $oldApp=Join-Path $dest 'AuroraFox.exe';$oldJournal=Journal $dest
 Pin $oldApp '8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185' 107715992
 Pin (Join-Path $oldJournal 'signed-input.bin') '1a9ba6e536614e0578c5798e7b2d7bb5caa90253e5730cdfe484e1acba713b4d' 2879
 Pin (Join-Path $oldJournal 'failed.exe') '8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99' 107720480
 $prepared=Join-Path $oldJournal 'prepared.json';$restored=Join-Path $oldJournal 'restored.json'
 Need ((Hash $prepared) -ceq (Hash $restored) -and -not(Test-Path -LiteralPath (Join-Path $oldJournal 'committed.json')) -and -not(Test-Path -LiteralPath (Join-Path $oldJournal 'previous.exe')) -and @(Get-ChildItem -LiteralPath $oldJournal -Directory -Filter 'generation-*').Count -eq 0) 'Actual terminal rollback journal not exact'
 $claim=Get-Content -Raw -LiteralPath $restored|ConvertFrom-Json
 Need ($claim.base -ceq '1.5.1.0' -and $claim.target -ceq '1.5.1.1' -and $claim.manifest -ceq '98d24b59273df96ffdd41b7001a283a32257eef4646a35224f5bc7f1080031ba' -and $claim.live -ieq $oldApp -and $claim.nonce -cmatch '^[0-9a-f]{64}$' -and -not(Test-Path -LiteralPath $claim.stage)) 'Actual rollback claim mismatch'
 $oldProof=Snapshot $oldJournal
 $chatBeforeRecovery=Hash (Join-Path $profile 'aurorafox_chats.json')
 Pin $base1515 '981e6dba6e23cc0ec61e69c48477b770d45e17ad445e1e7d5fb8c85fefe4e852' 2755491591
 Need ((Invoke-AuroraBoundedProcess -FilePath $base1515 -ArgumentList $inst -Phase genuine-1515-recovery -TimeoutSeconds 1200) -eq 0) 'Genuine full recovery failed'
 Need ((Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\') -ieq $alternate -and (Hash (Join-Path $profile 'aurorafox_chats.json')) -ceq $chatBeforeRecovery) 'Recovery registration/profile mismatch'
 AssertSnapshot $oldJournal $oldProof
 Pin $oldApp '8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185' 107715992
 $dest=$alternate
}elseif($Mode -eq 'CommittedBlocked'){
 $o15=Join-Path $InputRoot 'offer1515'
 & $prior -Mode Commit -BaseVersion '1.5.1.4' -SetupPath (Join-Path $InputRoot 'direct/TRENVOQ-1.5.1.4-Windows-Full-Setup.exe') -SetupSha 'd0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47' -SetupBytes 2755425673 -OfferDir $o15 -ManifestSha '75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377' -ManifestBytes 12033 -SignatureSha 'bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e' -OverlaySha '7aceb7096693640cb47fde1a8d26790775437dcb93eca2344c2e2f3093ae0e78' -OverlayBytes 47659950 -TargetSha '1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8' -TargetBytes 107845744
 $oldJournal=Journal $dest
 $prepared=Join-Path $oldJournal 'prepared.json';$committed=Join-Path $oldJournal 'committed.json'
 Need ((Hash $prepared) -ceq (Hash $committed) -and -not(Test-Path -LiteralPath (Join-Path $oldJournal 'restored.json'))) 'Actual prior committed receipt mismatch'
 Pin (Join-Path $oldJournal 'previous.exe') '5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a' 107835512
 $body=[IO.File]::ReadAllBytes((Join-Path $o15 'update.json'));$sig=[IO.File]::ReadAllBytes((Join-Path $o15 'update.sig'))
 [byte[]]$envelope=[BitConverter]::GetBytes([uint32]$body.Length)+[BitConverter]::GetBytes([uint32]$sig.Length)+$body+$sig
 Pin (Join-Path $oldJournal 'signed-input.bin') ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($envelope)).ToLowerInvariant()) $envelope.Length
 $claim=Get-Content -Raw -LiteralPath $committed|ConvertFrom-Json
 Need ($claim.base -ceq '1.5.1.4' -and $claim.target -ceq '1.5.1.5' -and $claim.manifest -ceq '75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377' -and $claim.live -ieq (Join-Path $dest 'AuroraFox.exe') -and $claim.nonce -cmatch '^[0-9a-f]{64}$') 'Actual committed claim mismatch'
 $oldProof=Snapshot $oldJournal
}else{
 Pin $base1515 '981e6dba6e23cc0ec61e69c48477b770d45e17ad445e1e7d5fb8c85fefe4e852' 2755491591
 Need ((Invoke-AuroraBoundedProcess -FilePath $base1515 -ArgumentList $inst -Phase genuine-1515-full -TimeoutSeconds 1200) -eq 0) 'Genuine predecessor failed'
}
$registration=Get-ItemProperty -LiteralPath $reg
Need ($registration.InstallLocation.TrimEnd('\') -ieq $dest) 'Genuine registered root mismatch'
$app=Join-Path $dest 'AuroraFox.exe';$model=Join-Path $dest 'core_runtime/engine/aurorafox-core.gguf';$engine=Join-Path $dest 'core_runtime/engine/llama-server.exe'
$baseSha='1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8'
Pin $app $baseSha 107845744
Need ((PE $app) -ceq '1.5.1.5' -and -not(Test-Path -LiteralPath $managed)) 'Actual predecessor identity mismatch'
Pin $model 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5' 1282439264
Pin $engine '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2' 10240
$unins=@(Get-ChildItem -LiteralPath $dest -File -Filter 'unins*.exe');Need ($unins.Count -eq 1) 'Genuine uninstaller missing';$uninsHash=Hash $unins[0].FullName
$chat=Join-Path $profile 'aurorafox_chats.json'
$update=Join-Path $profile 'aurora_update_settings.json';$voice=Join-Path $profile 'aurora_voice_settings.json'
if($Mode -in @('Default','Blocked')){
 Need (-not(Test-Path -LiteralPath $profile)) 'Unexpected baseline profile'
 [void][IO.Directory]::CreateDirectory($profile)
 $fixture=@{active_chat_id='q1600-synthetic';chats=@(@{id='q1600-synthetic';title='Synthetic qualification';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
 Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
 Set-Content -LiteralPath $update -Value '{"auto_check":false,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
 Set-Content -LiteralPath $voice -Value '{"enabled":false,"auto_speak":false,"startup_greeting":false,"mic_mode":"off"}' -Encoding utf8NoBOM
}
$saved=Get-Content -Raw -LiteralPath $chat|ConvertFrom-Json
Need (@($saved.chats|Where-Object {$_.id -ceq 'q1600-synthetic' -and $_.title -ceq 'Synthetic qualification'}).Count -eq 1) 'Exact synthetic profile sentinel missing'
$settings=Get-Content -Raw -LiteralPath $update|ConvertFrom-Json
Need ($settings.auto_check -eq $false -and $settings.auto_download -eq $false -and $settings.auto_apply -eq $false) 'Update settings not isolated'
$voiceState=Get-Content -Raw -LiteralPath $voice|ConvertFrom-Json
Need ($voiceState.enabled -eq $false -and $voiceState.auto_speak -eq $false -and $voiceState.mic_mode -ceq 'off') 'Voice settings not isolated'
$profileHashes=@{};foreach($p in @($chat,$update,$voice)){$profileHashes[$p]=Hash $p}
$journal=Journal $dest
$backup=Join-Path $local 'TRENVOQ-1.5.1.5-before-1.6.0.0.exe'
Need (-not(Test-Path -LiteralPath $backup)) 'Unexpected existing target backup'
if($Mode -eq 'Blocked'){
 Need (-not(Test-Path -LiteralPath $journal)) 'Expected clean actual base before injected negative test'
 [void][IO.Directory]::CreateDirectory($journal)
 Set-Content -LiteralPath (Join-Path $journal 'synthetic-evidence.txt') -Value 'Deliberate unresolved-journal negative test only' -Encoding utf8NoBOM
 $oldJournal=$journal;$oldProof=Snapshot $journal
}elseif($Mode -ne 'CommittedBlocked'){Need (-not(Test-Path -LiteralPath $journal)) 'No component journal allowed on maintenance candidate root'}
$rc=Invoke-AuroraBoundedProcess -FilePath $setup -ArgumentList $inst -Phase ('maintenance-1600-'+$Mode) -TimeoutSeconds 600
if($Mode -in @('Blocked','CommittedBlocked')){
 Need ($rc -ne 0) 'Maintenance must reject actual blocked root'
 Pin $app $baseSha 107845744
 Need ((PE $app) -ceq '1.5.1.5' -and -not(Test-Path -LiteralPath $backup)) 'Rejected maintenance mutated base or backup'
}else{
 Need ($rc -eq 0) 'Maintenance installation failed'
 Pin $app 'b36ffb566ca84abdd8e47cdf019657debb8b94a0d00668c77d98a91dacdaa3a2' 107855664
 Need ((PE $app) -ceq '1.6.0.0') 'Exact installed PE version mismatch'
 Pin $backup $baseSha 107845744
 Need (-not(Test-Path -LiteralPath $journal)) 'Maintenance created component journal unexpectedly'
}
Pin $model 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5' 1282439264
Pin $engine '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2' 10240
$regAfter=Get-ItemProperty -LiteralPath $reg
Need ((Hash $unins[0].FullName) -ceq $uninsHash -and $regAfter.InstallLocation -ceq $registration.InstallLocation -and $regAfter.DisplayVersion -ceq $registration.DisplayVersion) 'Unrelated uninstaller/registration changed'
foreach($p in $profileHashes.Keys){Need ((Hash $p) -ceq $profileHashes[$p]) 'Maintenance touched synthetic data'}
if($oldJournal){AssertSnapshot $oldJournal $oldProof}
if($oldApp){Pin $oldApp '8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185' 107715992}
if($Mode -in @('Default','Alternate')){
 Need ((Invoke-AuroraBoundedProcess -FilePath $app -ArgumentList @('--headless','--quit-after','600') -Phase actual-maintenance-launch -TimeoutSeconds 120) -eq 0) 'Installed candidate headless launch failed'
 $saved=Get-Content -Raw -LiteralPath $chat|ConvertFrom-Json
 Need (@($saved.chats|Where-Object {$_.id -ceq 'q1600-synthetic' -and $_.title -ceq 'Synthetic qualification'}).Count -eq 1) 'Synthetic profile missing after launch'
}
$candidateInstalled=if($Mode -in @('Default','Alternate')){'true'}else{'false'}
Write-Host "MAINTENANCE_1600_QUALIFIED mode=$Mode actual_attempt=true candidate_installed=$candidateInstalled exact_model_engine_unchanged=true genuine_lineage=true native_headless_only=true actual_button=false visual_gui=false"
