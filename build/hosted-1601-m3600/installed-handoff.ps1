[CmdletBinding()]
param([Parameter(Mandatory)][string]$Offer,[Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Install,[Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Profile,[Parameter(Mandatory)][ValidateSet('bridge','candidate')][string]$Stage)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$file) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() }
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-completion-observation-qualification') 'Exact disposable runner required.'
Need ([string]::IsNullOrEmpty($env:UPDATE_KEY_B64)) 'Signing key must not reach runtime.'
Need ((& git -C $Source rev-parse HEAD).Trim() -ceq '918842fc6cd1aff191f3bd169b7036d11715e3eb') 'Wrong exact candidate source.'
$baseVersion=if($Stage -ceq 'bridge'){'1.6.0.0'}else{'1.6.0.3'}
$targetVersion=if($Stage -ceq 'bridge'){'1.6.0.3'}else{'1.6.1.0'}
$targetCommit=if($Stage -ceq 'bridge'){'5b0aefae4ec635cca6d7c5542046199c1a3d4387'}else{'918842fc6cd1aff191f3bd169b7036d11715e3eb'}
$bridgeOffer=Join-Path $Offer 'published1603-bridge'
$manifestRoot=if($Stage -ceq 'bridge'){$bridgeOffer}else{$Offer}
$manifest=Join-Path $manifestRoot 'update.json'; $sig=Join-Path $manifestRoot 'update.sig'; $public=Join-Path $Source 'update/release_public.pub'
function ReadBridge {
    $bm=Join-Path $bridgeOffer 'update.json'; $bs=Join-Path $bridgeOffer 'update.sig';$bp=Join-Path $bridgeOffer 'release_public.pub'
    Need ((Sha $bm) -ceq 'b98a69f0e36e88cbed4d0bbd87558ddccb607abb703de69153495d447380f7f8' -and (Sha $bs) -ceq '8f0395de2a3325d0229830f6eb1c67fcbf5201a9c6a4cad44894ba547470dc2e' -and (Sha $bp) -ceq '32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36' -and (Sha $public) -ceq (Sha $bp)) 'Published bridge pins mismatch.'
    & openssl dgst -sha256 -verify $public -signature $bs $bm | Out-Host
    Need ($LASTEXITCODE -eq 0) 'Published bridge signature refused.'
    $bridge=Get-Content -LiteralPath $bm -Raw | ConvertFrom-Json
    $rows=@(@($bridge.windows_components)+@($bridge.windows_component_variants) | Where-Object {$_.descriptor.base_version -ceq '1.6.0.0'})
    Need ($rows.Count -eq 1) 'No unique pinned signed 1600-to-1603 bridge.'
    $row=$rows[0]
    Need ($bridge.version -ceq '1.6.0.3' -and $row.descriptor.base_version -ceq '1.6.0.0' -and $row.descriptor.target_version -ceq '1.6.0.3' -and $row.descriptor.target_commit -ceq '5b0aefae4ec635cca6d7c5542046199c1a3d4387') 'Published bridge identity mismatch.'
    return $row
}
$bridgeRow=ReadBridge
& openssl dgst -sha256 -verify $public -signature $sig $manifest
$expectedManifest=if($Stage -ceq 'bridge'){'b98a69f0e36e88cbed4d0bbd87558ddccb607abb703de69153495d447380f7f8'}else{$env:TQ_UNSIGNED_MANIFEST_SHA}
Need ($LASTEXITCODE -eq 0 -and (Sha $manifest) -ceq $expectedManifest) 'Manifest signature/identity mismatch.'
$m=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$r=if($Stage -ceq 'bridge'){$bridgeRow}else{$m.windows_components}; $d=$r.descriptor
Need ($m.version -ceq $targetVersion -and $d.base_version -ceq $baseVersion -and $d.target_version -ceq $targetVersion -and $d.target_commit -ceq $targetCommit) 'Unexpected exact transition.'
if($Stage -ceq 'candidate'){Need ($d.target_commit -ceq '918842fc6cd1aff191f3bd169b7036d11715e3eb' -and $d.base_version -ceq '1.6.0.3' -and $d.target_version -ceq '1.6.1.0') 'Candidate descriptor identity mismatch.'}

$old=@($r.base_files | Where-Object path -CEQ 'AuroraFox.exe'); $new=@($d.files | Where-Object path -CEQ 'AuroraFox.exe')
Need ($old.Count -eq 1 -and $new.Count -eq 1) 'Executable-only scope.'
$zip=Join-Path $manifestRoot 'TRENVOQ-AI-Windows-components.zip'
Need ((Sha $zip) -ceq $d.overlay.sha256 -and (Get-Item -LiteralPath $zip).Length -eq $d.overlay.size) 'Signed overlay bytes mismatch.'
if($Stage -ceq 'bridge'){Need ($d.overlay.sha256 -ceq '4200dcc33553969e4ed480a4b04b73881f014f88b9cbdc8474f4d5f529d8fff4' -and $d.overlay.size -eq 51526679 -and $new[0].sha256 -ceq '82815763b7ad887de1893bda8866e6f01dd18824b7d5a4d9177d52581918f39f') 'Published bridge overlay identity mismatch.'}
else{Need ((ConvertTo-Json -Compress -Depth 6 $bridgeRow.descriptor.files) -ceq (ConvertTo-Json -Compress -Depth 6 $r.base_files)) 'Noncontiguous signed base.'}
. (Join-Path $Source 'update/windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
$knownLocal=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$knownRoaming=[Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
# Only the fixed, freshly admitted native installation and disposable profile.
$installExpected=Join-Path $knownLocal 'Programs/AuroraFox'
$profileExpected=Join-Path $knownRoaming 'Godot/app_userdata/AuroraFox'
Need ($knownLocal -and $knownRoaming -and [IO.Path]::GetFullPath($Install) -ieq $installExpected -and [IO.Path]::GetFullPath($Profile) -ieq $profileExpected) 'Unexpected native root or profile.'
Need ([IO.Path]::GetFullPath($Root) -ieq (Join-Path $env:RUNNER_TEMP 'tq-full-prior-m3750')) 'Unexpected owned test root.'
$install=$installExpected; $profile=$profileExpected
$live=Join-Path $install 'AuroraFox.exe'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
Need ((Test-Path -LiteralPath $key) -and (Get-ItemPropertyValue -LiteralPath $key -Name DisplayVersion) -ceq '1.6.0.0' -and [IO.Path]::GetFullPath((Get-ItemPropertyValue -LiteralPath $key -Name InstallLocation)).TrimEnd('\') -ieq $install) 'Native registration identity mismatch.'
Need (!(Test-Path -LiteralPath (Join-Path $knownLocal 'TRENVOQ.ManagedUpdate'))) 'Unexpected managed workspace.'
foreach($p in @($Root,$knownLocal,(Split-Path -Parent $install),$install,$knownRoaming,(Join-Path $knownRoaming 'Godot'),(Split-Path -Parent $profile),$profile)) {
 if(Test-Path -LiteralPath $p){Need (!((Get-Item -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Linked native fixture path refused.'}
}
$expectedFiles=@('AuroraFox.exe','core_runtime/engine/aurorafox-core.gguf','core_runtime/engine/llama-server.exe')
Need (@($r.base_files).Count -eq 3 -and @($d.files).Count -eq 3) 'Unexpected signed full inventory.'
foreach($name in $expectedFiles){
 $before=@($r.base_files | Where-Object path -CEQ $name)
 $after=@($d.files | Where-Object path -CEQ $name)
 Need ($before.Count -eq 1 -and $after.Count -eq 1) 'Missing signed inventory row.'
 $file=Join-Path $install $name
 Need ([IO.File]::Exists($file) -and !((Get-Item -LiteralPath $file).Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Get-Item -LiteralPath $file).Length -eq [long]$before[0].size -and (Sha $file) -ceq $before[0].sha256) 'Native prior signed file mismatch.'
 if($name -cne 'AuroraFox.exe'){Need ($before[0].sha256 -ceq $after[0].sha256 -and $before[0].size -eq $after[0].size) 'Model or engine replacement is not allowed.'}
}
$sha=[Security.Cryptography.SHA256]::Create()
try {$identity=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($install.ToLowerInvariant())))).Replace('-','').ToLowerInvariant()} finally {$sha.Dispose()}
$tx=Join-Path (Split-Path -Parent $install) ('.tq-upd-'+$identity.Substring(0,32))
$journalRoot=$tx
$bridgeJob=Join-Path $Root 'installed-bridge'
$previousSpec=$null
$bridgeQual=$null
function VerifySignedInput([string]$path,[string]$manifestPath,[string]$signaturePath){
    Need ([IO.File]::Exists($path) -and !((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Missing archived signed authorization.'
    $body=[IO.File]::ReadAllBytes($manifestPath);$signature=[IO.File]::ReadAllBytes($signaturePath)
    $stream=[IO.File]::Open($path,'Open','Read','Read')
    try{
        $reader=[IO.BinaryReader]::new($stream)
        Need ($stream.Length -eq 8L+$body.Length+$signature.Length -and $reader.ReadUInt32() -eq $body.Length -and $reader.ReadUInt32() -eq $signature.Length) 'Archived authorization shape differs.'
        Need ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($reader.ReadBytes($body.Length))) -ceq [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($body))) 'Archived manifest differs.'
        Need ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($reader.ReadBytes($signature.Length))) -ceq [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($signature))) 'Archived signature differs.'
    }finally{$stream.Dispose()}
}
function VerifyBridgeCommit {
    param([bool]$RequireLive)
    $q=Get-Content -LiteralPath (Join-Path $bridgeJob 'qualification.json') -Raw | ConvertFrom-Json
    Need ($q.tx -ieq $journalRoot -and $q.nonce -cmatch '^[a-f0-9]{64}$' -and $q.manifest -ceq 'b98a69f0e36e88cbed4d0bbd87558ddccb607abb703de69153495d447380f7f8' -and $q.pid -gt 0) 'Bridge qualification receipt identity mismatch.'
    $bo=@($bridgeRow.base_files | Where-Object path -CEQ 'AuroraFox.exe')
    $bn=@($bridgeRow.descriptor.files | Where-Object path -CEQ 'AuroraFox.exe')
    Need ($bo.Count -eq 1 -and $bn.Count -eq 1) 'Bridge executable descriptor missing.'
    $v=@{manifest_sha256=$q.manifest;base_version='1.6.0.0';target_version='1.6.0.3';old_bytes=[long]$bo[0].size;old_sha256=$bo[0].sha256;new_bytes=[long]$bn[0].size;new_sha256=$bn[0].sha256;nonce=$q.nonce}
    Assert-TrenvoqComponentReplaceSpec $v
    $prepared=Join-Path $journalRoot 'prepared.json';$committed=Join-Path $journalRoot 'committed.json'
    Need ((Sha $prepared) -ceq $q.prepared_sha -and (Sha $committed) -ceq $q.prepared_sha -and !(Test-Path -LiteralPath (Join-Path $journalRoot 'restored.json'))) 'Bridge committed journal changed.'
    $claim=[IO.File]::ReadAllText($committed) | ConvertFrom-Json
    $expected=Get-TrenvoqComponentClaimJson $v $live $claim.stage
    Need ([IO.File]::ReadAllText($committed) -ceq $expected -and [IO.File]::ReadAllText($prepared) -ceq $expected) 'Bridge committed spec mismatch.'
    Need ((Sha (Join-Path $journalRoot 'previous.exe')) -ceq $v.old_sha256 -and (Get-Item -LiteralPath (Join-Path $journalRoot 'previous.exe')).Length -eq $v.old_bytes) 'Bridge backup mismatch.'
    Need ([IO.File]::ReadAllText((Join-Path $journalRoot ('r-'+$q.nonce.Substring(0,32)+'.ok'))) -ceq "ok|1.6.0.3|$($q.nonce)|$($q.pid)") 'Bridge startup receipt mismatch.'
    VerifySignedInput (Join-Path $journalRoot 'signed-input.bin') (Join-Path $bridgeOffer 'update.json') (Join-Path $bridgeOffer 'update.sig')
    Need ((Sha (Join-Path $journalRoot 'signed-input.bin')) -ceq (Sha (Join-Path $bridgeJob 'signed-input.bin'))) 'Bridge archived signed input differs.'
    if($RequireLive){Need ((Sha $live) -ceq $v.new_sha256) 'Bridge live image mismatch.'}
    return @{spec=$v;qualification=$q}
}
if($Stage -ceq 'bridge'){
    Need (!(Test-Path -LiteralPath $journalRoot)) 'Existing native transaction; refuse.'
    $job=$bridgeJob
}else{
    Need (@([IO.Directory]::EnumerateDirectories($journalRoot)).Count -eq 0) 'Unexpected previous generation.'
    $verified=VerifyBridgeCommit $true
    $previousSpec=$verified.spec;$bridgeQual=$verified.qualification
    $tx=Join-Path $journalRoot 'generation-0001'
    $job=Join-Path $Root 'installed-handoff'
}
Need (!(Test-Path -LiteralPath $job)) 'Owned handoff collision.'
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($job)
$null=[IO.Directory]::CreateDirectory($profile)
$rule='TRENVOQ-M3790-'+[Guid]::NewGuid().ToString('N')
$createdRules=@(); $owner=$null; $helper=$null; $candidate=$null; $candidateOwned=$false; $nonce=''
$environment=@{}
foreach($name in @('AURORAFOX_INSTALLED_SMOKE_MODE','AURORAFOX_KNOWLEDGE_SMOKE_RESULT')) { $environment[$name]=[Environment]::GetEnvironmentVariable($name,'Process') }
function CreateSeed([string]$path,[string]$value){
 Need (!(Test-Path -LiteralPath $path)) 'Unexpected existing native profile seed; refuse overwrite.'
 $f=[IO.File]::Open($path,'CreateNew','Write','None')
 try{$bytes=[Text.Encoding]::UTF8.GetBytes($value);$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
}
function WaitForFile([string]$p,[Diagnostics.Process]$proc,[int]$seconds) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while($timer.Elapsed.TotalSeconds -lt $seconds -and !$proc.HasExited) { if([IO.File]::Exists($p)) { try { $null=[IO.File]::ReadAllText($p) | ConvertFrom-Json; return $true } catch {} }; Start-Sleep -Milliseconds 100 }
    return $false
}
# Emit only bounded, predefined markers, not arbitrary app contents or paths.
function WriteStartupEvidence {
    $log=Join-Path $profile 'logs/aurora_update.log'
    $exists=[IO.File]::Exists($log)
    Write-Host "M3790_NATIVE_PROFILE_LOG present=$exists"
    if($exists){
        $entry=Get-Item -LiteralPath $log
        if($entry.Length -le 1048576 -and !($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)){
            $allowed=@('bound component startup claim accepted','bound component startup claim rejected; no readiness proof emitted',
            'post-update health marker written after main and autonomy startup','post-update startup proof already exists; refusing overwrite',
            'post-update startup proof could not be written atomically')
            $blockers=@('main_scene_not_current','main_scene_not_ready','normal_composer_not_ready','window_controls_not_ready',
            'autonomy_guard_not_present','startup_preferences_not_applied','autonomy_services_not_bound','autonomy_guard_not_bound',
            'autonomy_timer_not_running','autonomy_recovery_blocked')
            $logText=[IO.File]::ReadAllText($log)
            foreach($marker in $allowed){ if($logText.Contains($marker)){Write-Host ('M3590_APP_LOG '+$marker)} }
            foreach($prefix in @('post-update startup waiting: ','post-update startup proof not published: ')){
                foreach($blocker in $blockers){ if($logText.Contains($prefix+$blocker)){Write-Host ('M3590_APP_LOG '+$prefix+$blocker)} }
            }
            if($logText.Contains('post-update startup proof output unavailable: ')){Write-Host 'M3590_APP_LOG post-update startup proof output unavailable'}
            Write-Host "M3590_PROFILE_LOG_BYTES $($entry.Length)"
        }else{Write-Host 'M3590_PROFILE_LOG refused large or linked file'}
    }
    $preparedPath=Join-Path $tx 'prepared.json'
    $preparedPresent=[IO.File]::Exists($preparedPath)
    $claimMatch=$false
    if($preparedPresent -and (Get-Item -LiteralPath $preparedPath).Length -le 8192){
        $pr=Get-Content -LiteralPath $preparedPath -Raw | ConvertFrom-Json
        $claimMatch=(@($pr.PSObject.Properties).Count -eq 8 -and $pr.target -ceq $targetVersion -and $pr.nonce -ceq $nonce -and $pr.live -ieq $live -and $pr.manifest -ceq (Sha $manifest))
    }
    $restored=[IO.File]::Exists((Join-Path $tx 'restored.json'))
    $actualOld=([IO.File]::Exists($live) -and (Sha $live) -ceq $old[0].sha256)
    Write-Host "M3590_TRANSACTION prepared_present=$preparedPresent claim_matches=$claimMatch restored=$restored live_old_hash=$actualOld"
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class M3730ProcessIdentity {
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, EntryPoint="QueryFullProcessImageNameW")]
 [return: MarshalAs(UnmanagedType.Bool)]
 private static extern bool Query(IntPtr process, int flags, StringBuilder path, ref int length);
 public static string Path(IntPtr process) {
  var text=new StringBuilder(32768); int n=text.Capacity;
  if(!Query(process,0,text,ref n)) return null;
  return text.ToString();
 }
}
'@
function StopOwned([Diagnostics.Process]$p) {
    if($p -and !$p.HasExited) { $p.Kill($true); Need ($p.WaitForExit(10000)) 'Owned process did not stop.' }
}
try {
    $history=Join-Path $profile 'aurorafox_chats.json'
    $settings=Join-Path $profile 'aurora_update_settings.json'
    $voice=Join-Path $profile 'aurora_voice_settings.json'
    $autonomyPrefs=Join-Path $profile 'autonomy_settings.json'
    $model=Join-Path $install 'core_runtime/engine/aurorafox-core.gguf'
    $engine=Join-Path $install 'core_runtime/engine/llama-server.exe'
    $uninstaller=Join-Path $install 'unins000.dat'
    $uninstallerExe=Join-Path $install 'unins000.exe'
    foreach($f in @($uninstaller,$uninstallerExe)){Need ([IO.File]::Exists($f) -and !((Get-Item -LiteralPath $f).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Native uninstaller identity missing.'}
    $kbSeed=Join-Path $PSScriptRoot '../hosted-1601-full-m3750/native1610-seed'
    $kbPins=[ordered]@{
        'knowledge/knowledge.jsonl'='7a2db232dc4e19ec3229a58ce22716377cf49320c7f6ec0ea8ff44b3f57b0c39'
        'knowledge/sources.json'='e6108ef723c8b702496d8d9e157cf171e993b8d2fce1516683c8d2f5b1143159'
        'native1610-P01.txt'='c7bc10525497537f6c68a907681abaed6d22d2f21cb93ba8728a821ce859d085'
        'native1610-P02.txt'='8da0be8a894fd7da877b533e978644b95af79101d410952b2e6c11766408bc6e'
        'native1610-P03.txt'='6ca156eadc9985ea053f2cd715c259ec617f83d1cb082f9a296b5cffea897121'
    }
    foreach($rel in $kbPins.Keys){
        $from=Join-Path $kbSeed $rel;$to=Join-Path $profile $rel
        Need ([IO.File]::Exists($from) -and !((Get-Item -LiteralPath $from).Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Sha $from) -ceq $kbPins[$rel]) 'Synthetic actual app KB seed input mismatch.'
        if($Stage -ceq 'bridge'){
            Need (!(Test-Path -LiteralPath $to)) 'Unexpected existing KB seed; refuse overwrite.'
            $parentDir=Split-Path -Parent $to;[void][IO.Directory]::CreateDirectory($parentDir)
            Need (!((Get-Item -LiteralPath $parentDir).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Linked KB seed parent refused.'
            [IO.File]::Copy($from,$to,$false)
        }
        Need ([IO.File]::Exists($to) -and !((Get-Item -LiteralPath $to).Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Sha $to) -ceq $kbPins[$rel]) 'Synthetic KB seed mismatch before update.'
    }
    if($Stage -ceq 'bridge'){
        CreateSeed $history '{"active_chat_id":"fixture-chat","chats":[{"id":"fixture-chat","title":"Fixture history","created_at":"2026-12-28T00:00:00","updated_at":"2026-12-28T00:00:00","messages":[{"id":"fixture-msg","role":"user","content":"synthetic persisted message","attachments":[],"time":"2026-12-28T00:00:00","metadata":{},"feedback":{}}],"attachments":[]}]}'
        CreateSeed $settings '{"auto_check":false,"auto_download":false,"auto_apply":false,"channel":"stable"}'
        CreateSeed $voice '{"enabled":false,"auto_speak":false,"startup_greeting":false,"mic_mode":"off"}'
        CreateSeed $autonomyPrefs '{"settings_schema_version":2,"master_enabled":true,"autonomous_learning":false,"autonomous_cycles":false,"hot_improvements":false,"core_candidates":false,"auto_apply_dev_checkout":false}'
    }
    $pins=@((Sha $history),(Sha $settings),(Sha $model),(Sha $engine),(Sha $uninstaller),(Sha $uninstallerExe),(Sha $autonomyPrefs))
    if($Stage -ceq 'candidate'){
        Need ((ConvertTo-Json -Compress $pins) -ceq (ConvertTo-Json -Compress @($bridgeQual.pins))) 'Preserved bridge profile/install pins mismatch.'
    }
    foreach($name in $environment.Keys) {[Environment]::SetEnvironmentVariable($name,$null,'Process')}
    Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
    foreach($image in @($live,$engine)){
        $name=$rule+'-'+[IO.Path]::GetFileName($image)
        New-NetFirewallRule -DisplayName $name -Direction Outbound -Program $image -Action Block -Profile Any | Out-Null
        $createdRules+=@($name)
        $fr=Get-NetFirewallRule -DisplayName $name; $af=$fr | Get-NetFirewallApplicationFilter
        Need ($fr.Enabled -eq 'True' -and $fr.Action -eq 'Block' -and $fr.Direction -eq 'Outbound' -and $af.Program -ieq $image) 'Owned firewall readback failed.'
    }
    # Normal, visible predecessor process; no headless/smoke overrides.
    $owner=Start-Process -FilePath $live -WorkingDirectory $install -PassThru
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while(!$owner.HasExited -and $timer.Elapsed.TotalSeconds -lt 45) {
        $owner.Refresh()
        if($owner.MainWindowHandle -ne [IntPtr]::Zero) {break}
        Start-Sleep -Milliseconds 200
    }
    Need (!$owner.HasExited -and $owner.MainWindowHandle -ne [IntPtr]::Zero -and [M3730ProcessIdentity]::Path($owner.Handle) -ieq $live) 'Prior application did not reach owned window.'
    $nonce=[Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N')
    $spec=[ordered]@{manifest_sha256=(Sha $manifest);base_version=$baseVersion;target_version=$targetVersion;old_bytes=[long]$old[0].size;old_sha256=$old[0].sha256;new_bytes=[long]$new[0].size;new_sha256=$new[0].sha256;nonce=$nonce}
    $request=[ordered]@{job_nonce=$nonce;package_sha256=$d.overlay.sha256;package_bytes=[long]$d.overlay.size;spec=$spec}
    if($null -ne $previousSpec){$request['previous']=$previousSpec}
    [IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 6 $request))
    # Real installed predecessor ships its own helper, not the candidate's.
    # Export its exact committed helper source bytes (no checkout CRLF changes).
    $helperCommit=if($Stage -ceq 'bridge'){'62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647'}else{'5b0aefae4ec635cca6d7c5542046199c1a3d4387'}
    $helpers=@('windows_component_apply_job.ps1','windows_component_replace.ps1','windows_component_stage.ps1','windows_component_inventory.ps1')
    $archive=Join-Path $job 'exact-predecessor-helper.zip'
    $paths=@($helpers | ForEach-Object {"update/$_"})
    & git -C $Source archive --format=zip "--output=$archive" $helperCommit @paths
    Need ($LASTEXITCODE -eq 0) 'Exact installed predecessor helper export failed.'
    Expand-Archive -LiteralPath $archive -DestinationPath (Join-Path $job 'exact-source')
    foreach($n in $helpers) {
        $path=Join-Path $job "exact-source/update/$n"
        Need ((& git -C $Source hash-object --no-filters $path).Trim() -ceq (& git -C $Source rev-parse "${helperCommit}:update/$n").Trim()) 'Predecessor helper blob identity mismatch.'
        Copy-Item -LiteralPath $path -Destination $job
    }
    Write-Host "TQ1610_EXACT_PREDECESSOR_HELPER_SELECTED stage=$Stage commit=$helperCommit"
    Copy-Item -LiteralPath $zip -Destination (Join-Path $job 'overlay.zip')
    $body=[IO.File]::ReadAllBytes($manifest); $signature=[IO.File]::ReadAllBytes($sig)
    $stream=[IO.File]::Open((Join-Path $job 'signed-input.bin'),'CreateNew','Write','None')
    try {$w=[IO.BinaryWriter]::new($stream);$w.Write([uint32]$body.Length);$w.Write([uint32]$signature.Length);$w.Write($body);$w.Write($signature);$w.Flush();$stream.Flush($true)} finally {$stream.Dispose()}
    $shell=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $psi=[Diagnostics.ProcessStartInfo]::new(); $psi.FileName=$shell; $psi.WorkingDirectory=$job; $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $nativeModules=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/Modules'
    Need ([IO.Directory]::Exists($nativeModules)) 'Native module directory missing.'
    $psi.Environment['PSModulePath']=$nativeModules
    foreach($arg in @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Join-Path $job 'windows_component_apply_job.ps1'),'-InstallRoot',$install,'-ParentPid',[string]$owner.Id,'-JobNonce',$nonce)) {$psi.ArgumentList.Add($arg)}
    $helper=[Diagnostics.Process]::Start($psi)
    $stdOut=$helper.StandardOutput.ReadToEndAsync(); $stdErr=$helper.StandardError.ReadToEndAsync()
    $ready=Join-Path $job 'ready-to-quit.json'
    if (!(WaitForFile $ready $helper 100)) {
        if (!$helper.HasExited) { StopOwned $helper }
        $statusPath=Join-Path $job 'status.json'
        foreach ($kind in @('STDOUT','STDERR','STATUS')) {
            $diagnostic=if($kind -ceq 'STDOUT') {$stdOut.GetAwaiter().GetResult()} elseif($kind -ceq 'STDERR') {$stdErr.GetAwaiter().GetResult()} elseif(Test-Path -LiteralPath $statusPath) {Get-Content -LiteralPath $statusPath -Raw} else {''}
            if($diagnostic.Length -gt 3000){$diagnostic=$diagnostic.Substring(0,3000)}
            Write-Host ('M3590_HELPER_'+$kind+' '+$diagnostic)
        }
        throw 'Actual helper did not issue readiness to close.'
    }
    $receipt=Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    Need ($receipt.nonce -ceq $nonce -and $receipt.pid -eq $helper.Id -and (Sha $live) -ceq $old[0].sha256) 'Helper readiness not bound to prior image.'
    # The .3 predecessor requires a bound cooperative owner consent. No force
    # kill or unauthorized owner exit is admitted as a successful update.
    if($Stage -ceq 'candidate'){
        $quit=Join-Path $job 'owner-quit.json';$tmp=$quit+'.tmp';$ack=Join-Path $job 'owner-ack.json'
        Need (!(Test-Path -LiteralPath $quit) -and !(Test-Path -LiteralPath $tmp) -and !(Test-Path -LiteralPath $ack)) 'Unexpected owner signal exists.'
        [IO.File]::WriteAllText($tmp,(ConvertTo-Json -Compress -InputObject @{nonce=$nonce;pid=$helper.Id}),[Text.UTF8Encoding]::new($false))
        [IO.File]::Move($tmp,$quit)
        Need (WaitForFile $ack $helper 15) 'Bound owner consent acknowledgement missing.'
        $acknowledgement=Get-Content -LiteralPath $ack -Raw | ConvertFrom-Json
        Need ($acknowledgement.nonce -ceq $nonce -and $acknowledgement.pid -eq $helper.Id -and @($acknowledgement.PSObject.Properties).Count -eq 2 -and !$owner.HasExited -and (Sha $live) -ceq $old[0].sha256) 'Exact cooperative acknowledgement mismatch.'
        Write-Host 'TQ1610_EXACT_1603_OWNER_CONSENT_ACKNOWLEDGED'
    }
    # Only the owned real predecessor window, no force exit in successful route.
    $owner.Refresh()
    Need (!$owner.HasExited -and [M3730ProcessIdentity]::Path($owner.Handle) -ieq $live -and $owner.MainWindowHandle -ne [IntPtr]::Zero) 'Lost owned predecessor before close.'
    Need ($owner.CloseMainWindow() -and $owner.WaitForExit(15000)) 'Owned predecessor failed graceful close; no successful update admitted.'
    Write-Host 'TQ1610_OWNED_PREDECESSOR_GRACEFUL_EXIT_OK'
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $lastObserved=''
    $nextObservation=0.0
    while(!$helper.HasExited -and $watch.Elapsed.TotalSeconds -lt 120){
        if($watch.Elapsed.TotalSeconds -ge $nextObservation){
            $nextObservation=$watch.Elapsed.TotalSeconds+5.0
            try{
                $observed=@(Get-CimInstance Win32_Process -Filter "Name='AuroraFox.exe'" | Where-Object ExecutablePath -IEQ $live | ForEach-Object{
                    $ownedProcess=[Diagnostics.Process]::GetProcessById([int]$_.ProcessId)
                    try{$ownedProcess.Refresh(); "pid=$($ownedProcess.Id);window=$($ownedProcess.MainWindowHandle -ne [IntPtr]::Zero);alive=$(!$ownedProcess.HasExited)"}finally{$ownedProcess.Dispose()}
                }) -join ','
                if($observed -cne $lastObserved){Write-Host "M3590_OWNED_IMAGE_STATE t=$([int]$watch.Elapsed.TotalSeconds) $observed";$lastObserved=$observed}
            }catch{Write-Host 'M3590_OWNED_IMAGE_STATE observation unavailable'}
        }
        Start-Sleep -Milliseconds 250
    }
    Need ($helper.HasExited) 'Actual component helper timed out.'

    if($helper.ExitCode -ne 0) {
        $statusPath=Join-Path $job 'status.json'
        if(Test-Path -LiteralPath $statusPath){Write-Host (Get-Content -LiteralPath $statusPath -Raw)}
        try{WriteStartupEvidence}catch{Write-Host 'M3590_STARTUP_EVIDENCE unavailable'}
        # The helper's stdout/stderr are synthetic-run data. Do not output arbitrary lines.
        foreach($task in @($stdOut,$stdErr)){
            if($task.IsCompleted){
                $outText=$task.GetAwaiter().GetResult()
                Write-Host "M3590_HELPER_OUTPUT_CHARS $($outText.Length)"
                if($outText.Contains('Bound startup proof not verified')){Write-Host 'M3590_HELPER_OUTPUT bound startup proof not verified'}
            }
        }
        throw "Actual component helper exit=$($helper.ExitCode)"
    }
    $status=Get-Content -LiteralPath (Join-Path $job 'status.json') -Raw | ConvertFrom-Json
    Need ($status.nonce -ceq $nonce -and $status.state -ceq 'updated' -and $status.process_id -gt 0) 'No exact successful helper receipt.'
    $candidate=[Diagnostics.Process]::GetProcessById([int]$status.process_id)
    $candidateOwned=(!$candidate.HasExited -and [M3730ProcessIdentity]::Path($candidate.Handle) -ieq $live)
    Need ($candidateOwned -and (Sha $live) -ceq $new[0].sha256) 'Live candidate identity mismatch.'
    $prepared=Join-Path $tx 'prepared.json'; $committed=Join-Path $tx 'committed.json'
    Need ([IO.File]::Exists($prepared) -and [IO.File]::Exists($committed) -and (Sha $prepared) -ceq (Sha $committed)) 'Durable matching prepared and committed claims missing.'
    $bound=[IO.File]::ReadAllText((Join-Path $tx ('r-'+$nonce.Substring(0,32)+'.ok')))
    Need ($bound -ceq "ok|$targetVersion|$nonce|$($candidate.Id)" -and (Sha (Join-Path $tx 'previous.exe')) -ceq $old[0].sha256) 'Candidate-owned bound startup receipt or backup mismatch.'
    $log=Join-Path $profile 'logs/aurora_update.log'
    Need ((Get-Content -LiteralPath $log -Raw).Contains('post-update health marker written after main and autonomy startup')) 'Normal startup coordinator marker missing.'
    Need ((Sha $history) -ceq $pins[0] -and (Sha $settings) -ceq $pins[1] -and (Sha $model) -ceq $pins[2] -and (Sha $engine) -ceq $pins[3] -and (Sha $uninstaller) -ceq $pins[4] -and (Sha $uninstallerExe) -ceq $pins[5] -and (Sha $autonomyPrefs) -ceq $pins[6]) 'Native installation or synthetic profile preservation failed.'
    foreach($rel in $kbPins.Keys){Need ((Sha (Join-Path $profile $rel)) -ceq $kbPins[$rel]) 'Actual synthetic KB/registered source bytes changed during signed upgrade.'}
    Write-Host ('TQ1610_KB_AND_SOURCE_REGISTRY_PRESERVED stage='+$Stage)
    foreach($row in @($d.files)){
        $f=Join-Path $install $row.path
        Need ([IO.File]::Exists($f) -and (Get-Item -LiteralPath $f).Length -eq [long]$row.size -and (Sha $f) -ceq $row.sha256) 'Signed final inventory mismatch.'
        Write-Host ('M3790_ACTUAL_UPDATED_FILE_VERIFIED path='+$row.path+' bytes='+$row.size+' sha256='+$row.sha256)
    }
    $claim=Get-Content -LiteralPath $prepared -Raw | ConvertFrom-Json
    Need (@($claim.PSObject.Properties).Count -eq 8 -and $claim.target -ceq $targetVersion -and $claim.nonce -ceq $nonce -and $claim.live -ieq $live -and $claim.manifest -ceq (Sha $manifest)) 'Committed claim identity mismatch.'
    $specHash=@{};foreach($field in $spec.Keys){$specHash[$field]=$spec[$field]}
    Need ([IO.File]::ReadAllText($committed) -ceq (Get-TrenvoqComponentClaimJson $specHash $live $claim.stage)) 'Full current committed claim mismatch.'
    VerifySignedInput (Join-Path $tx 'signed-input.bin') $manifest $sig
    Need ((Sha (Join-Path $tx 'signed-input.bin')) -ceq (Sha (Join-Path $job 'signed-input.bin'))) 'Current archived signed input differs.'
    if($Stage -ceq 'candidate'){
        $verifiedAfter=VerifyBridgeCommit $false
        Need ($verifiedAfter.qualification.prepared_sha -ceq $bridgeQual.prepared_sha -and @([IO.Directory]::EnumerateDirectories($journalRoot)).Count -eq 1) 'Earlier committed generation not preserved.'
        $selection=Get-Content -LiteralPath (Join-Path $tx 'selection.json') -Raw | ConvertFrom-Json
        Need ($selection.schema -eq 1 -and $selection.generation -eq 1 -and $selection.prior_commit_sha256 -ceq (Get-TrenvoqGenerationRecordHash ([IO.File]::ReadAllText((Join-Path $journalRoot 'committed.json')))) -and $selection.claim -ceq [IO.File]::ReadAllText($committed)) 'Successor selection seal does not bind both commits.'
    }
    # The receipt is written only after native commit, signed inventory and preservation.
    Need (!$candidate.HasExited) 'Candidate exited after committed claim.'
    $candidate.Refresh()
    Need ($candidate.MainWindowHandle -ne [IntPtr]::Zero) 'Candidate has no visible main window handle.'
    [IO.File]::WriteAllText((Join-Path $job 'qualification.json'),(ConvertTo-Json -Compress -Depth 6 ([ordered]@{nonce=$nonce;prepared_sha=(Sha $prepared);tx=$tx;manifest=(Sha $manifest);pid=$candidate.Id;pins=$pins})))
    if($Stage -ceq 'bridge'){Write-Host 'TQ1610_INSTALLED_PUBLISHED_1603_BRIDGE_COMMIT_OK'}else{Write-Host 'TQ1610_INSTALLED_SEQUENTIAL_1600_1603_1610_COMMIT_OK';Write-Host 'M3790_ACTUAL_INSTALLED_HELPER_COMMIT_OK REAL_SIGNED_MODEL_ENGINE_PRESERVED SYNTHETIC_CHAT NO_BUTTON_NO_HTTP NO_INFERENCE'}
} finally {
    # Never stop by process name. Only processes with exact owned path.
    if($helper){StopOwned $helper; $helper.Dispose()}
    if($owner){StopOwned $owner; $owner.Dispose()}
    if($candidate){if($candidateOwned){StopOwned $candidate}; $candidate.Dispose()}
    foreach($p in @(Get-CimInstance Win32_Process | Where-Object ExecutablePath -IEQ $live)) {
        $owned=[Diagnostics.Process]::GetProcessById([int]$p.ProcessId)
        try {if(!$owned.HasExited -and [M3730ProcessIdentity]::Path($owned.Handle) -ieq $live) {StopOwned $owned}} finally {$owned.Dispose()}
    }
    foreach($name in $environment.Keys) {[Environment]::SetEnvironmentVariable($name,$environment[$name],'Process')}
    foreach($name in $createdRules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop}
    # Leave only the owned job/claim for the native uninstall harness. No artifact.
}
