# Disposable EXE/PCK packaging proof and genuine candidate-side v1 writer.
# Never sign, publish, extract/load a dispatcher, or use an installed product.
param([Parameter(Mandatory)][string] $GodotConsole,[string] $StaticTemplate,[string] $StaticTemplateSha256,
    [string] $NativeHelperExe,[string] $NativeHelperSha256)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows CI runner required.'
}
$GodotConsole = (Resolve-Path $GodotConsole).Path
$git = (Get-Command git).Source
$repo = (& $git rev-parse --show-toplevel).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Expected a checked-out production revision' }
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$root = Join-Path $env:RUNNER_TEMP ('tqpck-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($root)))
if ($ntfs.DriveType -ne 'Fixed' -or $ntfs.DriveFormat -ne 'NTFS') { throw 'Disposable local NTFS required' }
$project = Join-Path $root 'private-project'
$drop = Join-Path $root 'build'
$install = Join-Path $root 'installed/AuroraFox'
$environment = @{}
foreach ($key in @('APPDATA','LOCALAPPDATA','AURORAFOX_PROMOTION_API_URL','AURORAFOX_PROMOTION_API_TOKEN','AURORAFOX_INSTALLED_SMOKE_MODE')) {
    $environment[$key] = [Environment]::GetEnvironmentVariable($key)
}

function Require([bool] $Condition,[string] $Detail) {
    if (-not $Condition) { throw $Detail }
}
function Digest([byte[]] $Bytes) {
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

$staticMode = -not [string]::IsNullOrWhiteSpace($StaticTemplate)
Require ($staticMode -eq (-not [string]::IsNullOrWhiteSpace($StaticTemplateSha256))) 'Supply exactly one verified static template and digest together'
$rcdataMode = -not [string]::IsNullOrWhiteSpace($NativeHelperExe)
Require ($rcdataMode -eq (-not [string]::IsNullOrWhiteSpace($NativeHelperSha256))) 'Supply exact diagnostic helper and digest together'
Require (-not $rcdataMode -or ($staticMode -and $NativeHelperSha256 -cmatch '^[0-9a-f]{64}$')) 'RCDATA fixture requires the pinned static template and diagnostic helper'

$proc = $null
$networkRule = $null
try {
    [void][IO.Directory]::CreateDirectory($root)
    [void][IO.Directory]::CreateDirectory($drop)
    [void][IO.Directory]::CreateDirectory($install)
    $checkoutZip = Join-Path $root 'checkout.zip'
    & $git -C $repo archive --format=zip "--output=$checkoutZip" HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Could not archive current revision locally' }
    [IO.Compression.ZipFile]::ExtractToDirectory($checkoutZip,$project)

    $privateTemplate = $null
    if ($staticMode) {
        Require ($StaticTemplateSha256 -cmatch '^[0-9a-f]{64}$') 'Expected pinned digest of the same freshly built static template'
        $original = (Resolve-Path -LiteralPath $StaticTemplate).Path
        Require ([IO.Path]::GetFileName($original) -ceq 'godot.windows.template_debug.x86_64.exe') 'Expected direct template_debug Windows x64 PE, not a wrapper'
        $privateTemplate = Join-Path $drop 'fixture-static-debug.exe'
        $held = [IO.File]::Open($original,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        try {
            Require ($held.Length -gt 1024 -and $held.Length -le 400MB) 'Static Windows template outside expected bounds'
            $heldDigest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($held)).ToLowerInvariant()
            Require ($heldDigest -ceq $StaticTemplateSha256) 'Static template SHA differs from earlier native smoke image'
            $held.Position = 0
            $output = [IO.File]::Open($privateTemplate,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try { $held.CopyTo($output); $output.Flush($true) } finally { $output.Dispose() }
        } finally { $held.Dispose() }
        Require ((Get-FileHash -LiteralPath $privateTemplate -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $StaticTemplateSha256) 'Private template copy changed'
    }

    $nativeFiles = @('windows_generation_signed_inventory.cs','windows_generation_staged_admission.cs',
        'windows_generation_trial_containment.cs','windows_generation_inert_preflight.cs','windows_generation_pending_journal.cs','windows_generation_transfer_selection.cs','windows_managed_cache_storage.cs','windows_managed_cache_session.cs','windows_generation_materialize_stage.cs','windows_generation_sibling_preparation.cs','windows_generation_preparation_layout.cs','windows_generation_external_stage_pipeline.cs','windows_generation_external_inert.cs')
    $sources = $nativeFiles | ForEach-Object { Join-Path (Join-Path $project 'update/native') $_ }
    $workAssembly = Join-Path $drop 'native_dispatcher_contract.dll'
    Add-Type -Path $sources -OutputAssembly $workAssembly
    if ($rcdataMode) {
        # The same production resource reader is compiled only into this
        # disposable build-tool assembly, not executed from the packaged image.
        $rcSources = @($sources)
        $rcSources += @('windows_managed_dispatcher_owner.cs','windows_generation_preparation_dispatcher.cs',
            'windows_generation_embedded_dispatcher_provision.cs') | ForEach-Object { Join-Path (Join-Path $project 'update/native') $_ }
        $rcSources += Join-Path $project 'tests/fixtures/windows_generation_static_rcdata_fixture.cs'
        foreach ($file in $rcSources) { Require (Test-Path -LiteralPath $file -PathType Leaf) 'Missing exact production RCDATA fixture source' }
        Add-Type -Path $rcSources
        $helper = [Trenvoq.Tests.StaticBridgeResourceFixture]::ReadPinnedHelper((Resolve-Path -LiteralPath $NativeHelperExe).Path,$NativeHelperSha256)
        [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($privateTemplate,$helper,$NativeHelperSha256)
    }
    # Compile the actual native-boundary C# leaves into a managed PE. This is
    # deliberately a DATA payload, not a stand-alone or executable downloader.
    [void][Reflection.AssemblyName]::GetAssemblyName($workAssembly)
    $contents = [IO.File]::ReadAllBytes($workAssembly)
    Require ($contents.Length -gt 2 -and $contents.Length -le 4194304 -and $contents[0] -eq 77 -and $contents[1] -eq 90) 'Expected bounded managed PE'
    $helperHash = Digest $contents
    $payloadDir = Join-Path $project 'fixture_dispatcher'
    [void][IO.Directory]::CreateDirectory($payloadDir)
    [IO.File]::WriteAllBytes((Join-Path $payloadDir 'managed_dispatcher.bin'),$contents)
    [IO.File]::Copy((Join-Path (Join-Path $project 'tests/fixtures') 'windows_generation_embedded_payload_probe.gd'),(Join-Path $payloadDir 'probe.gd'))

    $config = Join-Path $project 'project.godot'
    $cfg = [IO.File]::ReadAllText($config)
    Require ($cfg -match '(?m)^config/name="AuroraFox"\r?$' -and
        $cfg -match '(?m)^config/version="1\.5\.0\.5"\r?$' -and
        $cfg -match '(?m)^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"\r?$') 'Expected original 05 production Boot'
    $auto = [regex]::new('(?m)^\[autoload\](?=\r?$)')
    Require ($auto.Matches($cfg).Count -eq 1) 'Expected exact project autoload section'
    # Probe is packaged into this disposable test only. It reports bytes and
    # PID but cannot alter/author the existing native readiness receipt.
    $probeLines = @('[autoload]','EmbeddedDispatcherProbe="*res://fixture_dispatcher/probe.gd"')
    if ($staticMode) {
        [IO.File]::Copy((Join-Path $project 'tests/fixtures/windows_generation_static_product_provider_probe.gd'),(Join-Path $payloadDir 'static_provider.gd'))
        $probeLines += 'StaticProductProviderProbe="*res://fixture_dispatcher/static_provider.gd"'
    }
    $cfg = $auto.Replace($cfg,($probeLines -join [Environment]::NewLine),1)
    [IO.File]::WriteAllText($config,$cfg,$utf8)

    $presets = Join-Path $project 'export_presets.cfg'
    $all = [IO.File]::ReadAllText($presets)
    $first = [regex]::Match($all,'(?s)\A\[preset\.0\].*?(?=\[preset\.1\])')
    Require ($first.Success -and $first.Value.Contains('name="Windows Desktop"') -and
        $first.Value.Contains('binary_format/embed_pck=true') -and $first.Value.Contains('custom_features=""')) 'Expected unmodified embedded-PCK Windows preset'
    $rx = [regex]::new('(?m)^include_filter="([^"]*)"(?=\r?$)')
    Require ($rx.Matches($first.Value).Count -eq 1) 'Expected one Windows resource inclusion'
    $firstEdited = $rx.Replace($first.Value,{
        param($item)
        $existing = $item.Groups[1].Value
        $join = if ($existing) { ',' } else { '' }
        'include_filter="' + $existing + $join + 'fixture_dispatcher/managed_dispatcher.bin"'
    },1)
    if ($staticMode) {
        $templateSlot = [regex]::new('(?m)^custom_template/debug=""(?=\r?$)')
        Require ($templateSlot.Matches($firstEdited).Count -eq 1) 'Expected exact scratch Windows debug template slot'
        $configuredTemplate = $privateTemplate.Replace('\','/')
        Require ($configuredTemplate -notmatch '["\r\n]') 'Scratch template path is not representable'
        $firstEdited = $templateSlot.Replace($firstEdited,{ param($item) 'custom_template/debug="' + $configuredTemplate + '"' },1)
        if ($rcdataMode) {
            # Godot 4.7.1's TemplateModifier replaces the entire PE resource
            # table. Keep the owned, already stamped template's resources;
            # never run Win32 resource rewriting after appending the PCK.
            $resourceSlot = [regex]::new('(?m)^\[preset\.0\.options\](?=\r?$)')
            Require ($resourceSlot.Matches($firstEdited).Count -eq 1 -and $firstEdited -notmatch '(?m)^application/modify_resources\s*=') 'Expected unambiguous scratch resource policy'
            $resourceFields = @('[preset.0.options]','application/modify_resources=false')
            $firstEdited = $resourceSlot.Replace($firstEdited,($resourceFields -join [Environment]::NewLine),1)
        }
    }
    [IO.File]::WriteAllText($presets,($firstEdited + $all.Substring($first.Length)),$utf8)

    # Keep both the debug export and production-root launch isolated from CI
    # runner/user profiles and disable real update network discovery.
    $env:APPDATA = Join-Path $root 'roaming'
    $env:LOCALAPPDATA = Join-Path $root 'local'
    $productProfile = Join-Path $env:APPDATA 'Godot/app_userdata/AuroraFox'
    [void][IO.Directory]::CreateDirectory($productProfile)
    [void][IO.Directory]::CreateDirectory($env:LOCALAPPDATA)
    [IO.File]::WriteAllText((Join-Path $productProfile 'aurora_update_settings.json'),'{"auto_check":false}',$utf8)
    Remove-Item Env:AURORAFOX_PROMOTION_API_URL,Env:AURORAFOX_PROMOTION_API_TOKEN,Env:AURORAFOX_INSTALLED_SMOKE_MODE -ErrorAction SilentlyContinue
    # Templates/import live in the runner's existing tools directory. Godot
    # normally looks for templates under its AppData, so reuse its original
    # installed tools profile only for editor/export, never the app process.
    $appRoaming = $env:APPDATA
    $appLocal = $env:LOCALAPPDATA
    [Environment]::SetEnvironmentVariable('APPDATA',$environment['APPDATA'])
    [Environment]::SetEnvironmentVariable('LOCALAPPDATA',$environment['LOCALAPPDATA'])
    # Fresh fixture assets use the same serial importer as the owned trial.
    # This file lives only inside the private archive and is never shipped.
    Require ([IO.File]::ReadAllText($config) -notmatch '(?m)^\[editor\]\s*$') 'Unexpected existing editor section in the packaging fixture'
    [IO.File]::AppendAllText($config,([Environment]::NewLine + [Environment]::NewLine + '[editor]' + [Environment]::NewLine + 'import/use_multiple_threads=false' + [Environment]::NewLine),$utf8)
    . (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
    try {
        # --import already waits for editor initialization and requests its own exit.
        $rc=Invoke-AuroraBoundedProcess -FilePath $GodotConsole -ArgumentList @('--headless','--path',('"' + $project + '"'),'--import') -Phase 'packaging-serial-preimport' -TimeoutSeconds 180
        if ($rc -ne 0) { throw ('Isolated product project import failed: exit={0} nt_hex=0x{0:X8}' -f $rc) }
        Require (Test-Path -LiteralPath (Join-Path $project '.godot/imported') -PathType Container) 'Packaging import did not produce its cache'
        $export = Join-Path $drop 'AuroraFox.exe'
        $rc=Invoke-AuroraBoundedProcess -FilePath $GodotConsole -ArgumentList @('--headless','--path',('"' + $project + '"'),'--export-debug','"Windows Desktop"',('"' + $export + '"')) -Phase 'packaging-export' -TimeoutSeconds 180
        if ($rc -ne 0 -or -not (Test-Path -LiteralPath $export -PathType Leaf)) { throw ('Embedded-PCK fixture export failed: exit={0} nt_hex=0x{0:X8}' -f $rc) }
    } finally { $env:APPDATA = $appRoaming; $env:LOCALAPPDATA = $appLocal }
    $exe = Join-Path $install 'AuroraFox.exe'
    [IO.File]::Copy($export,$exe)
    if ($rcdataMode) {
        [Trenvoq.Tests.StaticBridgeResourceFixture]::AssertExactResourceAndVersion($exe,$helper.Length,$NativeHelperSha256)
        Write-Output "TRENVOQ_STATIC_PRODUCT_RCDATA_OK resource=10:21585:0409 sha=$NativeHelperSha256 native_file_version=1.5.0.5 before_pck=true helper_started=false"
    }
    Require (@(Get-ChildItem -LiteralPath $install -Force -File).Count -eq 1) 'Bridge install contained a loose file'
    Require (-not (Test-Path -LiteralPath (Join-Path $drop 'AuroraFox.pck'))) 'Expected one embedded-PCK executable'

    $exeHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    $nonceBytes = [Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
    $nonce = [Convert]::ToHexString($nonceBytes).ToLowerInvariant()
    $installId = (Digest ($utf8.GetBytes($install.Replace('/','\').ToLowerInvariant()))).Substring(0,32)
    $slot = 'generation-0001'
    $journal = Join-Path (Join-Path (Split-Path -Parent $install) ('.tq-upd-' + $installId)) $slot
    [void][IO.Directory]::CreateDirectory($journal)
    # This is deliberately a synthetic old helper journal, no invented claim
    # that the signed stock04 apply operation ran. It exactly matches the
    # existing v1 claim shape and the actual installed exe chosen by the test.
    $claim = [ordered]@{
        manifest=('a' * 64); base='1.5.0.4'; target='1.5.0.5'; nonce=$nonce
        old=('1:' + ('b' * 64)); new=((Get-Item -LiteralPath $exe).Length.ToString() + ':' + $exeHash)
        live=$exe; stage=(Join-Path $journal 'unused-fixture-stage.exe')
    } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText((Join-Path $journal 'prepared.json'),$claim,$utf8)
    $receipt = Join-Path $journal ('r-' + $nonce.Substring(0,32) + '.ok')
    $log = Join-Path $root 'candidate-engine.log'
    # Launch the direct GUI PE, not its Godot console wrapper. The handle
    # returned here is the same exact process that must author the v1 receipt.
    $argv = @('--headless','--disable-crash-handler','--quit-after','900','--log-file',('"' + $log + '"'),
        '--','--trenvoq-component-ready','1.5.0.5',$nonce,$slot)
    if ($staticMode) {
        # The local app configuration also disables auto-check. This extra
        # OS rule covers only this exact disposable executable, not CI tools.
        $profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore)
        Require ($profiles.Count -eq 3 -and @($profiles | Where-Object { [string]$_.Enabled -cne 'True' }).Count -eq 0) 'Candidate test requires enabled Windows firewall profiles'
        $networkRule = 'TQ-Static-Bridge-' + [Guid]::NewGuid().ToString('N')
        $null = New-NetFirewallRule -Name $networkRule -DisplayName $networkRule -PolicyStore PersistentStore -Direction Outbound -Action Block -Profile Any -Enabled True -Program $exe
        $activeRule = Get-NetFirewallRule -Name $networkRule -PolicyStore ActiveStore
        $filter = Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $activeRule
        Require ($activeRule.Enabled -eq 'True' -and $activeRule.Direction -eq 'Outbound' -and
            $activeRule.Action -eq 'Block' -and $filter.Program -ieq $exe) 'Exact disposable candidate outbound rule was not effective'
    }
    $proc = Start-Process -FilePath $exe -ArgumentList $argv -WorkingDirectory $install -PassThru
    Require ($proc.WaitForExit(35000)) 'Owned bridge candidate did not exit'
    Require ($proc.ExitCode -eq 0) "Bridge candidate exit code $($proc.ExitCode)"
    $want = 'ok|1.5.0.5|' + $nonce + '|' + $proc.Id
    Require ((Test-Path -LiteralPath $receipt) -and [IO.File]::ReadAllText($receipt,$utf8) -ceq $want) 'Actual 05 writer did not acknowledge the exact directly launched PID and nonce'
    $proof = [IO.File]::ReadAllText($log,$utf8)
    $packed = "TRENVOQ_EMBEDDED_DISPATCH_PAYLOAD_OK pid=$($proc.Id) bytes=$($contents.Length) sha=$helperHash"
    Require ($proof.Contains($packed) -and $proof.Contains('TRENVOQ_WINDOWS_STARTUP_DIRECT_ROOT_OK') -and
        $proof -notmatch 'SCRIPT ERROR:|Parse Error:|TRENVOQ_WINDOWS_STARTUP_HELD') 'Embedded payload or actual legacy Main/receipt proof missing'
    Require (@(Get-ChildItem -LiteralPath $install -Force).Count -eq 1) 'Packaging fixture extracted or created an installed helper'
    Write-Output $packed
    if ($staticMode) {
        $native = "TRENVOQ_STATIC_PRODUCT_PROVIDER_OK pid=$($proc.Id) engine=a13da4feb classdb=true scriptless=true typed=true ready=false"
        Require ($proof.Contains($native)) 'Actual bridge image did not report the typed static capability-denial in its direct PID'
        Write-Output $native
    }

    if ($env:TRENVOQ_SETUP_EXACT) {
        Require ($rcdataMode -and $env:TRENVOQ_GOLDEN_HELPERS) 'Exact installed rehearsal requires the same verified RCDATA candidate'
        $caseRunner = Join-Path $repo 'tests/windows_installed_component_handoff_smoke.ps1'
        foreach ($negative in @($false,$true)) {
            $evidence = @(& $caseRunner -SetupPath $env:TRENVOQ_SETUP_EXACT -TargetExe $exe -GoldenHelpers $env:TRENVOQ_GOLDEN_HELPERS -ExpectStartupFailure:$negative)
            $evidence | Write-Output
            $marker = if ($negative) { 'TRENVOQ_EXACT04_BRIDGE_ROLLBACK_OK ' } else { 'TRENVOQ_WINDOWS_ACTUAL_INSTALLED_HANDOFF_OK ' }
            Require (@($evidence | Where-Object { [string]$_ -clike "$marker*" }).Count -eq 1) 'Expected exact handoff/rollback marker not observed'
            Require ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $exeHash) 'Rehearsal changed the verified target image'
        }
    }

    $zipPath = Join-Path $root 'component-bridge-shape.zip'
    $archive = [IO.Compression.ZipFile]::Open($zipPath,[IO.Compression.ZipArchiveMode]::Create)
    try { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$exe,'AuroraFox.exe') }
    finally { $archive.Dispose() }
    $archive = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        Require ($archive.Entries.Count -eq 1 -and $archive.Entries[0].FullName -ceq 'AuroraFox.exe') 'Not stock04 EXE-only asset shape'
        $input = $archive.Entries[0].Open()
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            Require ([Convert]::ToHexString($sha.ComputeHash($input)).ToLowerInvariant() -ceq $exeHash) 'EXE-only bridge archive changed bytes'
        } finally { $sha.Dispose(); $input.Dispose() }
    } finally { $archive.Dispose() }
    Write-Output 'TRENVOQ_EMBEDDED_DISPATCHER_BRIDGE_SPIKE_OK exe_only=true embedded_bytes=true actual_05_v1_writer=true same_direct_pid=true same_pck_proof=true embedded_helper_never_loaded=true'
    if ($staticMode) {
        Write-Output 'TRENVOQ_STATIC_PRODUCT_BRIDGE_OK app=1.5.0.5 engine=a13da4feb receipt=same_direct_pid provider_ready=false outbound=blocked'
    }
} finally {
    if ($null -ne $proc -and -not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
    if ($null -ne $networkRule) { Remove-NetFirewallRule -Name $networkRule -PolicyStore PersistentStore -ErrorAction SilentlyContinue }
    foreach ($key in $environment.Keys) { [Environment]::SetEnvironmentVariable($key,$environment[$key]) }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
