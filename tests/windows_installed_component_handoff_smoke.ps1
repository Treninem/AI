[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SetupPath,[Parameter(Mandatory=$true)][string]$TargetExe,[string]$GoldenHelpers,[switch]$ExpectStartupFailure)
$ErrorActionPreference='Stop'
if ($env:OS -ne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'Isolated GitHub Windows runner only.' }
$root=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
$setup=[IO.Path]::GetFullPath($SetupPath)
$target=[IO.Path]::GetFullPath($TargetExe)
foreach ($p in @($setup,$target)) {
    if (-not $p.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { throw 'Expected temporary runner-owned input.' }
}
$setupSha='a851442218a0ef0aa471e7f60f5df950a8887407d0ca335ecb2c36f875fabc91'
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
if ((Get-FileHash -LiteralPath $setup).Hash.ToLowerInvariant() -cne $setupSha) { throw 'Installer is not the verified exact setup candidate.' }
. (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
$sourceUpdate=Join-Path $PSScriptRoot '..\update'
if ($ExpectStartupFailure -and -not $GoldenHelpers) { throw 'Negative startup rehearsal requires pinned Golden source files.' }
if ($GoldenHelpers) {
    $sourceUpdate=[IO.Path]::GetFullPath($GoldenHelpers)
    if (-not $sourceUpdate.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Golden sources must be in runner scratch.' }
    $expected=@{
        'windows_component_apply_job.ps1'='ad50ce3a8d7af197ee4436d0671ee8dcf876e66d'
        'windows_component_replace.ps1'='5cdb5dedca7d5e52855bdf07917c77e5ccab16fd'
        'windows_component_inventory.ps1'='f8a83240faadf5b6150ad476b0f703dfa3b0e6b7'
        'windows_component_stage.ps1'='edfbc892a6e1fdfb13184b22f4fa4ceda63743e1'
    }
    foreach ($n in $expected.Keys) {
        $leaf=Get-Item -LiteralPath (Join-Path $sourceUpdate $n)
        if (($leaf.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $leaf.PSIsContainer -or
            (& git hash-object --no-filters $leaf.FullName).Trim() -cne $expected[$n]) { throw "Golden source check failed: $n" }
    }
}
. (Join-Path $sourceUpdate 'windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
$native=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$here=Join-Path $root ('TQ '+[Guid]::NewGuid().ToString('N'))
$install=Join-Path $here 'app'
$job=Join-Path $here 'job'
$app=Join-Path $install 'AuroraFox.exe'
$archive=Join-Path $job 'overlay.zip'
$model=Join-Path $install 'core_runtime\engine\aurorafox-core.gguf'
$profile=Join-Path $here 'data'
$oldAppData=$env:APPDATA
$oldMode=$env:AURORAFOX_INSTALLED_SMOKE_MODE
$old=$null; $helper=$null; $candidate=$null; $restored=$null; $rule=$null; $made=$false; $key=$null
$quote=[char]34
function LowerHash([string]$Path) { (Get-FileHash -LiteralPath $Path).Hash.ToLowerInvariant() }
try {
    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($here)
    $made=$true
    New-Item -ItemType Directory -Path $job,$profile | Out-Null
    $env:APPDATA=$profile
    $env:AURORAFOX_INSTALLED_SMOKE_MODE=$null
    $userData=Join-Path $profile 'Godot\app_userdata\AuroraFox'
    New-Item -ItemType Directory -Force -Path $userData | Out-Null
    [IO.File]::WriteAllText((Join-Path $userData 'aurora_update_settings.json'),'{"auto_check":false,"auto_download":false,"auto_apply":false}')
    $installLog=Join-Path $here 'install.log'
    $arg1='/DIR='+$quote+$install+$quote
    $arg2='/LOG='+$quote+$installLog+$quote
    $code=Invoke-AuroraBoundedProcess -FilePath $setup -ArgumentList @('/SP-','/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',$arg1,$arg2) -Phase 'actual-component-handoff-install' -TimeoutSeconds 1200
    if ($code -notin @(0,3010) -or -not (Test-Path -LiteralPath $app -PathType Leaf)) { throw "Verified installer failed in fixture: $code" }
    $uninstaller=Get-ChildItem -LiteralPath $install -Filter 'unins*.exe' | Select-Object -First 1
    if (-not $uninstaller -or (LowerHash $model) -cne $modelSha) { throw 'Unexpected installed model or uninstall entry.' }
    $uninstallSha=LowerHash $uninstaller.FullName
    $oldHash=LowerHash $app
    $nextHash=LowerHash $target
    if ($oldHash -ceq $nextHash) { throw 'Expected a different actual Godot executable.' }
    $zip=[IO.Compression.ZipFile]::Open($archive,[IO.Compression.ZipArchiveMode]::Create)
    try { $null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$target,'AuroraFox.exe') } finally { $zip.Dispose() }
    $zipSha=LowerHash $archive
    $zipLen=(Get-Item -LiteralPath $archive).Length
    $nonce=[Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N')
    # Ephemeral test trust. This does not claim verification of a production feed.
    $fixture=[ordered]@{scope='private-native-handoff-test';from='1.5.0.4';to='1.5.0.5';old=$oldHash;next=$nextHash;bytes=$zipLen;overlay=$zipSha;model=$modelSha}
    $body=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -Compress -InputObject $fixture))
    $key=[Security.Cryptography.RSA]::Create(2048)
    $hashAlgorithm=[Security.Cryptography.HashAlgorithmName]::SHA256
    $padding=[Security.Cryptography.RSASignaturePadding]::Pkcs1
    $signature=$key.SignData($body,$hashAlgorithm,$padding)
    if (-not $key.VerifyData($body,$signature,$hashAlgorithm,$padding)) { throw 'Fixture signature did not verify.' }
    $tampered=[byte[]]$body.Clone()
    $tampered[0]=$tampered[0] -bxor 1
    if ($key.VerifyData($tampered,$signature,$hashAlgorithm,$padding)) { throw 'Modified fixture unexpectedly verified.' }
    [byte[]]$bin=[BitConverter]::GetBytes([uint32]$body.Length)+[BitConverter]::GetBytes([uint32]$signature.Length)+$body+$signature
    [IO.File]::WriteAllBytes((Join-Path $job 'signed-input.bin'), $bin)
    $manifest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($body)).ToLowerInvariant()
    $spec=@{
        manifest_sha256=$manifest;old_sha256=$oldHash;new_sha256=$nextHash;nonce=$nonce
        old_bytes=(Get-Item -LiteralPath $app).Length;new_bytes=(Get-Item -LiteralPath $target).Length
        base_version='1.5.0.4';target_version='1.5.0.5'
    }
    $request=@{job_nonce=$nonce;package_sha256=$zipSha;package_bytes=$zipLen;spec=$spec}
    [IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 4 -InputObject $request))
    foreach ($s in @('windows_component_apply_job.ps1','windows_component_inventory.ps1','windows_component_stage.ps1','windows_component_replace.ps1')) {
        Copy-Item -LiteralPath (Join-Path $sourceUpdate $s) -Destination $job
    }
    $helperPath=Join-Path $job 'windows_component_apply_job.ps1'
    $helperText=[IO.File]::ReadAllText($helperPath)
    $line='$childArgs = @(''--'',''--trenvoq-component-ready'','
    if ($helperText.IndexOf($line,[StringComparison]::Ordinal) -lt 0) { throw 'Exact helper test launch anchor is missing.' }
    # Modify only this disposable helper copy, never either actual app binary.
    $testHelper=$helperText.Replace($line,'$childArgs = @(''--headless'',''--'',''--trenvoq-component-ready'',')
    $oldLaunch='Start-Process -FilePath $restored.executable -WorkingDirectory $install'
    if ($testHelper.IndexOf($oldLaunch,[StringComparison]::Ordinal) -lt 0) { throw 'Exact helper test rollback launch anchor is missing.' }
    $testHelper=$testHelper.Replace($oldLaunch,$oldLaunch+' -ArgumentList @(''--headless'',''--quit-after'',''180'')')
    if ($ExpectStartupFailure) {
        # Allow the same image to start, but omit the product receipt arguments.
        # The real Golden helper must refuse commit and restore exact 04.
        $launch='Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList $childArgs'
        if ($testHelper.IndexOf($launch,[StringComparison]::Ordinal) -lt 0) { throw 'Expected negative-control launch point not found.' }
        $testHelper=$testHelper.Replace($launch,($launch.Replace('$childArgs',"@('--headless')")))
        $testHelper=$testHelper.Replace(" -ArgumentList @('--headless','--quit-after','180')"," -ArgumentList @('--headless')")
    }
    [IO.File]::WriteAllText($helperPath,$testHelper,[Text.UTF8Encoding]::new($false))
    $oldOut=Join-Path $here 'old.stdout.txt'
    $oldErr=Join-Path $here 'old.stderr.txt'
    if ($GoldenHelpers) {
        $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore)
        if ($profiles.Count -ne 3 -or @($profiles | Where-Object { [string]$_.Enabled -cne 'True' }).Count) { throw 'Enabled firewall required' }
        $rule='TQ-Golden-Rehearsal-'+[Guid]::NewGuid().ToString('N')
        $null=New-NetFirewallRule -Name $rule -DisplayName $rule -PolicyStore PersistentStore -Direction Outbound -Action Block -Profile Any -Enabled True -Program $app
        $active=Get-NetFirewallRule -Name $rule -PolicyStore ActiveStore
        $filter=Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $active
        if ($active.Enabled -ne 'True' -or $active.Direction -ne 'Outbound' -or $active.Action -ne 'Block' -or $filter.Program -ine $app) { throw 'Exact installed image firewall rule not active' }
    }
    $old=Start-Process -FilePath $app -WorkingDirectory $install -ArgumentList @('--headless') -PassThru -RedirectStandardOutput $oldOut -RedirectStandardError $oldErr
    $null=$old.Handle
    $hOut=Join-Path $here 'helper.stdout.txt'
    $hErr=Join-Path $here 'helper.stderr.txt'
    $nativeArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',($quote+$helperPath+$quote),'-InstallRoot',($quote+$install+$quote),'-ParentPid',[string]$old.Id,'-JobNonce',$nonce)
    # A Windows PowerShell 5.1 child must not import PowerShell 7 modules
    # from its parent CI host. Keep all ACL checks and use the native modules.
    $parentModulePath=$env:PSModulePath
    try {
        $env:PSModulePath=Join-Path (Split-Path -Parent $native) 'Modules'
        $helper=Start-Process -FilePath $native -ArgumentList $nativeArgs -PassThru -RedirectStandardOutput $hOut -RedirectStandardError $hErr
    } finally { $env:PSModulePath=$parentModulePath }
    $null=$helper.Handle
    $ready=Join-Path $job 'ready-to-quit.json'
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while ($timer.ElapsedMilliseconds -lt 60000 -and -not $helper.HasExited -and -not (Test-Path -LiteralPath $ready)) { Start-Sleep -Milliseconds 100 }
    if (-not (Test-Path -LiteralPath $ready -PathType Leaf) -or $old.HasExited -or (LowerHash $app) -cne $oldHash) { throw 'Expected proof before stopping the test-owned app.' }
    [IO.File]::WriteAllText((Join-Path $job 'owner-quit.tmp'),(ConvertTo-Json -Compress -InputObject @{nonce=$nonce;pid=$helper.Id}))
    [IO.File]::Move((Join-Path $job 'owner-quit.tmp'),(Join-Path $job 'owner-quit.json'))
    $timer.Restart()
    while ($timer.ElapsedMilliseconds -lt 10000 -and -not $helper.HasExited -and -not (Test-Path -LiteralPath (Join-Path $job 'owner-ack.json'))) { Start-Sleep -Milliseconds 100 }
    if (-not (Test-Path -LiteralPath (Join-Path $job 'owner-ack.json'))) { throw 'Missing owner consent acknowledgment.' }
    $old.Kill()
    if (-not $old.WaitForExit(10000) -or -not $helper.WaitForExit(60000)) { throw 'Installed handoff did not settle.' }
    $statusPath=Join-Path $job 'status.json'
    if (-not (Test-Path -LiteralPath $statusPath -PathType Leaf)) { throw 'Updater did not write a committed status.' }
    $status=[IO.File]::ReadAllText($statusPath) | ConvertFrom-Json
    if ($ExpectStartupFailure) {
        if ($status.nonce -cne $nonce -or $status.state -cne 'failed' -or $helper.ExitCode -eq 0 -or
            (LowerHash $app) -cne $oldHash -or (LowerHash $model) -cne $modelSha) { throw 'Missing verified rollback after deliberately absent startup receipt.' }
        $back=@(Get-Process -Name AuroraFox -ErrorAction SilentlyContinue | Where-Object {
            try { $_.Id -ne $old.Id -and -not $_.HasExited -and $_.MainModule.FileName -ieq $app } catch { $false }
        })
        if ($back.Count -ne 1) { throw 'Expected exactly one restarted process from the private 04 path.' }
        $restored=$back[0]
        if ((LowerHash $uninstaller.FullName) -cne $uninstallSha) { throw 'Rollback touched unrelated installed files.' }
        Write-Output 'TRENVOQ_EXACT04_BRIDGE_ROLLBACK_OK exact_old=true restarted=true no_receipt=true model_unchanged=true stock04_regular_button=false production_feed=false'
        return
    }
    if ($status.nonce -cne $nonce -or $status.state -cne 'updated') { throw 'Installed app did not confirm replacement startup.' }
    $candidate=[Diagnostics.Process]::GetProcessById([int]$status.process_id)
    if ($candidate.HasExited -or -not [string]::Equals($candidate.MainModule.FileName,$app,[StringComparison]::OrdinalIgnoreCase)) { throw 'Receipt did not name the live installed app.' }
    if ((LowerHash $app) -cne $nextHash -or (LowerHash $model) -cne $modelSha -or (LowerHash $uninstaller.FullName) -cne $uninstallSha) { throw 'Installed hashes disagree with the one-file update.' }
    Write-Output "TRENVOQ_WINDOWS_ACTUAL_INSTALLED_HANDOFF_OK from=1.5.0.4 to=1.5.0.5 overlay_bytes=$zipLen model_overlay_bytes=0 fixture_signature=true production_feed=false"
} catch {
    foreach ($n in @('helper.stdout.txt','helper.stderr.txt','old.stdout.txt','old.stderr.txt')) {
        $p=Join-Path $here $n
        if (Test-Path -LiteralPath $p) { Get-Content -LiteralPath $p -Tail 30 }
    }
    throw
} finally {
    foreach ($proc in @($restored,$candidate,$helper,$old)) {
        if ($proc) { if (-not $proc.HasExited) { $proc.Kill(); $null=$proc.WaitForExit(5000) }; $proc.Dispose() }
    }
    if ($rule) { Remove-NetFirewallRule -Name $rule -PolicyStore PersistentStore -ErrorAction SilentlyContinue }
    if ($key) { $key.Dispose() }
    $env:APPDATA=$oldAppData
    $env:AURORAFOX_INSTALLED_SMOKE_MODE=$oldMode
    if ($made) { Remove-Item -LiteralPath $here -Recurse -Force -ErrorAction SilentlyContinue }
}
