[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SetupPath,[Parameter(Mandatory=$true)][string]$TargetExe,[Parameter(Mandatory=$true)][string]$Godot)
$ErrorActionPreference='Stop'
if ($env:OS -ne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'Isolated GitHub Windows runner only.' }
$runner=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
foreach ($p in @($SetupPath,$TargetExe,$Godot)) {
    if (-not [IO.Path]::GetFullPath($p).StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { throw 'Expected temporary runner-owned input.' }
}
$setupPin='a851442218a0ef0aa471e7f60f5df950a8887407d0ca335ecb2c36f875fabc91'
$modelPin='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
if ((Get-FileHash -LiteralPath $SetupPath).Hash.ToLowerInvariant() -cne $setupPin) { throw 'Not the exact verified original setup.' }
. (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
. (Join-Path $repo 'update\windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
$root=Join-Path $runner ('TQB'+[Guid]::NewGuid().ToString('N').Substring(0,20))
$install=Join-Path $root 'app'
$wire=Join-Path $root 'wire'
$app=Join-Path $install 'AuroraFox.exe'
$model=Join-Path $install 'core_runtime\engine\aurorafox-core.gguf'
$fixtureExe=Join-Path $root 'fixture-04.exe'
$fixtureSources=Join-Path $repo 'tests\fixtures\windows_component'
$pythonScript=Join-Path $fixtureSources 'component_ui_wire.py'
$quote=[char]34
$key=$null; $server=$null; $appProc=$null; $newProc=$null
$original=@{}
$envBefore=@{}
$created=$false
foreach($name in @('APPDATA','PSModulePath','AURORAFOX_INSTALLED_SMOKE_MODE','TRENVOQ_FIXTURE_DIR','TRENVOQ_FIXTURE_PORT','TRENVOQ_FIXTURE_MODE','TRENVOQ_FIXTURE_TARGET','TRENVOQ_FIXTURE_OVERLAY_SHA')) {
    $envBefore[$name]=[Environment]::GetEnvironmentVariable($name,'Process')
}
function Hash([string]$Path) { (Get-FileHash -LiteralPath $Path).Hash.ToLowerInvariant() }
function WaitFor-File([string]$Path,[int]$Ms) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while ($timer.ElapsedMilliseconds -lt $Ms) { if (Test-Path -LiteralPath $Path -PathType Leaf) { return $true }; Start-Sleep -Milliseconds 100 }
    return $false
}
function Replace-Exact([string]$File,[string]$From,[string]$To) {
    $s=[IO.File]::ReadAllText($File)
    if (-not $s.Contains($From)) { throw "Fixture source anchor missing: $File" }
    [IO.File]::WriteAllText($File,$s.Replace($From,$To),[Text.UTF8Encoding]::new($false))
}
function Set-FixtureProfile([string]$Mode) {
    $profile=Join-Path $root $Mode
    $data=Join-Path $profile 'Godot\app_userdata\AuroraFox'
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    $options=@{auto_check=($Mode -eq 'signed');auto_download=$false;auto_apply=$false}
    [IO.File]::WriteAllText((Join-Path $data 'aurora_update_settings.json'),(ConvertTo-Json -Compress -InputObject $options))
    $env:APPDATA=$profile
    $env:TRENVOQ_FIXTURE_MODE=$Mode
    return $data
}
try {
    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($root)
    $created=$true
    $installLog=Join-Path $root 'install.log'
    $code=Invoke-AuroraBoundedProcess -FilePath $SetupPath -ArgumentList @('/SP-','/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',('/DIR='+$quote+$install+$quote),('/LOG='+$quote+$installLog+$quote)) -Phase 'actual-component-button-install' -TimeoutSeconds 1200
    if ($code -notin @(0,3010) -or -not (Test-Path -LiteralPath $app -PathType Leaf) -or (Hash $model) -cne $modelPin) { throw 'Expected checked installer and model.' }
    $uninst=Get-ChildItem -LiteralPath $install -Filter 'unins*.exe' | Select-Object -First 1
    if (-not $uninst) { throw 'Original installer record missing.' }
    $uninstHash=Hash $uninst.FullName
    $targetHash=Hash $TargetExe
    $key=[Security.Cryptography.RSA]::Create(2048)
    $project=Join-Path $repo 'project.godot'
    $preset=Join-Path $repo 'export_presets.cfg'
    $pub=Join-Path $repo 'update\release_public.pub'
    $helper=Join-Path $repo 'update\windows_component_apply_job.ps1'
    foreach ($p in @($project,$preset,$pub,$helper)) { $original[$p]=[IO.File]::ReadAllBytes($p) }
    $fixtureDir=Join-Path $repo 'fixture'
    if (Test-Path -LiteralPath $fixtureDir) { throw 'Fixture may not overwrite project files.' }
    New-Item -ItemType Directory -Path $fixtureDir | Out-Null
    try {
        foreach ($script in @('fixture_update_manager.gd','fixture_update_button_driver.gd')) {
            Copy-Item -LiteralPath (Join-Path $fixtureSources ($script+'.fixture')) -Destination (Join-Path $fixtureDir $script)
        }
        Replace-Exact $project 'config/version="1.5.0.5"' 'config/version="1.5.0.4"'
        Replace-Exact $project 'AuroraUpdate="*res://update/update_manager.gd"' ('AuroraUpdate="*res://fixture/fixture_update_manager.gd"'+[Environment]::NewLine+'ComponentButtonFixtureDriver="*res://fixture/fixture_update_button_driver.gd"')
        Replace-Exact $preset 'custom_features="trenvoq_component_candidate"' 'custom_features="trenvoq_component_candidate,trenvoq_component_ui_fixture"'
        [IO.File]::WriteAllText($pub,$key.ExportSubjectPublicKeyInfoPem(),[Text.UTF8Encoding]::new($false))
        $from='$childArgs = @(''--'',''--trenvoq-component-ready'','
        Replace-Exact $helper $from ('$childArgs = @(''--headless'',''--'',''--trenvoq-component-ready'',')
        $restore='Start-Process -FilePath $restored.executable -WorkingDirectory $install'
        Replace-Exact $helper $restore ($restore+' -ArgumentList @(''--headless'',''--quit-after'',''180'')')
        & $Godot --headless --editor --path $repo --quit
        if ($LASTEXITCODE -ne 0) { throw 'Button variant import failed.' }
        & $Godot --headless --path $repo --export-release 'Windows Desktop' $fixtureExe
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $fixtureExe -PathType Leaf)) { throw 'Button fixture export failed.' }
    } finally {
        foreach ($p in $original.Keys) { [IO.File]::WriteAllBytes($p,$original[$p]) }
        Remove-Item -LiteralPath $fixtureDir -Recurse -Force
    }
    Copy-Item -LiteralPath $fixtureExe -Destination $app -Force
    $pinnedFixture=Hash $app
    if ($pinnedFixture -ceq $targetHash) { throw 'Fixture did not get distinct updates.' }
    $head=git -C $repo rev-parse HEAD
    python $pythonScript manifest --base $install --target $TargetExe --out $wire --commit $head
    if ($LASTEXITCODE -ne 0) { throw 'Generating the positive fixture manifest failed.' }
    $manifestPath=Join-Path $wire 'update.json'
    $sigPath=Join-Path $wire 'update.sig'
    $manifestBytes=[IO.File]::ReadAllBytes($manifestPath)
    $manifest=[Text.Encoding]::UTF8.GetString($manifestBytes) | ConvertFrom-Json
    $hashAlgorithm=[Security.Cryptography.HashAlgorithmName]::SHA256
    $padding=[Security.Cryptography.RSASignaturePadding]::Pkcs1
    $signature=$key.SignData($manifestBytes,$hashAlgorithm,$padding)
    $bad=[byte[]]$signature.Clone()
    $bad[0]=$bad[0] -bxor 1
    [IO.File]::WriteAllBytes($sigPath,$bad)
    $py=(Get-Command python).Source
    $args=@(($quote+$pythonScript+$quote),'serve','--out',($quote+$wire+$quote))
    $server=Start-Process -FilePath $py -ArgumentList $args -PassThru -RedirectStandardOutput (Join-Path $root 'server.stdout.txt') -RedirectStandardError (Join-Path $root 'server.stderr.txt')
    $null=$server.Handle
    $portPath=Join-Path $wire 'port.txt'
    if (-not (WaitFor-File $portPath 10000)) { throw 'Private loopback fixture did not start.' }
    $env:TRENVOQ_FIXTURE_DIR=$wire
    $env:TRENVOQ_FIXTURE_PORT=[IO.File]::ReadAllText($portPath).Trim()
    $env:TRENVOQ_FIXTURE_TARGET='1.5.0.5'
    $env:TRENVOQ_FIXTURE_OVERLAY_SHA=$manifest.windows_components.asset.sha256
    $env:AURORAFOX_INSTALLED_SMOKE_MODE=$null
    $env:PSModulePath=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\Modules'
    $unused=Set-FixtureProfile 'tampered'
    $badOut=Join-Path $root 'tampered.stdout.txt'
    $badErr=Join-Path $root 'tampered.stderr.txt'
    $appProc=Start-Process -FilePath $app -WorkingDirectory $install -ArgumentList '--headless' -PassThru -RedirectStandardOutput $badOut -RedirectStandardError $badErr
    $null=$appProc.Handle
    if (-not $appProc.WaitForExit(170000)) { throw 'Tampered signature fixture did not settle.' }
    $negative=Get-Content -LiteralPath (Join-Path $wire 'ui-tampered.json') -Raw | ConvertFrom-Json
    if ($negative.state -cne 'signature_rejected' -or $negative.offer -or $negative.http_gets -ne 0 -or (Hash $app) -cne $pinnedFixture -or (Get-Item (Join-Path $wire 'wire.jsonl')).Length -ne 0) {
        throw 'Tampered request offered, downloaded or modified a component.'
    }
    [IO.File]::WriteAllBytes($sigPath,$signature)
    $profile=Set-FixtureProfile 'signed'
    $okOut=Join-Path $root 'signed.stdout.txt'
    $okErr=Join-Path $root 'signed.stderr.txt'
    $appProc.Dispose()
    $appProc=Start-Process -FilePath $app -WorkingDirectory $install -ArgumentList '--headless' -PassThru -RedirectStandardOutput $okOut -RedirectStandardError $okErr
    $null=$appProc.Handle
    if (-not $appProc.WaitForExit(325000)) { throw 'Button-to-updater handoff did not settle.' }
    $positive=Get-Content -LiteralPath (Join-Path $wire 'ui-signed.json') -Raw | ConvertFrom-Json
    if ($positive.state -cne 'verified_before_handoff' -or -not $positive.offer -or -not $positive.applying -or $positive.sha256 -cne $manifest.windows_components.asset.sha256) { throw 'UI did not verify the exact signed overlay.' }
    $activation=Join-Path $profile 'updates\component-activation'
    $jobs=@(Get-ChildItem -LiteralPath $activation -Directory)
    if ($jobs.Count -ne 1) { throw 'Expected exactly one native activation job.' }
    $statusPath=Join-Path $jobs[0].FullName 'status.json'
    if (-not (WaitFor-File $statusPath 70000)) { throw 'No native status after the button handoff.' }
    $status=Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    if ($status.state -cne 'updated') { throw ('Native component update failed: '+$status.message) }
    $newProc=[Diagnostics.Process]::GetProcessById([int]$status.process_id)
    if ($newProc.HasExited -or -not [string]::Equals($newProc.MainModule.FileName,$app,[StringComparison]::OrdinalIgnoreCase) -or (Hash $app) -cne $targetHash -or (Hash $model) -cne $modelPin -or (Hash $uninst.FullName) -cne $uninstHash) { throw 'Replacement or unchanged installed bytes were not verified.' }
    $wireRows=@(Get-Content -LiteralPath (Join-Path $wire 'wire.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $sum=($wireRows | Measure-Object -Property bytes -Sum).Sum
    $goodNames=@($manifest.windows_components.asset.parts | ForEach-Object {$_.name})
    if ($wireRows.Count -eq 0 -or @($wireRows | Where-Object {$_.name -cnotin $goodNames}).Count -ne 0 -or $sum -ne $manifest.windows_components.asset.size) { throw 'Unexpected network categorization or byte count.' }
    Write-Output "TRENVOQ_WINDOWS_COMPONENT_BUTTON_OK automatic_offer=true verified_signature=true bad_signature_rejected=true installed_restart=true transferred=$sum model_bytes=0 production_feed=false"
} catch {
    foreach ($n in @('server.stderr.txt','tampered.stdout.txt','tampered.stderr.txt','signed.stdout.txt','signed.stderr.txt')) {
        $p=Join-Path $root $n
        if (Test-Path -LiteralPath $p) { Get-Content -LiteralPath $p -Tail 30 }
    }
    throw
} finally {
    foreach ($proc in @($newProc,$appProc,$server)) {
        if ($proc) { if (-not $proc.HasExited) { $proc.Kill(); $null=$proc.WaitForExit(5000) }; $proc.Dispose() }
    }
    if ($key) { $key.Dispose() }
    foreach($name in $envBefore.Keys) { [Environment]::SetEnvironmentVariable($name,$envBefore[$name],'Process') }
    if ($created) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}
