param([Parameter(Mandatory)][ValidateSet('Commit','Rollback')][string]$Mode,[Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$TargetSha,[Parameter(Mandatory)][long]$TargetBytes,[switch]$CommittedPredecessor,[switch]$Skip1514)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') { throw 'Disposable hosted Windows only' }
. ./tests/windows_bounded_process.ps1
function Need([bool]$Condition,[string]$Why){if(-not $Condition){throw $Why}}
function Hash([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Pin([string]$Path,[string]$Sha,[long]$Bytes){Need ((Get-Item -LiteralPath $Path).Length -eq $Bytes -and (Hash $Path) -ceq $Sha) "Exact input mismatch: $Path"}
function WaitLeaf([string]$Path,[int]$Milliseconds,$Process){$sw=[Diagnostics.Stopwatch]::StartNew();while($sw.ElapsedMilliseconds -lt $Milliseconds -and -not $Process.HasExited){if(Test-Path -LiteralPath $Path -PathType Leaf){return $true};Start-Sleep -Milliseconds 100};return (Test-Path -LiteralPath $Path -PathType Leaf)}
Need (-not ($CommittedPredecessor -and $Skip1514)) 'Cannot skip with committed 1514 predecessor'
$baseVersion='1.5.1.4'
$baseSha='5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a';$baseBytes=107835512
if($Skip1514){$baseVersion='1.5.1.3';$baseSha='a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0';$baseBytes=107738080}
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
$engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
if (-not $CommittedPredecessor) {
 if($Skip1514){
  $setup=(Resolve-Path '.ci/full1513/TRENVOQ-1.5.1.3-Windows-Full-Setup.exe').Path
  Pin $setup '6f7c5233ff413278135ad4b97b8d53ad70ada794d5a75d9a8a91e45b33af0b1b' 2755305091
 }else{
  $setup=(Resolve-Path '.ci/full1514/TRENVOQ-1.5.1.4-Windows-Full-Setup.exe').Path
  Pin $setup 'd0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47' 2755425673
 }
}
$manifestPath=(Resolve-Path '.ci/offer1515/update.json').Path
$sigPath=(Resolve-Path '.ci/offer1515/update.sig').Path
$package=(Resolve-Path '.ci/offer1515/TRENVOQ-AI-Windows-components.zip').Path
$body=[IO.File]::ReadAllBytes($manifestPath);$signature=[IO.File]::ReadAllBytes($sigPath)
$offer=Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$variants=@($offer.windows_components)+@($offer.windows_component_variants)
$selected=@($variants|Where-Object {$_.descriptor.base_version -ceq $baseVersion})
Need ($selected.Count -eq 1) "Expected exactly one exact base: $baseVersion"
$descriptor=$selected[0].descriptor;$asset=$selected[0].asset
Need ($offer.version -ceq '1.5.1.5' -and $descriptor.base_version -ceq $baseVersion -and $descriptor.target_version -ceq '1.5.1.5' -and $descriptor.target_commit -ceq 'a4b180325ca82b3d4d18bcf3dd6344ebd750c913') 'Offer identity wrong'
$old=@($selected[0].base_files|Where-Object {$_.path -ceq 'AuroraFox.exe'});$next=@($descriptor.files|Where-Object {$_.path -ceq 'AuroraFox.exe'})
Need ($old.Count -eq 1 -and $next.Count -eq 1 -and $old[0].sha256 -ceq $baseSha -and $old[0].size -eq $baseBytes -and $next[0].sha256 -ceq $TargetSha -and $next[0].size -eq $TargetBytes) 'Manifest EXE pins mismatch'
Pin $package $asset.sha256 $asset.size
$dest=Join-Path $env:LOCALAPPDATA 'Programs/AuroraFox'
$alt=Join-Path $env:LOCALAPPDATA 'Programs/TRENVOQ AI'
$profile=Join-Path $env:APPDATA 'Godot/app_userdata/AuroraFox'
$registeredPath='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
if ($CommittedPredecessor) {
 Need (-not(Test-Path -LiteralPath $dest) -and (Test-Path -LiteralPath $alt) -and (Test-Path -LiteralPath $profile)) 'Expected prior installed and committed alternate root fixture'
 Need ((Get-ItemProperty -LiteralPath $registeredPath).InstallLocation.TrimEnd('\') -ceq $alt) 'Wrong predecessor registration'
} else {
 Need (-not(Test-Path -LiteralPath $dest) -and -not(Test-Path -LiteralPath $alt) -and -not(Test-Path -LiteralPath $profile)) 'Expected clean disposable runner'
 $rc=Invoke-AuroraBoundedProcess -FilePath $setup -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS') -Phase ('install-exact-'+$baseVersion+'-base') -TimeoutSeconds 1200
 Need ($rc -eq 0) 'Exact prior setup failed'
 # Model/test profile isolated; alternate installed root fixture has the same directory name as the owner's recovered install.
 # Registered location is set inside the disposable runner only; not a claim that the whole old recovery was exercised again.
 Move-Item -LiteralPath $dest -Destination $alt
 $reg=Get-ItemProperty -LiteralPath $registeredPath
 Need ($reg.InstallLocation.TrimEnd('\') -ceq $dest) 'Unexpected base registration'
 Set-ItemProperty -LiteralPath $registeredPath -Name InstallLocation -Value ($alt+'\')
 
}
$app=Join-Path $alt 'AuroraFox.exe';$model=Join-Path $alt 'core_runtime/engine/aurorafox-core.gguf';$engine=Join-Path $alt 'core_runtime/engine/llama-server.exe'
Pin $app $baseSha $baseBytes;Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
$uninstaller=(Get-ChildItem -LiteralPath $alt -File -Filter 'unins*.exe'|Select-Object -First 1).FullName;$uninstallSha=Hash $uninstaller
$key=Join-Path $alt 'update/release_public.pub';$keyHash=Hash $key
Need ($keyHash -cin @('32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36','84808e1a36c162a1bdd562e7fa666b3bd8ef372dda4187a39684f67677908fa5')) 'Unexpected stock public key'
$openssl=(Get-Command openssl.exe -ErrorAction SilentlyContinue).Source
if(-not $openssl){$openssl='C:\Program Files\Git\usr\bin\openssl.exe'}
Need (Test-Path -LiteralPath $openssl) 'OpenSSL missing'
& $openssl dgst -sha256 -verify $key -signature $sigPath $manifestPath
Need ($LASTEXITCODE -eq 0) 'Production signed bytes failed installed public key verification'
$chat=Join-Path $profile 'aurorafox_chats.json'
$previousSpec=$null
$journalRoot=$null
$originalJournalHashes=@{}
if ($CommittedPredecessor) {
 $id=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($alt.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant()
 $journalRoot=Join-Path (Split-Path -Parent $alt) ('.tq-upd-'+$id)
 Need ((Test-Path -LiteralPath $journalRoot -PathType Container) -and -not(Test-Path -LiteralPath (Join-Path $journalRoot 'generation-0001'))) 'Expected exact first committed predecessor'
 $prepared=Join-Path $journalRoot 'prepared.json';$committed=Join-Path $journalRoot 'committed.json'
 Need ((Hash $prepared) -ceq (Hash $committed)) 'Prior commit receipt differs from prepare'
 $claim=Get-Content -LiteralPath $committed -Raw | ConvertFrom-Json
 Need ($claim.base -ceq '1.5.1.3' -and $claim.target -ceq '1.5.1.4' -and $claim.nonce -cmatch '^[a-f0-9]{64}$' -and $claim.manifest -ceq '3a1bb66b5ec114451f97d3cf7ecb52b440c6b601d1f5f72362acab2c1a7f9525' -and $claim.live -ieq $app) 'Prior committed claim mismatch'
 Pin (Join-Path $journalRoot 'previous.exe') 'a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0' 107738080
 $priorBody=(Resolve-Path '.ci/offer/update.json').Path;$priorSig=(Resolve-Path '.ci/offer/update.sig').Path
 Pin $priorBody '3a1bb66b5ec114451f97d3cf7ecb52b440c6b601d1f5f72362acab2c1a7f9525' 9624
 Pin $priorSig 'cce826bf188fac0cdbcdca9f89b0443b78295fd0be92ab43dc595406acacf8ab' 512
 & $openssl dgst -sha256 -verify $key -signature $priorSig $priorBody
 Need ($LASTEXITCODE -eq 0) 'Prior signed release failed verification'
 [byte[]]$pb=[IO.File]::ReadAllBytes($priorBody);[byte[]]$ps=[IO.File]::ReadAllBytes($priorSig)
 [byte[]]$archived=[BitConverter]::GetBytes([uint32]$pb.Length)+[BitConverter]::GetBytes([uint32]$ps.Length)+$pb+$ps
 $archivedHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($archived)).ToLowerInvariant()
 Pin (Join-Path $journalRoot 'signed-input.bin') $archivedHash $archived.Length
 $prior=Get-Content -LiteralPath $priorBody -Raw | ConvertFrom-Json
 $priorVariants=@($prior.windows_components)+@($prior.windows_component_variants)
 $priorSelected=@($priorVariants|Where-Object {$_.descriptor.base_version -ceq '1.5.1.3'})
 Need ($priorSelected.Count -eq 1 -and $priorSelected[0].descriptor.target_version -ceq '1.5.1.4') 'Exact signed predecessor variant missing'
 $priorOld=@($priorSelected[0].base_files|Where-Object {$_.path -ceq 'AuroraFox.exe'})
 $priorNew=@($priorSelected[0].descriptor.files|Where-Object {$_.path -ceq 'AuroraFox.exe'})
 Need ($priorOld.Count -eq 1 -and $priorOld[0].sha256 -ceq 'a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0' -and $priorOld[0].size -eq 107738080 -and $priorNew.Count -eq 1 -and $priorNew[0].sha256 -ceq $baseSha -and $priorNew[0].size -eq $baseBytes) 'Prior signed inventory mismatch'
 $previousSpec=@{manifest_sha256=$claim.manifest;old_sha256=$priorOld[0].sha256;new_sha256=$priorNew[0].sha256;nonce=$claim.nonce;old_bytes=$priorOld[0].size;new_bytes=$priorNew[0].size;base_version='1.5.1.3';target_version='1.5.1.4'}
 foreach($f in @('prepared.json','committed.json','previous.exe','signed-input.bin')){$originalJournalHashes[$f]=Hash (Join-Path $journalRoot $f)}
} else {
 New-Item -ItemType Directory -Path $profile -Force|Out-Null
 $fixture=@{active_chat_id='ui-1514-sentinel';chats=@(@{id='ui-1514-sentinel';title='UI 1514 synthetic profile';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
 Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
 Set-Content -LiteralPath (Join-Path $profile 'aurora_update_settings.json') -Value '{"auto_check":false,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
 
}
$job=Join-Path $env:RUNNER_TEMP ('tq1514-'+[Guid]::NewGuid().ToString('N'));New-Item -ItemType Directory -Path $job|Out-Null
Copy-Item -LiteralPath $package -Destination (Join-Path $job 'overlay.zip')
$nonce=([Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N'))
[byte[]]$envelope=[BitConverter]::GetBytes([uint32]$body.Length)+[BitConverter]::GetBytes([uint32]$signature.Length)+$body+$signature
[IO.File]::WriteAllBytes((Join-Path $job 'signed-input.bin'),$envelope)
$spec=@{manifest_sha256=(Hash $manifestPath);old_sha256=$baseSha;new_sha256=$TargetSha;nonce=$nonce;old_bytes=$baseBytes;new_bytes=$TargetBytes;base_version=$baseVersion;target_version='1.5.1.5'}
$request=@{job_nonce=$nonce;package_sha256=$asset.sha256;package_bytes=[long]$asset.size;spec=$spec}
if($CommittedPredecessor){$request['previous']=$previousSpec}
[IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 4 -InputObject $request))
foreach($n in @('windows_component_apply_job.ps1','windows_component_inventory.ps1','windows_component_stage.ps1','windows_component_replace.ps1')){Copy-Item -LiteralPath (Join-Path './update' $n) -Destination $job}
$helper=Join-Path $job 'windows_component_apply_job.ps1'
$helperText=[IO.File]::ReadAllText($helper)
# The disposable runner uses headless startup, not an ordinary GUI-button proof. Only this fixture copy is altered.
$anchor='$childArgs = @(''--'',''--trenvoq-component-ready'',';Need ($helperText.Contains($anchor)) 'Launch anchor missing'
$helperText=$helperText.Replace($anchor,'$childArgs = @(''--headless'',''--'',''--trenvoq-component-ready'',')
$oldLaunch='Start-Process -FilePath $restored.executable -WorkingDirectory $install';Need ($helperText.Contains($oldLaunch)) 'Restore launch anchor missing'
$helperText=$helperText.Replace($oldLaunch,$oldLaunch+' -ArgumentList @(''--headless'')') 
# Capture the real replacement process's streams in the disposable job directory.
$streamAnchor='-PassThru -ArgumentList $childArgs'
Need ($helperText.Contains($streamAnchor)) 'Candidate stream anchor missing'
$helperText=$helperText.Replace($streamAnchor,$streamAnchor+' -RedirectStandardOutput (Join-Path $PSScriptRoot ''candidate.stdout'') -RedirectStandardError (Join-Path $PSScriptRoot ''candidate.stderr'')')

if($Mode -ceq 'Rollback'){
 $launch='Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList $childArgs';Need ($helperText.Contains($launch)) 'Negative control anchor missing';$helperText=$helperText.Replace($launch,$launch.Replace('$childArgs',"@('--headless')"))
}
[IO.File]::WriteAllText($helper,$helperText,[Text.UTF8Encoding]::new($false))
$oldProc=$null;$helperProc=$null;$live=$null
try {
 $oldProc=Start-Process -FilePath $app -WorkingDirectory $alt -ArgumentList @('--headless') -PassThru -RedirectStandardOutput (Join-Path $job 'old.stdout') -RedirectStandardError (Join-Path $job 'old.stderr');$null=$oldProc.Handle
 $native=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe';$nativeArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$helper+'"'),'-InstallRoot',('"'+$alt+'"'),'-ParentPid',[string]$oldProc.Id,'-JobNonce',$nonce)
 $modulePath=$env:PSModulePath
 try{$env:PSModulePath=Join-Path (Split-Path -Parent $native) 'Modules';$helperProc=Start-Process -FilePath $native -ArgumentList $nativeArgs -PassThru -RedirectStandardOutput (Join-Path $job 'helper.stdout') -RedirectStandardError (Join-Path $job 'helper.stderr')}finally{$env:PSModulePath=$modulePath}
 $null=$helperProc.Handle
 Need ((WaitLeaf (Join-Path $job 'ready-to-quit.json') 60000 $helperProc) -and -not $oldProc.HasExited -and (Hash $app) -ceq $baseSha) 'No verified staging before stopping owned prior process'
 $oldProc.Kill();Need ($oldProc.WaitForExit(10000)) 'Old process did not quit'
 Need ($helperProc.WaitForExit(145000)) 'Handoff timeout'
 $status=Get-Content -LiteralPath (Join-Path $job 'status.json') -Raw|ConvertFrom-Json
 Write-Host ('Handoff status: exit='+$helperProc.ExitCode+' state='+$status.state+' reason='+$status.message)
 Need ($status.nonce -ceq $nonce) 'Activation nonce mismatch'
 if($Mode -ceq 'Commit'){
   Need ($helperProc.ExitCode -eq 0 -and $status.state -ceq 'updated') 'Expected actual candidate acceptance'
   $live=[Diagnostics.Process]::GetProcessById([int]$status.process_id)
   Need (-not $live.HasExited -and $live.MainModule.FileName -ieq $app) 'Readiness receipt process mismatch'
   Pin $app $TargetSha $TargetBytes
 }else{
   Need ($helperProc.ExitCode -ne 0 -and $status.state -ceq 'failed') 'Expected deliberate no-receipt rollback'
   Pin $app $baseSha $baseBytes
   $found=@(Get-Process -Name AuroraFox -ErrorAction SilentlyContinue|Where-Object {try{$_.MainModule.FileName -ieq $app}catch{$false}})
   Need ($found.Count -eq 1) 'Exact prior image was not relaunched';$live=$found[0]
 }
 Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240;Need ((Hash $uninstaller) -ceq $uninstallSha) 'Unrelated uninstaller modified'
 $saved=Get-Content -LiteralPath $chat -Raw|ConvertFrom-Json
 Need (@($saved.chats|Where-Object {$_.id -ceq 'ui-1514-sentinel' -and $_.title -ceq 'UI 1514 synthetic profile'}).Count -eq 1) 'Synthetic profile lost'
 if($CommittedPredecessor){
   foreach($f in $originalJournalHashes.Keys){Need ((Hash (Join-Path $journalRoot $f)) -ceq $originalJournalHashes[$f]) 'Prior committed evidence changed'}
   $generation=Join-Path $journalRoot 'generation-0001'
   $seal=Get-Content -LiteralPath (Join-Path $generation 'selection.json') -Raw | ConvertFrom-Json
   Need ($seal.schema -eq 1 -and $seal.generation -eq 1 -and $seal.prior_commit_sha256 -ceq $originalJournalHashes['committed.json']) 'Candidate did not logically seal prior committed journal'
   if($Mode -ceq 'Commit'){Need (Test-Path -LiteralPath (Join-Path $generation 'committed.json')) 'New committed generation missing'}
   else {Need (Test-Path -LiteralPath (Join-Path $generation 'restored.json')) 'New rollback generation missing'}
 }
 Write-Host "TRENVOQ_1515_SIGNED_HEADLESS_HANDOFF_OK base=$baseVersion mode=$Mode previous_commit=$CommittedPredecessor skip=$Skip1514 exact_model_unchanged=true root_with_space=true actual_button=false production_feed=false"
}finally{
 foreach($p in @($live,$helperProc,$oldProc)){if($p){try{if(-not $p.HasExited){$p.Kill();$null=$p.WaitForExit(5000)}}catch{};$p.Dispose()}}
 foreach($n in @('helper.stdout','helper.stderr','candidate.stdout','candidate.stderr','old.stdout','old.stderr','status.json')){
  $path=Join-Path $job $n
  if(Test-Path -LiteralPath $path -PathType Leaf){
   Write-Host ('--- diagnostic '+$n)
   Get-Content -LiteralPath $path -Tail 60 | ForEach-Object { Write-Host $_ }
  }
 }
 $journal=Join-Path $profile 'logs/aurora_update.log'
 if(Test-Path -LiteralPath $journal -PathType Leaf){Write-Host '--- update journal';Get-Content -LiteralPath $journal -Tail 60|ForEach-Object {Write-Host $_}}
 foreach($d in @(Get-ChildItem -LiteralPath (Split-Path -Parent $alt) -Directory -Force -Filter '.tq-upd-*')){
  Write-Host ('--- transaction '+$d.Name)
  Get-ChildItem -LiteralPath $d.FullName -Recurse -File -Force|Where-Object {$_.Extension -in @('.json','.ok','.log')}|ForEach-Object {Write-Host ($_.Name+' '+$_.Length)}
 }
}

