[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Godot)
$ErrorActionPreference='Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'Dedicated native Windows fixture runner only.'
}
. (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$godotPath=(Resolve-Path -LiteralPath $Godot).Path
$python=(Get-Command python.exe).Source
$bench=Join-Path $env:RUNNER_TEMP ('tq-managed-loopback-'+[Guid]::NewGuid().ToString('N'))
$project=Join-Path $bench 'project'
$wire=Join-Path $bench 'wire'
$profile=Join-Path $bench 'trenvoq-managed-bridge-test-profile'
$fixture='tests\fixtures\windows_managed_bridge'
$out=Join-Path $bench 'Managed-Loopback-Fixture.exe'
$log=Join-Path $bench 'fixture.log'
$server=$null
$oldAppData=$env:APPDATA
$oldWire=$env:TRENVOQ_LOOP_WIRE
function Q([string]$Path) { '"' + $Path + '"' }
function Write-Text([string]$Path,[string]$Text) {
    [IO.File]::WriteAllText($Path,$Text,[Text.UTF8Encoding]::new($false))
}
try {
    foreach ($dir in @($wire,$profile,$project,(Join-Path $project $fixture),(Join-Path $project 'assets'),(Join-Path $project 'ui'),(Join-Path $project 'scripts'),(Join-Path $project 'startup'),(Join-Path $project 'update'))) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    foreach ($name in @('update_manager.gd','windows_component_plan.gd','windows_component_previous.gd','windows_component_offer.gd','windows_component_download_candidate.gd',
        'windows_component_preflight.gd','windows_component_readiness.gd','windows_component_handoff.gd','windows_managed_latest_plan.gd','windows_managed_feed_intake.gd','windows_managed_github_feed.gd','windows_managed_blob_cache.gd','windows_managed_https_transfer.gd')) {
        Copy-Item -LiteralPath (Join-Path $repo ('update\'+$name)) -Destination (Join-Path $project ('update\'+$name))
    }
    Copy-Item -LiteralPath (Join-Path $repo 'startup\windows_generation_startup_admission.gd') -Destination (Join-Path $project 'startup')
    foreach ($name in @('bridge.gd','loopback_range_port.gd','loopback_main.gd')) {
        Copy-Item -LiteralPath (Join-Path $repo ($fixture+'\'+$name)) -Destination (Join-Path $project ($fixture+'\'+$name))
    }
    Copy-Item -LiteralPath (Join-Path $repo 'scripts\trenvoq_desktop_layout.gd') -Destination (Join-Path $project 'scripts')
    Copy-Item -LiteralPath (Join-Path $repo 'assets\ui') -Destination (Join-Path $project 'assets') -Recurse
    Copy-Item -LiteralPath (Join-Path $repo 'ui\themes') -Destination (Join-Path $project 'ui') -Recurse
    # Intentionally no [autoload]: this project must never start stable checks or other workers.
    Write-Text (Join-Path $project 'project.godot') @'
config_version=5
[application]
config/name="TRENVOQ Windows Managed Loopback Fixture"
run/main_scene="res://loopback.tscn"
[rendering]
renderer/rendering_method="gl_compatibility"
'@
    Write-Text (Join-Path $project 'loopback.tscn') @'
[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://tests/fixtures/windows_managed_bridge/loopback_main.gd" id="1"]
[node name="Loopback" type="Node"]
script = ExtResource("1")
'@
    # Types only for inactive installed-app health hooks in exact stock UpdateManager.
    Write-Text (Join-Path $project 'stubs_a.gd') @'
class_name AutonomySettingsManager
extends Node
var startup_preferences_applied: bool
var coordinator: Node
var core_pipeline: Node
'@
    Write-Text (Join-Path $project 'stubs_b.gd') @'
class_name UpdateAutonomyGuard
extends Node
var updater: Node
var coordinator: Node
var core_pipeline: Node
'@
    Write-Text (Join-Path $project 'export_presets.cfg') @'
[preset.0]
name="Windows Desktop"
platform="Windows Desktop"
runnable=true
advanced_options=false
dedicated_server=false
custom_features="trenvoq_managed_bridge_fixture,trenvoq_managed_loopback_fixture"
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""
script_export_mode=2

[preset.0.options]
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
application/modify_resources=false
'@
    # Export before redirecting APPDATA; SDK templates are provisioned in the runner.
    $code=Invoke-AuroraBoundedProcess -FilePath $godotPath -ArgumentList @('--headless','--editor','--path',(Q $project),'--quit') -Phase 'managed-loopback-import' -TimeoutSeconds 180
    if ($code -ne 0) { throw 'Fixture import failed.' }
    $code=Invoke-AuroraBoundedProcess -FilePath $godotPath -ArgumentList @('--headless','--path',(Q $project),'--export-release',(Q 'Windows Desktop'),(Q $out)) -Phase 'managed-loopback-export' -TimeoutSeconds 180
    if ($code -ne 0 -or -not [IO.File]::Exists($out)) { throw 'Fixture EXE export failed.' }

    $serve=Join-Path $repo ($fixture+'\loopback_wire.py')
    $server=Start-Process -FilePath $python -ArgumentList @((Q $serve),'--wire',(Q $wire)) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $bench 'wire.err')
    $wait=[Diagnostics.Stopwatch]::StartNew()
    $port=Join-Path $wire 'port.txt'
    while (-not $server.HasExited -and $wait.Elapsed.TotalSeconds -lt 10 -and -not [IO.File]::Exists($port)) { Start-Sleep -Milliseconds 50 }
    if ($server.HasExited -or -not [IO.File]::Exists($port)) { throw 'Loopback fixture server did not start.' }

    $env:APPDATA=$profile
    $env:TRENVOQ_LOOP_WIRE=$wire
    $code=Invoke-AuroraBoundedProcess -FilePath $out -ArgumentList @('--headless','--log-file',(Q $log)) -Phase 'managed-loopback-readonly-stage' -TimeoutSeconds 45
    if ([IO.File]::Exists($log)) { Get-Content -LiteralPath $log }
    if ($code -ne 0 -or -not [IO.File]::Exists($log) -or -not (Select-String -LiteralPath $log -Pattern 'WINDOWS_MANAGED_LOOPBACK_BUTTON_OK selected=2 metadata=3 range=98304 stage=1 transport=loopback activated=false' -SimpleMatch)) {
        throw 'Signed v2 Windows loopback fixture failed.'
    }
} finally {
    $env:APPDATA=$oldAppData
    $env:TRENVOQ_LOOP_WIRE=$oldWire
    if ($server) {
        if (-not $server.HasExited) { $server.Kill(); $server.WaitForExit(3000) | Out-Null }
        $server.Dispose()
    }
}
