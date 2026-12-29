[CmdletBinding()]
param([Parameter(Mandatory)][string]$BuildRoot,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedRaw,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedBranded,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedEditor,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedText,
 [Parameter(Mandatory)][string]$Python)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
function Sha([string]$file){(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and $env:CI -ceq 'true' -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-linked-probe-m3630') 'Exact disposable workflow required.'
foreach($name in @('GH_TOKEN','GITHUB_TOKEN','AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64','AURORA_ANDROID_KEYSTORE_BASE64')){Need (![Environment]::GetEnvironmentVariable($name,'Process')) 'Credentials prohibited.'}
$prefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$build=[IO.Path]::GetFullPath($BuildRoot)
Need ($build.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($build) -cmatch '^tq-release-local-[a-f0-9]{32}$') 'Wrong build root.'
$raw=Join-Path $build 'engine/bin/godot.windows.template_release.x86_64.exe'
$branded=Join-Path $build 'ordinary-linked-template.exe'
$editors=@(Get-ChildItem -LiteralPath (Join-Path $build 'editor') -Recurse -File -Filter '*_console.exe')
Need ($editors.Count -eq 1) 'Expected exact console editor.'
$editor=$editors[0].FullName
$guiEditors=@(Get-ChildItem -LiteralPath (Join-Path $build 'editor') -Recurse -File -Filter 'Godot_v4.7.1-stable_win64.exe')
Need ($guiEditors.Count -eq 1) 'Expected exact GUI editor.'
$guiEditor=$guiEditors[0].FullName
Need ((Sha $guiEditor) -ceq '323f9c4cc5db674e98815cdd8e69da007d5efc779abedc8c0e42883b7fdea12a') 'Pinned GUI editor hash mismatch.'
Need ([IO.Path]::GetFullPath($Python).StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.File]::Exists($Python)) 'Expected owned Python.'
$peCheck=Join-Path $build 'compare_pe_text.py'
Need ([IO.File]::Exists($peCheck)) 'Expected build text comparison helper.'
Need ((Sha $raw) -ceq $ExpectedRaw -and (Sha $branded) -ceq $ExpectedBranded -and (Sha $editor) -ceq $ExpectedEditor) 'Exact linked template or editor mismatch.'
Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
$root=Join-Path $prefix ('tq-m3630-linked-'+[Guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $root)) 'Unexpected existing fixture root.'
[void][IO.Directory]::CreateDirectory($root)
$rules=[Collections.Generic.List[string]]::new()
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class M3630LinkedIdentity {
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
function Block([string]$path){
 $name='TRENVOQ-M3630-LINKED-'+[Guid]::NewGuid().ToString('N')
 New-NetFirewallRule -DisplayName $name -Direction Outbound -Program $path -Action Block -Profile Any | Out-Null
 $rules.Add($name)
 $fr=Get-NetFirewallRule -DisplayName $name;$af=$fr|Get-NetFirewallApplicationFilter
 Need ($fr.Enabled -eq 'True' -and $fr.Action -eq 'Block' -and $fr.Direction -eq 'Outbound' -and $af.Program -ieq $path) 'Fixture firewall readback failed.'
}
function Start-Owned([string]$case,[string]$exe,[string]$cwd,[string[]]$argv,[int]$seconds){
 $caseRoot=Join-Path $root $case;Need (!(Test-Path -LiteralPath $caseRoot)) 'Case root reused.'
 [void][IO.Directory]::CreateDirectory($caseRoot)
 $psi=[Diagnostics.ProcessStartInfo]::new();$psi.FileName=$exe;$psi.WorkingDirectory=$cwd;$psi.UseShellExecute=$false;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
 foreach($name in @('APPDATA','LOCALAPPDATA','TEMP','TMP')){
  $dir=Join-Path $caseRoot $name;[void][IO.Directory]::CreateDirectory($dir);$psi.Environment[$name]=$dir
 }
 foreach($arg in $argv){$psi.ArgumentList.Add($arg)}
 $log=Join-Path $caseRoot 'engine.log';$psi.ArgumentList.Add('--log-file');$psi.ArgumentList.Add($log)
 $p=[Diagnostics.Process]::Start($psi);Need ($null -ne $p) 'Owned fixture launch failed.'
 $so=$p.StandardOutput.ReadToEndAsync();$se=$p.StandardError.ReadToEndAsync();$identity=$false;$window=$false;$timedOut=$false
 $timer=[Diagnostics.Stopwatch]::StartNew();$out='';$err='';$code='unknown'
 try{
  while(!$p.HasExited -and $timer.Elapsed.TotalSeconds -lt $seconds){
   $p.Refresh();if($p.HasExited){break}
   $actual=[M3630LinkedIdentity]::Path($p.Handle)
   if(![string]::IsNullOrWhiteSpace($actual)){
    Need ([IO.Path]::GetFullPath($actual) -ieq $exe) 'Handle points to different executable.'
    $identity=$true;$window=$window -or ($p.MainWindowHandle -ne [IntPtr]::Zero)
   }
   Start-Sleep -Milliseconds 100
  }
  $timedOut=!$p.HasExited
 }finally{
  if(!$p.HasExited){
   $actual=[M3630LinkedIdentity]::Path($p.Handle)
   Need ($identity -and $actual -and [IO.Path]::GetFullPath($actual) -ieq $exe) 'Cannot positively identify process for cleanup.'
   $p.Kill($true);Need ($p.WaitForExit(10000)) 'Owned process did not stop.'
  }
  $code=$p.ExitCode;$out=$so.GetAwaiter().GetResult();$err=$se.GetAwaiter().GetResult();$p.Dispose()
 }
 Need ($out.Length -le 1048576 -and $err.Length -le 1048576) 'Unexpected fixture log size.'
 $file='';if([IO.File]::Exists($log)){Need ((Get-Item -LiteralPath $log).Length -le 1048576) 'Fixture log too large.';$file=[IO.File]::ReadAllText($log)}
 $all=$out+"`n"+$err+"`n"+$file
 return [ordered]@{identity=$identity;window=$window;timedOut=$timedOut;code=$code;all=$all}
}
function Probe([string]$case,[string]$exe,[bool]$headless,[string]$driver=''){
 $argv=@('--verbose');if($headless){$argv+= '--headless'}
 if($driver){Need ($driver -ceq 'opengl3_angle') 'Unexpected alternate driver.';$argv+=@('--rendering-driver',$driver)}
 $r=Start-Owned $case $exe (Split-Path -Parent $exe) $argv 30
 $enter=$r.all -match '(?m)^M3630_SYNTH_ENTER\s*$';$ready=$r.all -match '(?m)^M3630_SYNTH_READY native=true\s*$';$frame=[regex]::Match($r.all,'(?m)^M3630_SYNTH_FRAME display=([a-zA-Z0-9_]+)\s*$');$exit=$r.all -match '(?m)^M3630_SYNTH_EXIT\s*$'
 $display=if($frame.Success){$frame.Groups[1].Value}else{'none'}
 $opengl=$r.all -match '(?i)OpenGL API';$angle=$r.all -match '(?i)ANGLE';$renderError=$r.all -match '(?i)Failed to initialize|Unable to initialize video driver|OpenGL.*not supported|Unknown rendering driver|Invalid rendering driver|Could not initialize';$audioError=$r.all -match '(?i)audio.*(failed|error)'
 $good=$r.identity -and !$r.timedOut -and $r.code -eq 0 -and $enter -and $ready -and $frame.Success -and $exit -and ($headless -or ($r.window -and $display -ine 'headless'))
 Write-Host "M3630_LINKED_CASE case=$case headless=$headless driver=$driver identity=$($r.identity) window=$($r.window) timed_out=$($r.timedOut) exit_code=$($r.code) enter=$enter native_ready=$ready frame=$($frame.Success) display=$display script_exit=$exit opengl=$opengl angle=$angle render_error=$renderError audio_error=$audioError result=$good"
 return $good
}
try{
 Block $editor
 Block $guiEditor
 # Export inert fixture from each exact same compiled template. This is not a product pack or app startup proof.
 $project=Join-Path $root 'project';[void][IO.Directory]::CreateDirectory($project)
 foreach($name in @('project.godot','fixture.gd','fixture.tscn')){[IO.File]::Copy((Join-Path $PSScriptRoot $name),(Join-Path $project $name),$false)}
 $import=Start-Owned 'fixture-import' $editor $project @('--headless','--path',$project,'--editor','--import','--quit') 120
 Need (!$import.timedOut -and $import.code -eq 0 -and $import.all -notmatch 'SCRIPT ERROR:|Parse Error:') 'Fixture import failed.'
 foreach($kind in @('raw','branded')){
  $template=if($kind -ceq 'raw'){$raw}else{$branded}
  $tpl=$template.Replace('\','/');Need (!$tpl.Contains('"')) 'Unsafe template path.'
  $preset=@"
[preset.0]
name="Windows Desktop"
platform="Windows Desktop"
runnable=true
advanced_options=false
dedicated_server=false
custom_features="trenvoq_component_candidate"
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""
encryption_include_filters=""
encryption_exclude_filters=""
encrypt_pck=false
encrypt_directory=false
script_export_mode=2
[preset.0.options]
custom_template/debug=""
custom_template/release="$tpl"
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
codesign/enable=false
application/modify_resources=false
"@
  [IO.File]::WriteAllText((Join-Path $project 'export_presets.cfg'),$preset,[Text.UTF8Encoding]::new($false))
  $exe=Join-Path $root ("fixture-$kind.exe")
  $export=Start-Owned ("export-$kind") $editor $project @('--headless','--path',$project,'--export-release','Windows Desktop',$exe) 120
  Need (!$export.timedOut -and $export.code -eq 0 -and [IO.File]::Exists($exe) -and !(Test-Path -LiteralPath ([IO.Path]::ChangeExtension($exe,'.pck'))) -and (Get-AuthenticodeSignature -LiteralPath $exe).Status -eq 'NotSigned') 'Fixture embedded export failed.'
  $textHash=(& $Python -I $peCheck $raw $branded $exe).Trim()
  Need ($LASTEXITCODE -eq 0 -and $textHash -ceq $ExpectedText) 'Fixture engine text differs from exact product engine.'
  $pin=Sha $exe;Write-Host "M3630_LINKED_FIXTURE kind=$kind sha256=$pin text_sha256=$textHash"
  Block $exe
  $h=Probe "$kind-headless" $exe $true
  $v=Probe "$kind-visible" $exe $false
  if($kind -ceq 'branded'){$a=Probe "$kind-visible-angle" $exe $false 'opengl3_angle'}
  Need ((Sha $exe) -ceq $pin) 'Fixture binary changed.'
  Write-Host "M3630_LINKED_SUMMARY kind=$kind headless=$h visible=$v"
 }
 Need ((Sha $raw) -ceq $ExpectedRaw -and (Sha $branded) -ceq $ExpectedBranded -and (Sha $editor) -ceq $ExpectedEditor) 'Original build inputs changed.'
 Write-Host 'M3630_LINKED_CONTROL_FINISHED_NO_PRODUCT_PROOF'
}finally{
 foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop}
 Need ($root.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($root) -cmatch '^tq-m3630-linked-[a-f0-9]{32}$') 'Unsafe cleanup root.'
 if([IO.Directory]::Exists($root)){[IO.Directory]::Delete($root,$true)}
}
Write-Host 'M3630_LINKED_CLEANUP_OK'
