# Local acquisition chain for exact 1510/1511/1512 native qualification. Template only.
# Dot-source ONLY after frozen script hash and reviewed asset-pin metadata. Function returns no authority.
function Install-Tq1600LegacyBase {
 [CmdletBinding()]
 param(
  [Parameter(Mandatory)][ValidateSet('1.5.1.0','1.5.1.1','1.5.1.2')][string]$BaseVersion,
  [Parameter(Mandatory)][string]$InputDir,
  [Parameter(Mandatory)][string]$PinsPath,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$PinsSha,
  [Parameter(Mandatory)][string]$VerifiedPriorManifest,
  [Parameter(Mandatory)][string]$VerifiedPriorSignature,
  [Parameter(Mandatory)][string]$PublicKey
 )
 $ErrorActionPreference='Stop'
 function LCNeed([bool]$ok,[string]$why){if(-not $ok){throw $why}}
 function LCHash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
 function LCPin([string]$p,[long]$bytes,[string]$hash){$f=Get-Item -LiteralPath $p;LCNeed ((-not $f.PSIsContainer) -and -not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $f.Length -eq $bytes -and (LCHash $p) -ceq $hash) ('Legacy asset/file pin failed: '+$f.Name)}
 function LCPE([string]$p){$v=[Diagnostics.FileVersionInfo]::GetVersionInfo($p);return ('{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart)}
 LCNeed ($IsWindows -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-maintenance-qualification') 'Exact disposable Windows workflow required'
 $runner=(Resolve-Path $env:RUNNER_TEMP).Path.TrimEnd('\')
 $inputRoot=(Resolve-Path -LiteralPath $InputDir).Path
 LCNeed ($inputRoot.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase)) 'Acquired assets must be under runner temp'
 LCNeed ((LCHash $PinsPath) -ceq $PinsSha) 'Frozen legacy asset pin document mismatch'
 $pins=Get-Content -Raw -LiteralPath $PinsPath|ConvertFrom-Json
 $expected=@{
   'part00'=@('v1.5.0.5','a189adee77d2ef9ef4e0dfb43d719f939847e80bd5aae4463dc95dd54ecca635')
   'part01'=@('v1.5.0.5','1d592004abbe055e3fb2c97e7538c9e14f1b8b0a5d8ea2643325370ab8dbe0b4')
   'sums'=@('v1.5.0.5','4ee9bcad635361d5054173ee30b5facfc8a511bf07b16cd5f45e902d1cfe1302')
   'maint1510'=@('v1.5.1.0','a67fa59882d9f742b64131460120a7111432da48410d83df9733f3538442bafb')
   'maint1511'=@('v1.5.1.1','d7dd9d69ea7a1ed1fdcbc761a198dcfb1815381e29781810f0db86b4e1ef306a')
   'maint1512'=@('v1.5.1.2','69a3127ad06f0936637fd5fa2ff0917a15b8f4f9a8bd595427d0733ecc3ba3ef')
 }
 $required=@('part00','part01','sums','maint1510')
 if($BaseVersion -ne '1.5.1.0'){$required+= 'maint1511'}
 if($BaseVersion -eq '1.5.1.2'){$required+= 'maint1512'}
 $assets=@($pins.assets)
 LCNeed ($assets.Count -eq 6 -and @($assets|ForEach-Object{$_.role}|Sort-Object -Unique).Count -eq 6 -and @($assets|ForEach-Object{$_.asset_id}|Sort-Object -Unique).Count -eq 6) 'Expected exact six independently reviewed asset pins'
 $map=@{}
 foreach($a in $assets){
   LCNeed ($expected.ContainsKey($a.role) -and $a.tag -ceq $expected[$a.role][0] -and $a.sha256 -ceq $expected[$a.role][1] -and ($a.asset_id -is [long] -or $a.asset_id -is [int])) 'Legacy pin role/tag/hash/id invalid'
   LCNeed (($a.release_id -is [long] -or $a.release_id -is [int]) -and ($a.size -is [long] -or $a.size -is [int]) -and $a.asset_id -gt 0 -and $a.release_id -gt 0 -and $a.size -gt 0 -and $a.size -le 2147483648 -and $a.name -cmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]{1,160}$') 'Legacy asset actual ID/name/size required'
   if($a.role -cmatch '^maint(151[012])$'){
    $v=$a.tag.Substring(1)
    LCNeed ($a.name -ceq ('TRENVOQ-'+$v+'-Windows-Maintenance.exe') -and $a.size -le 70000000) 'Maintenance input name or size mismatched'
   }
   $map[$a.role]=$a
 }
 LCNeed ($map.part00.release_id -eq $map.part01.release_id -and $map.part00.release_id -eq $map.sums.release_id -and @($assets|ForEach-Object{$_.release_id}|Sort-Object -Unique).Count -eq 4 -and @($assets|ForEach-Object{$_.name}|Sort-Object -Unique).Count -eq 6) 'Release/asset identity collision'
 # Metadata files previously acquired from exact GitHub API by workflow; independently check them again.
 foreach($role in $required){
   $a=$map[$role];$m=Get-Content -Raw -LiteralPath (Join-Path $inputRoot ($role+'.asset.json'))|ConvertFrom-Json
   $r=Get-Content -Raw -LiteralPath (Join-Path $inputRoot ($role+'.release.json'))|ConvertFrom-Json
   LCNeed ($r.id -eq $a.release_id -and $r.tag_name -ceq $a.tag -and $r.draft -eq $false -and $r.prerelease -eq $false) 'Actual release metadata mismatch'
   $listed=@($r.assets|Where-Object id -EQ $a.asset_id)
   LCNeed ($listed.Count -eq 1 -and $listed[0].name -ceq $a.name -and $listed[0].size -eq $a.size -and $listed[0].digest -ceq ('sha256:'+$a.sha256) -and $listed[0].state -ceq 'uploaded') 'Release asset metadata mismatch'
   LCNeed ($m.id -eq $a.asset_id -and $m.name -ceq $a.name -and $m.size -eq $a.size -and $m.digest -ceq ('sha256:'+$a.sha256) -and $m.state -ceq 'uploaded') 'Exact asset metadata mismatch'
   LCPin (Join-Path $inputRoot $a.name) $a.size $a.sha256
 }
 # Prior old release RSA exact and signed inventory lineage.
 LCPin $VerifiedPriorManifest 12033 '75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377'
 LCPin $VerifiedPriorSignature 512 'bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e'
 LCNeed ((LCHash $PublicKey) -ceq '32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36') 'Unexpected public key'
 $openssl=(Get-Command openssl.exe -ErrorAction Stop).Source
 & $openssl dgst -sha256 -verify $PublicKey -signature $VerifiedPriorSignature $VerifiedPriorManifest | Out-Host
 LCNeed ($LASTEXITCODE -eq 0) 'Prior release signature invalid'
 $prior=Get-Content -Raw -LiteralPath $VerifiedPriorManifest|ConvertFrom-Json
 $recipes=@($prior.windows_components)+@($prior.windows_component_variants)
 LCNeed ($prior.version -ceq '1.5.1.5' -and $prior.channel -ceq 'stable' -and $recipes.Count -eq 5) 'Prior signed inventory invalid'
 $versions=@('1.5.1.0','1.5.1.1','1.5.1.2')
 $exePins=@{
   '1.5.1.0'=@(107715992L,'8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185')
   '1.5.1.1'=@(107720480L,'8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99')
   '1.5.1.2'=@(107724088L,'afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254')
 }
 foreach($v in $versions){
   $r=@($recipes|Where-Object {$_.descriptor.base_version -ceq $v})
   LCNeed ($r.Count -eq 1 -and $r[0].descriptor.target_version -ceq '1.5.1.5' -and $r[0].descriptor.target_commit -ceq 'a4b180325ca82b3d4d18bcf3dd6344ebd750c913') 'Exact historical recipe absent'
   $f=@($r[0].base_files|Where-Object path -CEQ 'AuroraFox.exe')
   LCNeed ($f.Count -eq 1 -and $f[0].size -eq $exePins[$v][0] -and $f[0].sha256 -ceq $exePins[$v][1]) 'Historical signed EXE pin mismatch'
 }
 # Strictly reconstruct existing 1505 full installer; never run published Join script.
 $sums=@(Get-Content -LiteralPath (Join-Path $inputRoot $map.sums.name))
 LCNeed ($sums.Count -eq 3) 'Expected exact three checksum rows'
 $entries=@()
 foreach($line in $sums){LCNeed ($line -cmatch '^([0-9a-f]{64})  ([A-Za-z0-9_][A-Za-z0-9_.-]{1,160})$') 'Checksum line invalid';$entries+=@([pscustomobject]@{sha=$Matches[1];name=$Matches[2]})}
 $fullSha='e7bf6d262aab6ad72765df5a7bf30fea5631a160419a31f966cecaa062fa193e'
 LCNeed ($entries[0].sha -ceq $fullSha -and $entries[0].name -ceq $pins.full_setup.name -and $entries[0].name -cmatch '^[-A-Za-z0-9_.]+\.exe$' -and $pins.full_setup.sha256 -ceq $fullSha -and $pins.full_setup.size -eq ($map.part00.size+$map.part01.size)) 'Full setup historical pin or sum wrong'
 LCNeed ($entries[1].sha -ceq $map.part00.sha256 -and $entries[1].name -ceq $map.part00.name -and $entries[2].sha -ceq $map.part01.sha256 -and $entries[2].name -ceq $map.part01.name) 'Checksum part order mismatch'
 $full=Join-Path $inputRoot $pins.full_setup.name
 LCNeed (-not(Test-Path -LiteralPath $full)) 'Pre-existing assembled full setup'
 $output=[IO.File]::Open($full,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
 try{foreach($role in @('part00','part01')){$stream=[IO.File]::OpenRead((Join-Path $inputRoot $map[$role].name));try{$stream.CopyTo($output)}finally{$stream.Dispose()}}}finally{$output.Dispose()}
 LCPin $full $pins.full_setup.size $fullSha
 $local=[Environment]::GetFolderPath('LocalApplicationData');$roaming=[Environment]::GetFolderPath('ApplicationData')
 LCNeed ($local -ieq $env:LOCALAPPDATA -and $roaming -ieq $env:APPDATA) 'Real known folders required'
 $install=Join-Path $local 'Programs/AuroraFox';$alt=Join-Path $local 'Programs/TRENVOQ AI';$profile=Join-Path $roaming 'Godot/app_userdata/AuroraFox'
 $managed=Join-Path $local 'TRENVOQ.ManagedUpdate';$reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
 foreach($p in @($install,$alt,$profile,$managed,$reg)){LCNeed (-not(Test-Path -LiteralPath $p)) 'Clean disposable install/profile required'}
 $installArgs=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS')
 LCNeed ((Invoke-AuroraBoundedProcess -FilePath $full -ArgumentList $installArgs -Phase 'actual-1505-install' -TimeoutSeconds 1200) -eq 0) '1505 genuine full install failed'
 LCNeed ((Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\') -ieq $install) 'Installer-created registration mismatch'
 $exe=Join-Path $install 'AuroraFox.exe';$model=Join-Path $install 'core_runtime/engine/aurorafox-core.gguf';$engine=Join-Path $install 'core_runtime/engine/llama-server.exe'
 $priorSha='3bb536dc6be8c0544b371221fee59edbc6fe19fcf9ebe8c36371b3bbe8ec8ebe'
 LCNeed ((LCHash $exe) -ceq $priorSha -and (LCPE $exe) -ceq '1.5.0.5') 'Original 1505 exact EXE mismatch'
 $modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5';$engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
 LCPin $model 1282439264 $modelSha;LCPin $engine 10240 $engineSha
 $unins=@(Get-ChildItem -LiteralPath $install -File -Filter 'unins*.exe');LCNeed ($unins.Count -eq 1) 'Expected genuine uninstaller';$uninsSha=LCHash $unins[0].FullName
 [void][IO.Directory]::CreateDirectory($profile)
 $chat=Join-Path $profile 'aurorafox_chats.json'
 $fixture=@{active_chat_id='q1600-synthetic';chats=@(@{id='q1600-synthetic';title='Synthetic qualification';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
 Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
 $update=Join-Path $profile 'aurora_update_settings.json';$voice=Join-Path $profile 'aurora_voice_settings.json'
 Set-Content -LiteralPath $update -Value '{"auto_check":false,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
 Set-Content -LiteralPath $voice -Value '{"enabled":false,"auto_speak":false,"startup_greeting":false,"mic_mode":"off"}' -Encoding utf8NoBOM
 $previous='1.5.0.5'
 foreach($v in $versions){
   $role='maint'+$v.Replace('.','').Substring(0,4)
   # Numeric version 1.5.1.0 maps to maint1510 etc.
   $a=$map[$role];LCNeed ($null -ne $a) 'Missing exact maintenance role'
   $backup=Join-Path $local ('TRENVOQ-'+$previous+'-before-'+$v+'.exe')
   LCNeed (-not(Test-Path -LiteralPath $backup)) 'Unexpected existing backup'
   LCNeed ((LCHash $exe) -ceq $priorSha -and (LCPE $exe) -ceq $previous) 'Maintenance predecessor no longer exact'
   $before=@{chat=(LCHash $chat);update=(LCHash $update);voice=(LCHash $voice)}
   LCNeed ((Invoke-AuroraBoundedProcess -FilePath (Join-Path $inputRoot $a.name) -ArgumentList $installArgs -Phase ('actual-maintenance-'+$v) -TimeoutSeconds 600) -eq 0) 'Maintenance install failed'
   LCPin $exe $exePins[$v][0] $exePins[$v][1];LCNeed ((LCPE $exe) -ceq $v) 'Actual installed PE version mismatch'
   LCNeed ((LCHash $backup) -ceq $priorSha) 'Real maintenance backup missing/wrong'
   LCPin $model 1282439264 $modelSha;LCPin $engine 10240 $engineSha
   LCNeed ((LCHash $unins[0].FullName) -ceq $uninsSha -and (Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\') -ieq $install) 'Genuine root/uninstaller changed'
   LCNeed ((LCHash $chat) -ceq $before.chat -and (LCHash $update) -ceq $before.update -and (LCHash $voice) -ceq $before.voice) 'Maintenance touched synthetic data unexpectedly'
   Write-Host "PRIVATE_LEGACY_BASE_ACQUIRED version=$v exact_backup=true exact_model_engine_chat=true actual_installer=true registry_unmodified=true"
   $priorSha=$exePins[$v][1];$previous=$v
   if($v -ceq $BaseVersion){break}
 }
 LCNeed ((LCPE $exe) -ceq $BaseVersion -and -not(Test-Path -LiteralPath $managed)) 'Acquired base version or managed state mismatch'
 # Final clean base verification: no component prepared/committed journal.
 $id=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($install.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant()
 LCNeed (-not(Test-Path -LiteralPath (Join-Path (Split-Path -Parent $install) ('.tq-upd-'+$id)))) 'Unexpected component journal'
 return $install
}
