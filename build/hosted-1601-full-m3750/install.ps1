[CmdletBinding()]
param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Prior,[Parameter(Mandatory)][string]$Offer,[Parameter(Mandatory)][string]$Source)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$reason){if(!$ok){throw $reason}}
function Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function PlainFile([string]$p){[IO.File]::Exists($p) -and !((Get-Item -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1602-native-qualification') 'Exact disposable Windows runner required.'
Need ([string]::IsNullOrEmpty($env:UPDATE_KEY_B64)) 'Signing key must not reach installer.'
$expected=[IO.Path]::GetFullPath((Join-Path $env:RUNNER_TEMP 'tq-full-prior-m3750'))
Need ([IO.Path]::GetFullPath($Root) -ieq $expected) 'Unexpected owned directory.'
Need ((Test-Path -LiteralPath $Root -PathType Container) -and !((Get-Item -LiteralPath $Root).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Missing or linked root.'
$manifest=Join-Path $Prior 'update.json'; $sig=Join-Path $Prior 'update.sig'; $pub=Join-Path $Prior 'release_public.pub'
Need ((Sha $manifest) -ceq 'a0f705da786d10f62c82695b7236dc97355b61bbcf00a350035d97c6dda27250' -and (Sha $sig) -ceq 'f7398efe54810c60c0d51e8f890f89939d3ab8b5797faf1c782da79f99d43678' -and (Sha $pub) -ceq '32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36') 'Pinned prior signed inputs mismatch.'
& openssl dgst -sha256 -verify $pub -signature $sig $manifest
Need ($LASTEXITCODE -eq 0) 'Prior signature refused.'
$m=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
Need ($m.version -ceq '1.6.0.0' -and $m.channel -ceq 'stable') 'Wrong prior version.'
$variants=@($m.windows_component_variants)
Need ($variants.Count -gt 0) 'Missing signed descriptor.'
$inventory=@($variants[0].descriptor.files)
$allowed=@('AuroraFox.exe','core_runtime/engine/aurorafox-core.gguf','core_runtime/engine/llama-server.exe')
Need ($inventory.Count -eq $allowed.Count) 'Unexpected descriptor count.'
foreach($name in $allowed){Need (@($inventory | Where-Object path -CEQ $name).Count -eq 1) 'Missing or duplicate signed descriptor path.'}
foreach($v in $variants){
    Need ($v.descriptor.target_commit -ceq '62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647' -and $v.descriptor.target_version -ceq '1.6.0.0') 'Unexpected signed descriptor target.'
    Need ((ConvertTo-Json -Compress -Depth 6 $v.descriptor.files) -ceq (ConvertTo-Json -Compress -Depth 6 $inventory)) 'Conflicting signed inventories.'
}
$setup=Join-Path $Root 'TRENVOQ-1.6.0.0-Windows-Full-Setup.exe'
Need ((PlainFile $setup) -and (Get-Item -LiteralPath $setup).Length -eq 2755667052 -and (Sha $setup) -ceq '9b41b9124daa1c6816265f9d260fe3d03ee629bbf5429cefacfc8e0dd249dc94') 'Exact full setup bytes mismatch.'
$log=Join-Path $Root 'install.log'
$regPath='Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
function ReadRegistration([Microsoft.Win32.RegistryView]$view){
    $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,$view)
    try{
        $key=$base.OpenSubKey($regPath)
        if(!$key){return $null}
        try{
            [pscustomobject]@{Version=[string]$key.GetValue('DisplayVersion');Name=[string]$key.GetValue('DisplayName');Location=[string]$key.GetValue('InstallLocation')}
        }finally{$key.Dispose()}
    }finally{$base.Dispose()}
}
Need (!(ReadRegistration ([Microsoft.Win32.RegistryView]::Registry64)) -and !(ReadRegistration ([Microsoft.Win32.RegistryView]::Registry32))) 'Existing product registration; refuse.'
$knownLocal=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$knownRoaming=[Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
Need ($knownLocal -and $knownRoaming) 'Known folders unavailable.'
# The released installer admits only its native OldRoot/RecoveryRoot, not /DIR overrides.
# Replicate the previously qualified clean invocation; never create or delete a prior journal.
$install=Join-Path $knownLocal 'Programs/AuroraFox'
$alternate=Join-Path $knownLocal 'Programs/TRENVOQ AI'
$managed=Join-Path $knownLocal 'TRENVOQ.ManagedUpdate'
$profile=Join-Path $knownRoaming 'Godot/app_userdata/AuroraFox'
function JournalFor([string]$path){
    $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($path.ToLowerInvariant()))).Substring(0,32).ToLowerInvariant()
    Join-Path (Split-Path -Parent $path) ('.tq-upd-'+$hash)
}
$oldJournal=JournalFor $install; $altJournal=JournalFor $alternate
foreach($p in @($install,$alternate,$managed,$profile,$oldJournal,$altJournal)){
    Need (!(Test-Path -LiteralPath $p)) 'Existing product data or journal; refuse.'
}
foreach($p in @($knownLocal,(Split-Path -Parent $install))){
    if(Test-Path -LiteralPath $p){Need (!((Get-Item -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Linked native parent; refuse.'}
}
Write-Host 'M3760_FRESH_NATIVE_DEFAULT_ROOT_ADMITTED'
function RunOwned([string]$image,[string[]]$arguments,[int]$seconds){
    Need (PlainFile $image) 'Owned executable missing or linked.'
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$image
    $psi.WorkingDirectory=$Root
    $psi.UseShellExecute=$false
    foreach($a in $arguments){$psi.ArgumentList.Add($a)}
    $proc=[Diagnostics.Process]::Start($psi)
    try{
        if(!$proc.WaitForExit($seconds*1000)){$proc.Kill($true);$null=$proc.WaitForExit(15000);throw 'Owned installer timed out.'}
        Need ($proc.ExitCode -eq 0) ('Owned installer exit '+$proc.ExitCode)
    }finally{$proc.Dispose()}
}
# Read only the bounded log produced by our exact public installer in the owned root.
# No production key or credentials are provided to this job. Prefix every line to
# prevent workflow command interpretation; strip control characters and known paths.
function ReportOwnedSetupLog {
    if(!(PlainFile $log)){Write-Host 'M3750_SETUP_LOG_MISSING';return}
    $size=(Get-Item -LiteralPath $log).Length
    Write-Host ('M3750_SETUP_LOG_SIZE='+$size)
    $known=@(
        @($Root,'<OWNED_ROOT>'),
        @($env:GITHUB_WORKSPACE,'<WORKSPACE>'),
        @($env:USERPROFILE,'<PROFILE>'),
        @($env:RUNNER_TEMP,'<RUNNER_TEMP>'),
        @($knownLocal,'<LOCAL_APPDATA>'),
        @($knownRoaming,'<ROAMING_APPDATA>')
    )
    $lines=@(Get-Content -LiteralPath $log -Tail 160)
    $selected=@($lines | Where-Object {$_ -match '(?i)error|failed|cannot|unable|abort|cancel|prepar|restart|disk|space|message box|require|exception|exit code|terminat|locked|in use|close application|warning'})
    if($selected.Count -eq 0){$selected=@($lines | Select-Object -Last 15)}
    foreach($line in @($selected | Select-Object -Last 60)){
        $safe=[string]$line
        foreach($pair in $known){if($pair[0]){$safe=$safe -replace [regex]::Escape([string]$pair[0]),[string]$pair[1]}}
        $safe=$safe -replace '[\x00-\x1F\x7F]','?'
        $safe=$safe -replace '(?i)(token|password|secret|authorization|apikey)\s*[:=]\s*\S+','$1=<REDACTED>'
        if($safe.Length -gt 500){$safe=$safe.Substring(0,500)}
        Write-Host ('M3750_SETUP_LOG '+$safe)
    }
}
foreach($volume in (@([IO.Path]::GetPathRoot($Root),[IO.Path]::GetPathRoot($env:TEMP)) | Select-Object -Unique)){
    $drive=[IO.DriveInfo]::new($volume)
    Need ($drive.IsReady) 'Installer volume not ready.'
    Write-Host ('M3750_VOLUME_FREE_BYTES volume='+$drive.Name+' bytes='+$drive.AvailableFreeSpace)
}
function RegisteredName {
    param([string]$name)
    # The exact published package was built by Inno Setup 6.7.1.
    # Its defaults localize AppVerName using the English/Russian NameAndVersion message.
    return (@('TRENVOQ AI','TRENVOQ AI 1.6.0.0','TRENVOQ AI version 1.6.0.0','TRENVOQ AI, версия 1.6.0.0') -ccontains $name)
}
$installed=$false
try{
    RunOwned $setup @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS',('/LOG='+$log)) 1800
    $installed=$true
    $r=ReadRegistration ([Microsoft.Win32.RegistryView]::Registry64)
    $present=($null -ne $r)
    $versionOk=$present -and $r.Version -ceq '1.6.0.0'
    $nameOk=$present -and (RegisteredName $r.Name)
    $rootOk=$present -and $r.Location -and [IO.Path]::GetFullPath($r.Location).TrimEnd('\') -ieq $install.TrimEnd('\')
    Write-Host ('M3780_REGISTRATION_CHECK present='+$present+' version_exact='+$versionOk+' name_exact='+$nameOk+' root_exact='+$rootOk)
    if($present){
        # The value comes only from the fixed public product registry key populated by
        # our pinned installer on the disposable runner. No arbitrary registry values.
        if($r.Name.Length -le 80 -and $r.Name -cmatch '^TRENVOQ AI[ ,().0-9A-Za-zА-Яа-яЁё-]*$'){
            Write-Host ('M3780_PUBLIC_PRODUCT_DISPLAY_NAME='+$r.Name)
        }else{
            $nameHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes([string]$r.Name))).ToLowerInvariant()
            Write-Host ('M3780_UNKNOWN_DISPLAY_NAME length='+$r.Name.Length+' sha256='+$nameHash)
        }
    }
    Need ($present -and $versionOk -and $nameOk -and $rootOk) 'Actual install registration mismatch.'
    foreach($f in $inventory){
        $p=Join-Path $install $f.path
        Need ((PlainFile $p) -and (Get-Item -LiteralPath $p).Length -eq [long]$f.size -and (Sha $p) -ceq $f.sha256) ('Actual installed signed file mismatch: '+$f.path)
        Write-Host ('M3750_ACTUAL_INSTALLED_FILE_VERIFIED path='+$f.path+' bytes='+$f.size+' sha256='+$f.sha256)
    }
    Need ((PlainFile (Join-Path $install 'unins000.exe')) -and (PlainFile (Join-Path $install 'unins000.dat'))) 'Native uninstaller missing.'
    foreach($p in @($alternate,$managed,$oldJournal,$altJournal)){Need (!(Test-Path -LiteralPath $p)) 'Unexpected recovery root or update journal after fresh install.'}
    Write-Host 'M3760_NATIVE_DEFAULT_INSTALL_ROOT_AND_CLEAN_TRANSACTIONS_OK'
    Write-Host 'M3750_ACTUAL_PRIOR_INSTALL_OK SIGNED_INVENTORY_VERIFIED NO_APP_START NO_CURRENT_INSTALL'
    # Separate PowerShell processes preserve exact native type/lease boundaries.
    $handoff=Join-Path $PSScriptRoot '../hosted-1601-m3600/installed-handoff.ps1'
    & pwsh -NoLogo -NoProfile -NonInteractive -File $handoff -Offer $Offer -Source $Source -Install $install -Root $Root -Profile $profile -Stage bridge
    Need ($LASTEXITCODE -eq 0) 'Actual published 1600 to 1601 update failed.'
    & pwsh -NoLogo -NoProfile -NonInteractive -File $handoff -Offer $Offer -Source $Source -Install $install -Root $Root -Profile $profile -Stage candidate
    Need ($LASTEXITCODE -eq 0) 'Actual installed 1601 to 1602 update failed.' 
    # Real installed local model from the exact current signed version; separate STA worker.
    & pwsh -NoLogo -NoProfile -NonInteractive -STA -File (Join-Path $PSScriptRoot 'pilot.ps1') -Offer $Offer -Source $Source -Install $install -Root $Root -Profile $profile
    Need ($LASTEXITCODE -eq 0) 'Real installed model chat pilot failed.'
    Write-Host 'M3800_NATIVE_PILOT_EXIT_OK'
}catch{
    $failure=$_
    try{ReportOwnedSetupLog}catch{Write-Host 'M3750_SETUP_LOG_REPORT_FAILED'}
    throw $failure
}finally{
    # Never invoke an uninstaller from an unverified registration/location or an arbitrary path.
    $r=ReadRegistration ([Microsoft.Win32.RegistryView]::Registry64)
    if($r -and $r.Location -and [IO.Path]::GetFullPath($r.Location).TrimEnd('\') -ieq $install.TrimEnd('\') -and (PlainFile (Join-Path $install 'unins000.exe'))){
        RunOwned (Join-Path $install 'unins000.exe') @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART') 300
        Need (!(ReadRegistration ([Microsoft.Win32.RegistryView]::Registry64)) -and !(ReadRegistration ([Microsoft.Win32.RegistryView]::Registry32))) 'Owned registration not removed.'
        foreach($p in @($managed,$altJournal)){Need (!(Test-Path -LiteralPath $p)) 'Unexpected unrelated recovery data after uninstall.'}
        if(Test-Path -LiteralPath $oldJournal){
            # Preserve both committed generations; absence of either receipt is a
            # qualification failure, never an instruction to delete the journal.
            $nextJournal=Join-Path $oldJournal 'generation-0001'
            $pair=@(
                @{receipt=(Join-Path $Root 'installed-bridge/qualification.json');journal=$oldJournal;target='1.6.0.1'},
                @{receipt=(Join-Path $Root 'installed-handoff/qualification.json');journal=$nextJournal;target='1.6.0.2'}
            )
            foreach($item in $pair){
                $qualification=$item.receipt
                Need (PlainFile $qualification) 'Unverified native journal left after uninstall; preserve.'
                $qual=Get-Content -LiteralPath $qualification -Raw | ConvertFrom-Json
                $prepared=Join-Path $item.journal 'prepared.json';$committed=Join-Path $item.journal 'committed.json'
                Need ($qual.tx -ieq $item.journal -and $qual.nonce -cmatch '^[a-f0-9]{64}$' -and (PlainFile $prepared) -and (PlainFile $committed) -and (Sha $prepared) -ceq $qual.prepared_sha -and (Sha $committed) -ceq $qual.prepared_sha) 'Unrecognized committed native journal; preserve.'
                $claim=Get-Content -LiteralPath $committed -Raw | ConvertFrom-Json
                Need ($claim.target -ceq $item.target -and $claim.nonce -ceq $qual.nonce -and $claim.manifest -ceq $qual.manifest -and (PlainFile (Join-Path $item.journal 'previous.exe')) -and (PlainFile (Join-Path $item.journal ('r-'+$qual.nonce.Substring(0,32)+'.ok')))) 'Incomplete retained generation; preserve.'
                Need ([IO.File]::ReadAllText((Join-Path $item.journal ('r-'+$qual.nonce.Substring(0,32)+'.ok'))) -ceq "ok|$($item.target)|$($qual.nonce)|$($qual.pid)") 'Retained receipt mismatch.'
                $backup=Join-Path $item.journal 'previous.exe'
                Need ($claim.old -ceq "$((Get-Item -LiteralPath $backup).Length):$(Sha $backup)") 'Retained backup mismatch.'
            }
            Need (PlainFile (Join-Path $nextJournal 'selection.json')) 'Missing retained generation selection.'
            # Do not delete the product's committed journal. Runner disposal is the isolation boundary.
            Write-Host 'M3790_COMMITTED_NATIVE_JOURNAL_RETAINED_AFTER_UNINSTALL'
        }else{Write-Host 'M3790_NATIVE_JOURNAL_REMOVED_BY_UNINSTALL'}
        Write-Host 'M3750_ACTUAL_PRIOR_UNINSTALL_OK'
    }elseif($installed){throw 'Owned uninstall not safely admitted.'}
}
