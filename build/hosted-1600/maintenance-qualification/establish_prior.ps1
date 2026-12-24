# Private native handoff only; execute on disposable GitHub runner after exact pins and review.
[CmdletBinding(DefaultParameterSetName='Direct')]
param(
 [Parameter(Mandatory)][ValidateSet('Commit','Rollback')][string]$Mode,
 [Parameter(Mandatory)][ValidateSet('1.5.1.0','1.5.1.1','1.5.1.2','1.5.1.3','1.5.1.4','1.5.1.5')][string]$BaseVersion,
 [Parameter(Mandatory,ParameterSetName='Direct')][string]$SetupPath,
 [Parameter(Mandatory,ParameterSetName='Direct')][ValidatePattern('^[0-9a-f]{64}$')][string]$SetupSha,
 [Parameter(Mandatory,ParameterSetName='Direct')][ValidateRange(1,4294967296)][long]$SetupBytes,
 [Parameter(Mandatory,ParameterSetName='Legacy')][string]$LegacyInputDir,
 [Parameter(Mandatory,ParameterSetName='Legacy')][string]$LegacyPinsPath,
 [Parameter(Mandatory,ParameterSetName='Legacy')][ValidatePattern('^[0-9a-f]{64}$')][string]$LegacyPinsSha,
 [Parameter(Mandatory,ParameterSetName='Legacy')][string]$PriorManifest,
 [Parameter(Mandatory,ParameterSetName='Legacy')][string]$PriorSignature,
 [Parameter(Mandatory)][string]$OfferDir,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ManifestSha,
 [Parameter(Mandatory)][ValidateRange(1,8388608)][long]$ManifestBytes,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$SignatureSha,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$OverlaySha,
 [Parameter(Mandatory)][ValidateRange(1,67108864)][long]$OverlayBytes,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$TargetSha,
 [Parameter(Mandatory)][ValidateRange(1,209715200)][long]$TargetBytes
)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function ExactPEVersion([string]$p){$v=[Diagnostics.FileVersionInfo]::GetVersionInfo($p);return ('{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart)}
function Pin([string]$p,[string]$sha,[long]$bytes){$f=Get-Item -LiteralPath $p;Need ((-not $f.PSIsContainer) -and -not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $f.Length -eq $bytes -and (Hash $p) -ceq $sha) ('Exact input mismatch: '+$f.Name)}
Need ($IsWindows -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI') 'Disposable hosted Windows runner only'
Need ($env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-maintenance-qualification') 'Exact qualification branch only'
$repo=(Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
$runtimePins=@{
 'tests/windows_bounded_process.ps1'='59f89ef97ccef8c45c58ff90e841fe0b8f2f78a0093b5c9c0334967399c3e59a'
 'update/windows_component_apply_job.ps1'='3a107607033143d0fa967f3054338adfb08e23d07b311c606ec772709c8187dd'
 'update/windows_component_inventory.ps1'='8afe25a2c49c3e066310016e70e83b06ee9ee8fbdcfa1ecfec5e9ecaa05120b6'
 'update/windows_component_stage.ps1'='d395db1c687456245c73bfe2236c0049dd73675fe6b3b884b7bc2496b5b9b0dd'
 'update/windows_component_replace.ps1'='26171a4747f86e6791e096a2726eafb8283e103521a2577ac750231c9c307b58'
 'update/release_public.pub'='32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36'
}
foreach($entry in $runtimePins.GetEnumerator()){Need ((Hash (Join-Path $repo $entry.Key)) -ceq $entry.Value) ('Runtime helper source changed: '+$entry.Key)}
. (Join-Path $repo 'tests/windows_bounded_process.ps1')
$runner=(Resolve-Path $env:RUNNER_TEMP).Path.TrimEnd('\')
$inputs=if($PSCmdlet.ParameterSetName -ceq 'Direct'){@($SetupPath,$OfferDir)}else{@($LegacyInputDir,$OfferDir,$PriorManifest,$PriorSignature)}
foreach($p in $inputs){Need ((Resolve-Path -LiteralPath $p).Path.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase)) 'All acquired inputs must be runner-owned temporary paths'}
$bases=@{
 '1.5.1.0'=@(107715992L,'8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185')
 '1.5.1.1'=@(107720480L,'8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99')
 '1.5.1.2'=@(107724088L,'afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254')
 '1.5.1.3'=@(107738080L,'a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0')
 '1.5.1.4'=@(107835512L,'5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a')
 '1.5.1.5'=@(107845744L,'1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8')
}
$baseBytes=$bases[$BaseVersion][0];$baseSha=$bases[$BaseVersion][1]
if($Mode -ceq 'Rollback' -and $BaseVersion -ceq '1.5.1.0' -and $PSCmdlet.ParameterSetName -ceq 'Legacy'){
 $source='fd3d872496a5f4ca8d0e8ffd7e3f03e6e8622315';$targetVersion='1.5.1.1';$recipeCount=1
 Need ($ManifestSha -ceq '98d24b59273df96ffdd41b7001a283a32257eef4646a35224f5bc7f1080031ba' -and $ManifestBytes -eq 2359 -and $SignatureSha -ceq '191116b530b29013d93dd21a6ce53e9e448665b4bce63d514a7e29113a8964b6' -and $OverlaySha -ceq '1a4b60c1f7be7c763c8901185eee32989f699417097e8a968543aa30dea0e4bd' -and $OverlayBytes -eq 47456594 -and $TargetSha -ceq '8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99' -and $TargetBytes -eq 107720480) 'Exact signed 1511 rollback inputs required'
}elseif($Mode -ceq 'Commit' -and $BaseVersion -ceq '1.5.1.4' -and $PSCmdlet.ParameterSetName -ceq 'Direct'){
 $source='a4b180325ca82b3d4d18bcf3dd6344ebd750c913';$targetVersion='1.5.1.5';$recipeCount=5
 Need ($ManifestSha -ceq '75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377' -and $ManifestBytes -eq 12033 -and $SignatureSha -ceq 'bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e' -and $OverlaySha -ceq '7aceb7096693640cb47fde1a8d26790775437dcb93eca2344c2e2f3093ae0e78' -and $OverlayBytes -eq 47659950 -and $TargetSha -ceq '1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8' -and $TargetBytes -eq 107845744) 'Exact signed 1515 commit inputs required'
}else{throw 'Only genuine 1510 rollback or 1514 commit predecessor modes allowed'}
$manifest=Join-Path $OfferDir 'update.json';$sig=Join-Path $OfferDir 'update.sig';$package=Join-Path $OfferDir 'TRENVOQ-AI-Windows-components.zip'
$knownSetups=@{
 '1.5.1.3'=@(2755305091L,'6f7c5233ff413278135ad4b97b8d53ad70ada794d5a75d9a8a91e45b33af0b1b')
 '1.5.1.4'=@(2755425673L,'d0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47')
 '1.5.1.5'=@(2755491591L,'981e6dba6e23cc0ec61e69c48477b770d45e17ad445e1e7d5fb8c85fefe4e852')
}
if($PSCmdlet.ParameterSetName -ceq 'Direct'){
 Need ($knownSetups.ContainsKey($BaseVersion) -and $SetupBytes -eq $knownSetups[$BaseVersion][0] -and $SetupSha -ceq $knownSetups[$BaseVersion][1]) 'Prior full verified setup pin mismatch (1510-1512 require genuine maintenance chain)'
 Pin $SetupPath $SetupSha $SetupBytes
}else{Need ($BaseVersion -cin @('1.5.1.0','1.5.1.1','1.5.1.2')) 'Legacy chain is only for 1510-1512'}
Pin $manifest $ManifestSha $ManifestBytes;Pin $sig $SignatureSha 512;Pin $package $OverlaySha $OverlayBytes;Pin ($package+'.chunk-000') $OverlaySha $OverlayBytes
$body=[IO.File]::ReadAllBytes($manifest);$signature=[IO.File]::ReadAllBytes($sig)
$offer=Get-Content -Raw -LiteralPath $manifest|ConvertFrom-Json
$variants=@($offer.windows_components)
if($null -ne $offer.windows_component_variants){$variants+=@($offer.windows_component_variants)}
Need ($offer.version -ceq $targetVersion -and $offer.channel -ceq 'stable' -and $variants.Count -eq $recipeCount -and (@($variants|ForEach-Object {$_.descriptor.base_version}|Sort-Object -Unique).Count -eq $recipeCount)) 'Exact signed descriptors required'
$sel=@($variants|Where-Object {$_.descriptor.base_version -ceq $BaseVersion})
Need ($sel.Count -eq 1) 'No exact base recipe'
$d=$sel[0].descriptor;$asset=$sel[0].asset
Need ($d.target_commit -ceq $source -and $d.target_version -ceq $targetVersion -and $d.schema -ceq 'trenvoq.windows.components.v1') 'Target descriptor identity'
$old=@($sel[0].base_files|Where-Object path -CEQ 'AuroraFox.exe');$next=@($d.files|Where-Object path -CEQ 'AuroraFox.exe')
Need ($old.Count -eq 1 -and $next.Count -eq 1 -and $old[0].sha256 -ceq $baseSha -and $old[0].size -eq $baseBytes -and $next[0].sha256 -ceq $TargetSha -and $next[0].size -eq $TargetBytes -and $asset.sha256 -ceq $OverlaySha -and $asset.size -eq $OverlayBytes) 'Exact recipe pins wrong'
# Authenticate before the installer is launched; repeat using installed key afterwards.
$openssl=(Get-Command openssl.exe -ErrorAction Stop).Source
& $openssl dgst -sha256 -verify (Join-Path $repo 'update/release_public.pub') -signature $sig $manifest
Need ($LASTEXITCODE -eq 0) 'Prior to install: invalid release signature'
$local=[Environment]::GetFolderPath('LocalApplicationData');$roaming=[Environment]::GetFolderPath('ApplicationData')
Need ($local -ieq $env:LOCALAPPDATA -and $roaming -ieq $env:APPDATA) 'Real known folders required'
$install=Join-Path $local 'Programs/AuroraFox';$alt=Join-Path $local 'Programs/TRENVOQ AI';$profile=Join-Path $roaming 'Godot/app_userdata/AuroraFox'
$managed=Join-Path $local 'TRENVOQ.ManagedUpdate'
$reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
foreach($p in @($install,$alt,$profile,$managed,$reg)){Need (-not(Test-Path -LiteralPath $p)) 'Clean disposable install/profile required'}
$job=Join-Path $runner ('tq1600-'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($job)
if($PSCmdlet.ParameterSetName -ceq 'Direct'){
 $rc=Invoke-AuroraBoundedProcess -FilePath $SetupPath -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS') -Phase ('install-exact-'+$BaseVersion) -TimeoutSeconds 1200
 Need ($rc -eq 0) 'Exact predecessor setup failed'
}else{
 $chain=Join-Path $PSScriptRoot 'legacy_base_chain.ps1'
 Need ((Hash $chain) -ceq '9c93d50f204a155e5ed6ee0fa18be6dd48a79937a4713035d5c3b71059598174') 'Legacy chain source pin mismatch'
 . $chain
 $chainRoot=Install-Tq1600LegacyBase -BaseVersion $BaseVersion -InputDir $LegacyInputDir -PinsPath $LegacyPinsPath -PinsSha $LegacyPinsSha -VerifiedPriorManifest $PriorManifest -VerifiedPriorSignature $PriorSignature -PublicKey (Join-Path $repo 'update/release_public.pub')
 Need ($chainRoot -is [string] -and $chainRoot -ieq $install) 'Legacy chain did not return exact genuine root'
}
# Installer must have genuinely created registry and matching mapped root; no Move-Item or registration edits.
$registered=(Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\')
Need ($registered -ieq $install.TrimEnd('\') -or $registered -ieq $alt.TrimEnd('\')) 'Installer-created registration outside expected roots'
$install=$registered;$app=Join-Path $install 'AuroraFox.exe';$model=Join-Path $install 'core_runtime/engine/aurorafox-core.gguf';$engine=Join-Path $install 'core_runtime/engine/llama-server.exe'
Pin $app $baseSha $baseBytes
Need ((ExactPEVersion $app) -ceq $BaseVersion) 'Installed predecessor version mismatch'
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5';$engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
$unins=@(Get-ChildItem -LiteralPath $install -File -Filter 'unins*.exe');Need ($unins.Count -eq 1) 'Expected exact uninstall executable';$uninstaller=$unins[0].FullName;$uninstallSha=Hash $uninstaller
$key=Join-Path $install 'update/release_public.pub';Need ((Hash $key) -cin @('32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36','84808e1a36c162a1bdd562e7fa666b3bd8ef372dda4187a39684f67677908fa5')) 'Unexpected installed public key';$keyHash=Hash $key
& $openssl dgst -sha256 -verify $key -signature $sig $manifest
Need ($LASTEXITCODE -eq 0) 'Installed public key rejects actual signed offer'
$chat=Join-Path $profile 'aurorafox_chats.json'
if($PSCmdlet.ParameterSetName -ceq 'Direct'){
[void][IO.Directory]::CreateDirectory($profile)
$chat=Join-Path $profile 'aurorafox_chats.json'
$fixture=@{active_chat_id='q1600-synthetic';chats=@(@{id='q1600-synthetic';title='Synthetic qualification';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
Set-Content -LiteralPath (Join-Path $profile 'aurora_update_settings.json') -Value '{"auto_check":false,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
Set-Content -LiteralPath (Join-Path $profile 'aurora_voice_settings.json') -Value '{"enabled":false,"auto_speak":false,"startup_greeting":false,"mic_mode":"off"}' -Encoding utf8NoBOM
}else{
 $saved=Get-Content -Raw -LiteralPath $chat|ConvertFrom-Json
 Need (@($saved.chats|Where-Object{$_.id -ceq 'q1600-synthetic' -and $_.title -ceq 'Synthetic qualification'}).Count -eq 1) 'Authentic legacy chain sentinel missing'
}

Copy-Item -LiteralPath $package -Destination (Join-Path $job 'overlay.zip')
$nonce=([Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N'))
[byte[]]$envelope=[BitConverter]::GetBytes([uint32]$body.Length)+[BitConverter]::GetBytes([uint32]$signature.Length)+$body+$signature
[IO.File]::WriteAllBytes((Join-Path $job 'signed-input.bin'),$envelope)
$spec=@{manifest_sha256=$ManifestSha;old_sha256=$baseSha;new_sha256=$TargetSha;nonce=$nonce;old_bytes=$baseBytes;new_bytes=$TargetBytes;base_version=$BaseVersion;target_version=$targetVersion}
$request=@{job_nonce=$nonce;package_sha256=$OverlaySha;package_bytes=$OverlayBytes;spec=$spec}
[IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 4 -InputObject $request))
foreach($name in @('windows_component_apply_job.ps1','windows_component_inventory.ps1','windows_component_stage.ps1','windows_component_replace.ps1')){Copy-Item -LiteralPath (Join-Path $repo ('update/'+$name)) -Destination $job}
$helper=Join-Path $job 'windows_component_apply_job.ps1';$text=[IO.File]::ReadAllText($helper)
function ReplaceOne([string]$s,[string]$old,[string]$new){Need ([regex]::Matches($s,[regex]::Escape($old)).Count -eq 1) 'Expected exactly one helper fixture anchor';return $s.Replace($old,$new)}
# Copy-only launch flag seam, no trust/readiness code changed in Commit.
$text=ReplaceOne $text '$childArgs = @(''--'',''--trenvoq-component-ready'',' '$childArgs = @(''--headless'',''--'',''--trenvoq-component-ready'','
$text=ReplaceOne $text 'Start-Process -FilePath $restored.executable -WorkingDirectory $install' 'Start-Process -FilePath $restored.executable -WorkingDirectory $install -ArgumentList @(''--headless'')'
if($Mode -ceq 'Rollback'){$text=ReplaceOne $text 'Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList $childArgs' 'Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList @(''--headless'')'}
$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$errors);Need ($errors.Count -eq 0) 'Fixture helper syntax'
[IO.File]::WriteAllText($helper,$text,[Text.UTF8Encoding]::new($false))
function WaitLeaf([string]$p,[int]$ms,$proc){$w=[Diagnostics.Stopwatch]::StartNew();while($w.ElapsedMilliseconds -lt $ms -and -not $proc.HasExited){if(Test-Path -LiteralPath $p -PathType Leaf){return $true};Start-Sleep -Milliseconds 100};return $false}
$oldProc=$null;$helperProc=$null;$live=$null
try{
 $oldProc=Start-Process -FilePath $app -WorkingDirectory $install -ArgumentList @('--headless') -PassThru;$null=$oldProc.Handle;$oldStart=$oldProc.StartTime
 $native=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
 $args=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$helper+'"'),'-InstallRoot',('"'+$install+'"'),'-ParentPid',[string]$oldProc.Id,'-JobNonce',$nonce)
 $modulePath=$env:PSModulePath
 try{$env:PSModulePath=Join-Path (Split-Path -Parent $native) 'Modules';$helperProc=Start-Process -FilePath $native -ArgumentList $args -PassThru -RedirectStandardOutput (Join-Path $job 'helper.stdout') -RedirectStandardError (Join-Path $job 'helper.stderr')}finally{$env:PSModulePath=$modulePath}
 $null=$helperProc.Handle
 Need ((WaitLeaf (Join-Path $job 'ready-to-quit.json') 60000 $helperProc) -and -not $oldProc.HasExited -and (Hash $app) -ceq $baseSha) 'No verified staged update before stopping owned previous process'
 Need ($oldProc.MainModule.FileName -ieq $app) 'Owned previous process path changed'
 $oldProc.Kill();Need ($oldProc.WaitForExit(10000)) 'Previous process did not exit'
 Need ($helperProc.WaitForExit(145000)) 'Handoff timeout'
 $status=Get-Content -LiteralPath (Join-Path $job 'status.json') -Raw|ConvertFrom-Json
 Need ($status.nonce -ceq $nonce) 'Wrong activation nonce'
 if($Mode -ceq 'Commit'){
  Need ($helperProc.ExitCode -eq 0 -and $status.state -ceq 'updated') 'Expected actual candidate acceptance'
  $candidateProc=[Diagnostics.Process]::GetProcessById([int]$status.process_id)
  if(-not $candidateProc.HasExited -and $candidateProc.MainModule.FileName -ieq $app -and $candidateProc.StartTime -ge $oldStart){$live=$candidateProc}else{$candidateProc.Dispose();throw 'Candidate readiness process mismatch'}
  Pin $app $TargetSha $TargetBytes
  Need ((ExactPEVersion $app) -ceq $targetVersion) 'Candidate mapped version mismatch'
 } else {
  Need ($helperProc.ExitCode -ne 0 -and $status.state -ceq 'failed') 'Expected deliberate no-receipt rollback'
  Pin $app $baseSha $baseBytes
  $found=@(Get-Process -Name AuroraFox -ErrorAction SilentlyContinue|Where-Object{try{$_.MainModule.FileName -ieq $app -and $_.StartTime -ge $oldStart}catch{$false}})
  Need ($found.Count -eq 1) 'Exact restored image not relaunched';$live=$found[0]
 }
 Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
 Need ((Hash $uninstaller) -ceq $uninstallSha -and (Hash $key) -ceq $keyHash -and (Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\') -ieq $install) 'Unrelated install identity changed'
 $saved=Get-Content -Raw -LiteralPath $chat|ConvertFrom-Json
 Need (@($saved.chats|Where-Object{$_.id -ceq 'q1600-synthetic' -and $_.title -ceq 'Synthetic qualification'}).Count -eq 1) 'Synthetic chat lost'
 Write-Host "MAINTENANCE_PRIOR_SIGNED_HEADLESS_HANDOFF_OK base=$BaseVersion target=$targetVersion mode=$Mode exact_model_unchanged=true clean_predecessor=true actual_button=false production_feed=false"
}finally{
 foreach($p in @($live,$helperProc,$oldProc)){if($p){try{if(-not $p.HasExited){$p.Kill();$null=$p.WaitForExit(5000)}}catch{};$p.Dispose()}}
}
