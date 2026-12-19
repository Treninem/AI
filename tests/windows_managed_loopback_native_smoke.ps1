[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Godot,[switch]$NativePointer,[string]$JoinedFixtureBench)
$ErrorActionPreference='Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'Dedicated native Windows fixture runner only.'
}
. (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$godotPath=(Resolve-Path -LiteralPath $Godot).Path
$python=if (-not $JoinedFixtureBench) { (Get-Command python.exe).Source }
$joined=-not [string]::IsNullOrEmpty($JoinedFixtureBench)
$bench=if ($joined) { (Resolve-Path -LiteralPath $JoinedFixtureBench).Path } else { Join-Path $env:RUNNER_TEMP ('tq-managed-loopback-'+[Guid]::NewGuid().ToString('N')) }
if ($joined -and (-not $NativePointer -or (Split-Path -Leaf $bench) -cnotmatch '^tq-joined-[0-9a-f]{32}$' -or
    -not $bench.StartsWith((Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('')+'',[StringComparison]::OrdinalIgnoreCase))) {
    throw 'Joined feed requires an owned disposable fixture root'
}
$project=Join-Path $bench 'project'
$wire=Join-Path $bench 'wire'
$profile=Join-Path $bench 'trenvoq-managed-bridge-test-profile'
$fixture='tests\fixtures\windows_managed_bridge'
$out=Join-Path $bench 'Managed-Loopback-Fixture.exe'
$log=Join-Path $bench 'fixture.log'
$server=$null
$client=$null
$oldAppData=$env:APPDATA
$oldWire=$env:TRENVOQ_LOOP_WIRE
if ($NativePointer) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class TrenvoqExactFixturePointer {
    [StructLayout(LayoutKind.Sequential)] struct Point { internal int X,Y; }
    [StructLayout(LayoutKind.Sequential)] struct Mouse { internal int X,Y; internal uint Data,Flags,Time; internal UIntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] struct Input { internal uint Type; internal Mouse Mouse; }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr window,ref Point point);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window,out uint process);
    [DllImport("user32.dll",SetLastError=true)] static extern uint SendInput(uint count,Input[] inputs,int size);
    public static bool TryClick(IntPtr window,int expectedPid) {
        uint pid;
        if(window==IntPtr.Zero || GetWindowThreadProcessId(window,out pid)==0 || pid!=(uint)expectedPid)
            return false;
        if(GetForegroundWindow()!=window) {
            SetForegroundWindow(window);
            return false;
        }
        var point=new Point { X=64,Y=64 };
        if(!ClientToScreen(window,ref point) || WindowFromPoint(point)!=window ||
           !SetCursorPos(point.X,point.Y) || GetForegroundWindow()!=window || WindowFromPoint(point)!=window)
            return false;
        var inputs=new[] { new Input { Mouse=new Mouse { Flags=2 } }, new Input { Mouse=new Mouse { Flags=4 } } };
        if(SendInput(2,inputs,Marshal.SizeOf<Input>())!=2)
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),"Fixture SendInput was incomplete");
        return true;
    }
}
'@
}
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
    if ($joined) {
        $leaf=Join-Path $project ($fixture+'\loopback_main.gd')
        $source=[IO.File]::ReadAllText($leaf)
        $public=[IO.File]::ReadAllBytes((Join-Path $wire 'public.pem'))
        if ($public.Length -lt 100 -or $public.Length -gt 1024 -or ([regex]::Matches($source,'@TQ_JOINED_PUBKEY@').Count -ne 1)) {
            throw 'Joined fixture public key or compile anchor invalid'
        }
        Write-Text $leaf ($source.Replace('@TQ_JOINED_PUBKEY@',[Convert]::ToBase64String($public)))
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
    $presetText=@'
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
    if ($NativePointer) {
        $presetText=$presetText.Replace('trenvoq_managed_loopback_fixture"', 'trenvoq_managed_loopback_fixture,trenvoq_managed_native_pointer_fixture"')
    }
    if ($joined) {
        $presetText=$presetText.Replace('trenvoq_managed_native_pointer_fixture"', 'trenvoq_managed_native_pointer_fixture,trenvoq_managed_joined_fixture"')
    }
    Write-Text (Join-Path $project 'export_presets.cfg') $presetText
    # Export before redirecting APPDATA; SDK templates are provisioned in the runner.
    $code=Invoke-AuroraBoundedProcess -FilePath $godotPath -ArgumentList @('--headless','--editor','--path',(Q $project),'--quit') -Phase 'managed-loopback-import' -TimeoutSeconds 180
    if ($code -ne 0) { throw 'Fixture import failed.' }
    $code=Invoke-AuroraBoundedProcess -FilePath $godotPath -ArgumentList @('--headless','--path',(Q $project),'--export-release',(Q 'Windows Desktop'),(Q $out)) -Phase 'managed-loopback-export' -TimeoutSeconds 180
    if ($code -ne 0 -or -not [IO.File]::Exists($out)) { throw 'Fixture EXE export failed.' }

    if (-not $joined) {
    $serve=Join-Path $repo ($fixture+'\loopback_wire.py')
    $server=Start-Process -FilePath $python -ArgumentList @((Q $serve),'--wire',(Q $wire)) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $bench 'wire.err')
    $wait=[Diagnostics.Stopwatch]::StartNew()
    $port=Join-Path $wire 'port.txt'
    while (-not $server.HasExited -and $wait.Elapsed.TotalSeconds -lt 10 -and -not [IO.File]::Exists($port)) { Start-Sleep -Milliseconds 50 }
    if ($server.HasExited -or -not [IO.File]::Exists($port)) { throw 'Loopback fixture server did not start.' }

    }
    $env:APPDATA=$profile
    $env:TRENVOQ_LOOP_WIRE=$wire
    if ($NativePointer) {
        $client=Start-Process -FilePath $out -ArgumentList @('--log-file',(Q $log),'--resolution','520x360') -PassThru
        $deadline=[DateTime]::UtcNow.AddSeconds(45)
        foreach ($phase in $(if ($joined) { @(1) } else { @(1,2) })) {
            $arm=Join-Path $wire "pointer-$phase"
            $clicked=$false
            while (-not $client.HasExited -and [DateTime]::UtcNow -lt $deadline) {
                if ([IO.File]::Exists($arm)) {
                    $bytes=$null
                    try { $bytes=[IO.File]::ReadAllBytes($arm) } catch [IO.IOException] { }
                    if ($null -ne $bytes -and $bytes.Length -eq 1 -and $bytes[0] -eq $phase) {
                        $client.Refresh()
                        if ([TrenvoqExactFixturePointer]::TryClick($client.MainWindowHandle,$client.Id)) {
                            $clicked=$true
                            break
                        }
                    }
                }
                Start-Sleep -Milliseconds 50
            }
            if (-not $clicked) { throw "Exact owned fixture window was not click-ready for phase $phase" }
        }
        if (-not $client.WaitForExit([Math]::Max(0,[int]($deadline-[DateTime]::UtcNow).TotalMilliseconds))) {
            throw 'Windows pointer fixture timed out'
        }
        $code=$client.ExitCode
        $marker=if ($joined) { 'TRENVOQ_WINDOWS_JOINED_SIDEBAR_CACHE_OK native_input=1 signed_parent_feed=true staged_native=false transport=local_fixture' } else { 'TRENVOQ_WINDOWS_SIDEBAR_POINTER_OK native_input=2 transport=loopback payload=synthetic active=false' }
        if (-not [IO.File]::Exists($log) -or -not (Select-String -LiteralPath $log -Pattern $marker -SimpleMatch)) {
            throw 'Missing actual Windows pointer proof'
        }
    } else {
    $code=Invoke-AuroraBoundedProcess -FilePath $out -ArgumentList @('--headless','--log-file',(Q $log)) -Phase 'managed-loopback-readonly-stage' -TimeoutSeconds 45
    }
    if ([IO.File]::Exists($log)) { Get-Content -LiteralPath $log }
    if ($code -ne 0 -or -not [IO.File]::Exists($log) -or (-not $joined -and -not (Select-String -LiteralPath $log -Pattern 'WINDOWS_MANAGED_LOOPBACK_BUTTON_OK selected=2 metadata=3 range=98304 stage=1 transport=loopback activated=false' -SimpleMatch))) {
        throw 'Signed v2 Windows loopback fixture failed.'
    }
} finally {
    $env:APPDATA=$oldAppData
    $env:TRENVOQ_LOOP_WIRE=$oldWire
    if ($client) {
        if (-not $client.HasExited) { $client.Kill(); $client.WaitForExit(3000) | Out-Null }
        $client.Dispose()
    }
    if ($server) {
        if (-not $server.HasExited) { $server.Kill(); $server.WaitForExit(3000) | Out-Null }
        $server.Dispose()
    }
}
