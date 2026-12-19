# Portable transition regression. No Windows feature or real product profile.
param([Parameter(Mandatory)][string]$Godot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ('tq-scene-witness-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory((Join-Path $root 'test_only'))
$fix=Join-Path $PSScriptRoot 'fixtures/windows_generation/fixture_main_admission.gd.txt'
try {
    [IO.File]::Copy($fix,(Join-Path $root 'test_only/fixture_main_admission.gd'))
    @'
config_version=5
[application]
run/main_scene="res://boot.tscn"
[autoload]
Recorder="*res://recorder.gd"
'@ | Set-Content -LiteralPath (Join-Path $root 'project.godot') -Encoding utf8
    foreach($part in @('boot','main')){
        "[gd_scene load_steps=2 format=3]$( [Environment]::NewLine )[ext_resource type=""Script"" path=""res://$part.gd"" id=""1""]$( [Environment]::NewLine )[node name=""$part"" type=""Node""]$( [Environment]::NewLine )script = ExtResource(""1"")" |
            Set-Content -LiteralPath (Join-Path $root "$part.tscn") -Encoding utf8
    }
    @'
extends Node
const Gate = preload("res://test_only/fixture_main_admission.gd")
func _ready() -> void:
	switch.call_deferred()
func switch() -> void:
	var tree := get_tree()
	var witness := Gate.SceneWitness.new()
	witness.expected_scene = "res://main.tscn"
	witness.diagnostic = Recorder.phase
	witness.completed = Recorder.finish
	witness.deadline = Time.get_ticks_msec() + 2000
	tree.root.add_child(witness)
	if tree.change_scene_to_file("res://main.tscn") != OK:
		tree.quit(1)
		return
	await tree.scene_changed
	Recorder.old_coroutine_resumed = true
'@ | Set-Content -LiteralPath (Join-Path $root 'boot.gd') -Encoding utf8
    @'
extends Node
func _ready() -> void:
	set_meta("actual_ready", true)
'@ | Set-Content -LiteralPath (Join-Path $root 'main.gd') -Encoding utf8
    @'
extends Node
var old_coroutine_resumed := false
var phases: Array[String] = []
func phase(value: String) -> bool:
	phases.append(value)
	return value == "main_current"
func finish(scene: Node) -> bool:
	if old_coroutine_resumed or phases != ["main_current"] or scene != get_tree().current_scene or not scene.get_meta("actual_ready", false):
		get_tree().quit(1)
		return false
	print("TRENVOQ_DISPOSABLE_PERSISTENT_SCENE_WITNESS_OK old_boot_continuation_lost=true actual_scene_ready=true persistent_witness=true")
	get_tree().quit(0)
	return true
'@ | Set-Content -LiteralPath (Join-Path $root 'recorder.gd') -Encoding utf8
    $launch=[Diagnostics.ProcessStartInfo]::new((Resolve-Path -LiteralPath $Godot).Path)
    $launch.UseShellExecute=$false
    $launch.RedirectStandardOutput=$true
    $launch.RedirectStandardError=$true
    foreach($item in @('--headless','--path',$root,'--quit-after','500')) { [void]$launch.ArgumentList.Add($item) }
    foreach($var in @('HOME','USERPROFILE','APPDATA','LOCALAPPDATA','XDG_DATA_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME')){
        $path=Join-Path $root "profile-$var"; [void][IO.Directory]::CreateDirectory($path); $launch.Environment[$var]=$path
    }
    $process=[Diagnostics.Process]::Start($launch)
    try {
        $stdout=$process.StandardOutput.ReadToEndAsync()
        $stderr=$process.StandardError.ReadToEndAsync()
        if(!$process.WaitForExit(15000)){ $process.Kill(); $process.WaitForExit(); throw 'Portable scene witness deadline' }
        $log=$stdout.GetAwaiter().GetResult()+" "+$stderr.GetAwaiter().GetResult()
        Write-Output $log
        if($process.ExitCode -ne 0 -or $log -notmatch 'TRENVOQ_DISPOSABLE_PERSISTENT_SCENE_WITNESS_OK' -or
            $log -match 'SCRIPT ERROR:|Parse Error:'){throw 'Portable scene witness failed'}
    } finally { $process.Dispose() }
} finally { Remove-Item -Recurse -Force -LiteralPath $root }
