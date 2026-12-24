# Genuine committed predecessor: exact installed 1513/1514 -> signed 1515 -> signed 1600.
# Private native headless handoff only. Never creates/edits a registry claim or journal receipt.
[CmdletBinding()]
param(
 [Parameter(Mandatory)][ValidateSet('1.5.1.3','1.5.1.4')][string]$BaseVersion,
 [Parameter(Mandatory)][ValidateSet('Commit','Rollback')][string]$Mode,
 [Parameter(Mandatory)][string]$InputRoot
)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Pin([string]$p,[long]$bytes,[string]$sha){$f=Get-Item -LiteralPath $p;Need ((-not $f.PSIsContainer) -and -not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $f.Length -eq $bytes -and (Hash $p) -ceq $sha) ('Exact input/file pin: '+$f.Name)}
function PE([string]$p){$v=[Diagnostics.FileVersionInfo]::GetVersionInfo($p);return ('{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart)}
function ReplaceOne([string]$s,[string]$old,[string]$new){Need ([regex]::Matches($s,[regex]::Escape($old)).Count -eq 1) 'Expected exactly one helper fixture anchor';return $s.Replace($old,$new)}
function WaitLeaf([string]$p,[int]$ms,$proc){$w=[Diagnostics.Stopwatch]::StartNew();while($w.ElapsedMilliseconds -lt $ms -and -not $proc.HasExited){if(Test-Path -LiteralPath $p -PathType Leaf){return $true};Start-Sleep -Milliseconds 100};return $false}
Need ($IsWindows -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-committed-qualification') 'Exact disposable Windows branch only'
Need (-not $env:GH_TOKEN -and -not $env:UPDATE_KEY_B64) 'No credential in installer step'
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
$runner=(Resolve-Path $env:RUNNER_TEMP).Path.TrimEnd('\');$inputRoot=(Resolve-Path $InputRoot).Path
Need ($inputRoot.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase)) 'Runner owned input path only'
$basePins=@{
 '1.5.1.3'=@(107738080L,'a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0',2755305091L,'6f7c5233ff413278135ad4b97b8d53ad70ada794d5a75d9a8a91e45b33af0b1b')
 '1.5.1.4'=@(107835512L,'5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a',2755425673L,'d0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47')
}
$baseBytes=$basePins[$BaseVersion][0];$baseSha=$basePins[$BaseVersion][1]
$sha1515='1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8';$bytes1515=107845744L
$sha1600='b36ffb566ca84abdd8e47cdf019657debb8b94a0d00668c77d98a91dacdaa3a2';$bytes1600=107855664L
$setup=Join-Path $inputRoot ('input/TRENVOQ-'+$BaseVersion+'-Windows-Full-Setup.exe')
Pin $setup $basePins[$BaseVersion][2] $basePins[$BaseVersion][3]
$pub=Join-Path $repo 'update/release_public.pub';$openssl=(Get-Command openssl.exe -ErrorAction Stop).Source
function Read-Offer([string]$dir,[string]$from,[string]$to,[string]$source,[long]$oldBytes,[string]$oldSha,[long]$newBytes,[string]$newSha,[long]$manifestBytes,[string]$manifestSha,[string]$sigSha,[long]$overlayBytes,[string]$overlaySha){
 $manifest=Join-Path $dir 'update.json';$sig=Join-Path $dir 'update.sig';$package=Join-Path $dir 'TRENVOQ-AI-Windows-components.zip'
 Pin $manifest $manifestBytes $manifestSha;Pin $sig 512 $sigSha;Pin $package $overlayBytes $overlaySha;Pin ($package+'.chunk-000') $overlayBytes $overlaySha
 & $openssl dgst -sha256 -verify $pub -signature $sig $manifest | Out-Host
 Need ($LASTEXITCODE -eq 0) 'Exact RSA verified offer required before installer launch'
 $body=[IO.File]::ReadAllBytes($manifest);$signature=[IO.File]::ReadAllBytes($sig)
 $o=Get-Content -Raw -LiteralPath $manifest|ConvertFrom-Json
 $variants=@($o.windows_components)+@($o.windows_component_variants)
 $want=if($to -ceq '1.5.1.5'){5}else{6}
 Need ($o.version -ceq $to -and $o.channel -ceq 'stable' -and $variants.Count -eq $want -and @($variants|ForEach-Object{$_.descriptor.base_version}|Sort-Object -Unique).Count -eq $want) 'Exact offer variant envelope'
 $selected=@($variants|Where-Object {$_.descriptor.base_version -ceq $from})
 Need ($selected.Count -eq 1) 'Exact base variant required'
 $d=$selected[0].descriptor;$asset=$selected[0].asset
 Need ($d.schema -ceq 'trenvoq.windows.components.v1' -and $d.target_version -ceq $to -and $d.target_commit -ceq $source -and $d.overlay.sha256 -ceq $overlaySha -and $d.overlay.size -eq $overlayBytes -and $asset.sha256 -ceq $overlaySha -and $asset.size -eq $overlayBytes -and @($asset.parts).Count -eq 1 -and $asset.parts[0].sha256 -ceq $overlaySha -and $asset.parts[0].size -eq $overlayBytes) 'Exact target/transport descriptor'
 $old=@($selected[0].base_files|Where-Object path -CEQ 'AuroraFox.exe');$next=@($d.files|Where-Object path -CEQ 'AuroraFox.exe')
 Need ($old.Count -eq 1 -and $next.Count -eq 1 -and $old[0].sha256 -ceq $oldSha -and $old[0].size -eq $oldBytes -and $next[0].sha256 -ceq $newSha -and $next[0].size -eq $newBytes) 'Exact predecessor and target EXE'
 $modelHash='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5';$engineHash='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
 foreach($entry in @([pscustomobject]@{rows=@($selected[0].base_files)},[pscustomobject]@{rows=@($d.files)})){
   $inv=@($entry.rows)
   Need ($inv.Count -eq 3) 'Three exact component files'
   $m=@($inv|Where-Object path -CEQ 'core_runtime/engine/aurorafox-core.gguf');$e=@($inv|Where-Object path -CEQ 'core_runtime/engine/llama-server.exe')
   Need ($m.Count -eq 1 -and $e.Count -eq 1 -and $m[0].sha256 -ceq $modelHash -and $m[0].size -eq 1282439264 -and $e[0].sha256 -ceq $engineHash -and $e[0].size -eq 10240) 'Model/engine identity differs'
 }
 return @{manifest=$manifest;sig=$sig;body=$body;signature=$signature;package=$package;manifest_sha256=$manifestSha;overlay_sha256=$overlaySha;overlay_bytes=$overlayBytes;from=$from;to=$to;old_bytes=$oldBytes;old_sha=$oldSha;new_bytes=$newBytes;new_sha=$newSha}
}
# Both authentic signed offers verified prior to installation.
$p1515=Read-Offer (Join-Path $inputRoot 'prior') $BaseVersion '1.5.1.5' 'a4b180325ca82b3d4d18bcf3dd6344ebd750c913' $baseBytes $baseSha $bytes1515 $sha1515 12033 '75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377' 'bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e' 47659950 '7aceb7096693640cb47fde1a8d26790775437dcb93eca2344c2e2f3093ae0e78'
$p1600=Read-Offer (Join-Path $inputRoot 'offer') '1.5.1.5' '1.6.0.0' '62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647' $bytes1515 $sha1515 $bytes1600 $sha1600 10599 'a0f705da786d10f62c82695b7236dc97355b61bbcf00a350035d97c6dda27250' 'f7398efe54810c60c0d51e8f890f89939d3ab8b5797faf1c782da79f99d43678' 47668385 '8627d7f72c2bfbe7503e27c939440d126724925c9ce4ffb474055f9282b14c56'
$local=[Environment]::GetFolderPath('LocalApplicationData');$roaming=[Environment]::GetFolderPath('ApplicationData')
Need ($local -ieq $env:LOCALAPPDATA -and $roaming -ieq $env:APPDATA) 'Real known folders'
$install=Join-Path $local 'Programs/AuroraFox';$alt=Join-Path $local 'Programs/TRENVOQ AI';$profile=Join-Path $roaming 'Godot/app_userdata/AuroraFox'
$managed=Join-Path $local 'TRENVOQ.ManagedUpdate';$reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
foreach($p in @($install,$alt,$profile,$managed,$reg)){Need (-not(Test-Path -LiteralPath $p)) 'Clean disposable install/profile required'}
$rc=Invoke-AuroraBoundedProcess -FilePath $setup -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS') -Phase ('install-exact-'+$BaseVersion) -TimeoutSeconds 1200
Need ($rc -eq 0) 'Actual predecessor setup failed'
$registered=(Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\')
Need ($registered -ieq $install.TrimEnd('\') -or $registered -ieq $alt.TrimEnd('\')) 'Installer-created registration outside expected roots'
$install=$registered;$app=Join-Path $install 'AuroraFox.exe';$model=Join-Path $install 'core_runtime/engine/aurorafox-core.gguf';$engine=Join-Path $install 'core_runtime/engine/llama-server.exe'
Pin $app $baseBytes $baseSha;Need ((PE $app) -ceq $BaseVersion) 'Predecessor PE incorrect'
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5';$engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
Pin $model 1282439264 $modelSha;Pin $engine 10240 $engineSha
$unins=@(Get-ChildItem -LiteralPath $install -File -Filter 'unins*.exe');Need ($unins.Count -eq 1) 'Expected exact uninstaller';$uninstaller=$unins[0].FullName;$uninstallSha=Hash $uninstaller
$key=Join-Path $install 'update/release_public.pub';$keyHash=Hash $key
Need ($keyHash -cin @('32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36','84808e1a36c162a1bdd562e7fa666b3bd8ef372dda4187a39684f67677908fa5')) 'Unexpected installed public key'
foreach($o in @($p1515,$p1600)){& $openssl dgst -sha256 -verify $key -signature $o.sig $o.manifest | Out-Host;Need ($LASTEXITCODE -eq 0) 'Installed public key verification'}
[void][IO.Directory]::CreateDirectory($profile)
$chat=Join-Path $profile 'aurorafox_chats.json'
$fixture=@{active_chat_id='q1600-committed-sentinel';chats=@(@{id='q1600-committed-sentinel';title='Committed qualification synthetic';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
Set-Content -LiteralPath (Join-Path $profile 'aurora_update_settings.json') -Value '{"auto_check":false,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
Set-Content -LiteralPath (Join-Path $profile 'aurora_voice_settings.json') -Value '{"enabled":false,"auto_speak":false,"startup_greeting":false,"mic_mode":"off"}' -Encoding utf8NoBOM
$id=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($install.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant()
$journal=Join-Path (Split-Path -Parent $install) ('.tq-upd-'+$id)
Need (-not(Test-Path -LiteralPath $journal)) 'First predecessor cannot be fabricated or preexisting'
function Preserve-Common{
 Pin $model 1282439264 $modelSha;Pin $engine 10240 $engineSha
 Need ((Hash $uninstaller) -ceq $uninstallSha -and (Hash $key) -ceq $keyHash -and (Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\') -ieq $install) 'Unrelated install identity changed'
 $s=Get-Content -Raw -LiteralPath $chat|ConvertFrom-Json
 Need (@($s.chats|Where-Object{$_.id -ceq 'q1600-committed-sentinel' -and $_.title -ceq 'Committed qualification synthetic'}).Count -eq 1) 'Synthetic chat lost'
 Need (-not(Test-Path -LiteralPath $managed)) 'Managed workspace must remain absent'
}
function Invoke-PrivateHandoff([hashtable]$o,[string]$mode,[AllowNull()][hashtable]$previous){
 Pin $app $o.old_bytes $o.old_sha;Need ((PE $app) -ceq $o.from) 'Exact previous installed image before transition'
 $job=Join-Path $runner ('tqcommitted-'+[Guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($job)
 Copy-Item -LiteralPath $o.package -Destination (Join-Path $job 'overlay.zip')
 $nonce=([Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N'))
 [byte[]]$envelope=[BitConverter]::GetBytes([uint32]$o.body.Length)+[BitConverter]::GetBytes([uint32]$o.signature.Length)+$o.body+$o.signature
 [IO.File]::WriteAllBytes((Join-Path $job 'signed-input.bin'),$envelope)
 $spec=@{manifest_sha256=$o.manifest_sha256;old_sha256=$o.old_sha;new_sha256=$o.new_sha;nonce=$nonce;old_bytes=$o.old_bytes;new_bytes=$o.new_bytes;base_version=$o.from;target_version=$o.to}
 $request=@{job_nonce=$nonce;package_sha256=$o.overlay_sha256;package_bytes=$o.overlay_bytes;spec=$spec}
 if($null -ne $previous){$request['previous']=$previous}
 [IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 4 -InputObject $request))
 foreach($name in @('windows_component_apply_job.ps1','windows_component_inventory.ps1','windows_component_stage.ps1','windows_component_replace.ps1')){Copy-Item -LiteralPath (Join-Path $repo ('update/'+$name)) -Destination $job}
 $helper=Join-Path $job 'windows_component_apply_job.ps1';$text=[IO.File]::ReadAllText($helper)
 $text=ReplaceOne $text '$childArgs = @(''--'',''--trenvoq-component-ready'',' '$childArgs = @(''--headless'',''--'',''--trenvoq-component-ready'','
 $text=ReplaceOne $text 'Start-Process -FilePath $restored.executable -WorkingDirectory $install' 'Start-Process -FilePath $restored.executable -WorkingDirectory $install -ArgumentList @(''--headless'')'
 if($mode -ceq 'Rollback'){$text=ReplaceOne $text 'Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList $childArgs' 'Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList @(''--headless'')'}
 $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$errors);Need ($errors.Count -eq 0) 'Fixture helper syntax'
 [IO.File]::WriteAllText($helper,$text,[Text.UTF8Encoding]::new($false))
 $oldProc=$null;$helperProc=$null;$live=$null
 try{
  $oldProc=Start-Process -FilePath $app -WorkingDirectory $install -ArgumentList @('--headless') -PassThru;$null=$oldProc.Handle;$oldStart=$oldProc.StartTime
  $native=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
  $args=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$helper+'"'),'-InstallRoot',('"'+$install+'"'),'-ParentPid',[string]$oldProc.Id,'-JobNonce',$nonce)
  $modulePath=$env:PSModulePath
  try{$env:PSModulePath=Join-Path (Split-Path -Parent $native) 'Modules';$helperProc=Start-Process -FilePath $native -ArgumentList $args -PassThru -RedirectStandardOutput (Join-Path $job 'helper.stdout') -RedirectStandardError (Join-Path $job 'helper.stderr')}finally{$env:PSModulePath=$modulePath}
  $null=$helperProc.Handle
  Need ((WaitLeaf (Join-Path $job 'ready-to-quit.json') 60000 $helperProc) -and -not $oldProc.HasExited -and (Hash $app) -ceq $o.old_sha) 'No verified staged update before stopping owned previous process'
  Need ($oldProc.MainModule.FileName -ieq $app) 'Owned previous process path changed'
  $oldProc.Kill();Need ($oldProc.WaitForExit(10000)) 'Previous process did not exit'
  Need ($helperProc.WaitForExit(145000)) 'Handoff timeout'
  $status=Get-Content -LiteralPath (Join-Path $job 'status.json') -Raw|ConvertFrom-Json
  Need ($status.nonce -ceq $nonce) 'Wrong activation nonce'
  if($mode -ceq 'Commit'){
   Need ($helperProc.ExitCode -eq 0 -and $status.state -ceq 'updated') 'Expected actual candidate acceptance'
   $candidateProc=[Diagnostics.Process]::GetProcessById([int]$status.process_id)
   if(-not $candidateProc.HasExited -and $candidateProc.MainModule.FileName -ieq $app -and $candidateProc.StartTime -ge $oldStart){$live=$candidateProc}else{$candidateProc.Dispose();throw 'Candidate readiness process mismatch'}
   Pin $app $o.new_bytes $o.new_sha;Need ((PE $app) -ceq $o.to) 'Candidate PE mismatch'
  }else{
   Need ($helperProc.ExitCode -ne 0 -and $status.state -ceq 'failed' -and $status.message -like 'Bound startup proof not verified*') 'Expected deliberate no-receipt rollback'
   Pin $app $o.old_bytes $o.old_sha;Need ((PE $app) -ceq $o.from) 'Restored PE mismatch'
   $found=@(Get-Process -Name AuroraFox -ErrorAction SilentlyContinue|Where-Object{try{$_.MainModule.FileName -ieq $app -and $_.StartTime -ge $oldStart}catch{$false}})
   Need ($found.Count -eq 1) 'Exact restored image not relaunched';$live=$found[0]
  }
  Preserve-Common
  Write-Host "PRIVATE_COMMITTED_STAGE_OK from=$($o.from) to=$($o.to) mode=$mode actual_button=false"
  return @{spec=$spec;envelope_sha=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($envelope)).ToLowerInvariant();envelope_bytes=$envelope.Length}
 }finally{
  foreach($p in @($live,$helperProc,$oldProc)){if($p){try{if(-not $p.HasExited){$p.Kill();$null=$p.WaitForExit(5000)}}catch{};$p.Dispose()}}
 }
}
# Stage 1 real signed native transaction; no synthetic on-disk journal records.
$first=Invoke-PrivateHandoff $p1515 'Commit' $null
Need ((Test-Path -LiteralPath $journal -PathType Container) -and -not(Test-Path -LiteralPath (Join-Path $journal 'generation-0001'))) 'Expected genuine first committed transaction'
$prepared=Join-Path $journal 'prepared.json';$committed=Join-Path $journal 'committed.json'
Need ((Hash $prepared) -ceq (Hash $committed) -and -not(Test-Path -LiteralPath (Join-Path $journal 'restored.json')) -and -not(Test-Path -LiteralPath (Join-Path $journal 'failed.exe'))) 'First genuine commit terminal mismatch'
$claim=Get-Content -Raw -LiteralPath $committed|ConvertFrom-Json
Need (@($claim.PSObject.Properties).Count -eq 8 -and $claim.base -ceq $BaseVersion -and $claim.target -ceq '1.5.1.5' -and $claim.nonce -ceq $first.spec.nonce -and $claim.manifest -ceq $p1515.manifest_sha256 -and $claim.live -ieq $app -and $claim.old -ceq "${baseBytes}:$baseSha" -and $claim.new -ceq "${bytes1515}:$sha1515") 'Genuine prior signed claim mismatch'
Pin (Join-Path $journal 'previous.exe') $baseBytes $baseSha
Pin (Join-Path $journal 'signed-input.bin') $first.envelope_bytes $first.envelope_sha
$before=@{};foreach($f in @('prepared.json','committed.json','previous.exe','signed-input.bin')){$before[$f]=Hash (Join-Path $journal $f)}
# Reconstruct prior authority from signed bytes, actual claim and verified live/backup.
$previousSpec=@{manifest_sha256=$p1515.manifest_sha256;old_sha256=$baseSha;new_sha256=$sha1515;nonce=$claim.nonce;old_bytes=$baseBytes;new_bytes=$bytes1515;base_version=$BaseVersion;target_version='1.5.1.5'}
$second=Invoke-PrivateHandoff $p1600 $Mode $previousSpec
foreach($f in $before.Keys){Need ((Hash (Join-Path $journal $f)) -ceq $before[$f]) ('Prior journal altered '+$f)}
$generation=Join-Path $journal 'generation-0001';Need ((Test-Path -LiteralPath $generation -PathType Container) -and -not(Test-Path -LiteralPath (Join-Path $journal 'generation-0002'))) 'Expected exactly one successor generation'
$seal=Get-Content -LiteralPath (Join-Path $generation 'selection.json') -Raw|ConvertFrom-Json
$newPrepared=Join-Path $generation 'prepared.json';$newClaim=Get-Content -Raw -LiteralPath $newPrepared|ConvertFrom-Json
Need ($seal.schema -eq 1 -and $seal.generation -eq 1 -and $seal.prior_commit_sha256 -ceq $before['committed.json'] -and $seal.claim -ceq [IO.File]::ReadAllText($newPrepared)) 'Successor did not seal exact prior committed journal'
Need ($newClaim.base -ceq '1.5.1.5' -and $newClaim.target -ceq '1.6.0.0' -and $newClaim.nonce -ceq $second.spec.nonce -and $newClaim.manifest -ceq $p1600.manifest_sha256 -and $newClaim.live -ieq $app -and $newClaim.old -ceq "${bytes1515}:$sha1515" -and $newClaim.new -ceq "${bytes1600}:$sha1600") 'New actual claim not exact'
Pin (Join-Path $generation 'signed-input.bin') $second.envelope_bytes $second.envelope_sha
if($Mode -ceq 'Commit'){
 Need ((Hash (Join-Path $generation 'committed.json')) -ceq (Hash $newPrepared) -and -not(Test-Path -LiteralPath (Join-Path $generation 'restored.json')) -and -not(Test-Path -LiteralPath (Join-Path $generation 'failed.exe'))) 'New commit terminal mismatch'
 Pin (Join-Path $generation 'previous.exe') $bytes1515 $sha1515;Pin $app $bytes1600 $sha1600
}else{
 Need ((Hash (Join-Path $generation 'restored.json')) -ceq (Hash $newPrepared) -and -not(Test-Path -LiteralPath (Join-Path $generation 'committed.json')) -and -not(Test-Path -LiteralPath (Join-Path $generation 'previous.exe'))) 'New rollback terminal mismatch'
 Pin (Join-Path $generation 'failed.exe') $bytes1600 $sha1600;Pin $app $bytes1515 $sha1515
}
Preserve-Common
Write-Host "PRIVATE_1600_COMMITTED_PREDECESSOR_OK from=$BaseVersion mode=$Mode actual_prior_signed_commit=true prior_journal_preserved=true actual_button=false production_feed=false"
