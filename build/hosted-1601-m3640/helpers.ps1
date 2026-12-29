Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class M3640Identity {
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
 $name='TRENVOQ-M3640-ENGINE-'+[Guid]::NewGuid().ToString('N')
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
   $actual=[M3640Identity]::Path($p.Handle)
   if(![string]::IsNullOrWhiteSpace($actual)){
    Need ([IO.Path]::GetFullPath($actual) -ieq $exe) 'Handle points to different executable.'
    $identity=$true;$window=$window -or ($p.MainWindowHandle -ne [IntPtr]::Zero)
   }
   Start-Sleep -Milliseconds 100
  }
  $timedOut=!$p.HasExited
 }finally{
  if(!$p.HasExited){
   $actual=[M3640Identity]::Path($p.Handle)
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
function Probe([string]$case,[string]$exe,[bool]$headless,[bool]$expectedNative,[string]$driver=''){
 $argv=@('--verbose');if($headless){$argv+= '--headless'}
 if($driver){Need ($driver -ceq 'opengl3_angle') 'Unexpected alternate driver.';$argv+=@('--rendering-driver',$driver)}
 $r=Start-Owned $case $exe (Split-Path -Parent $exe) $argv 30
 $enter=$r.all -match '(?m)^M3630_SYNTH_ENTER\s*$';$expectedNativeText=if($expectedNative){'true'}else{'false'};$ready=$r.all -match ('(?m)^M3630_SYNTH_READY native='+$expectedNativeText+'\s*$');$frame=[regex]::Match($r.all,'(?m)^M3630_SYNTH_FRAME display=([a-zA-Z0-9_]+)\s*$');$exit=$r.all -match '(?m)^M3630_SYNTH_EXIT\s*$'
 $display=if($frame.Success){$frame.Groups[1].Value}else{'none'}
 $opengl=$r.all -match '(?i)OpenGL API';$angle=$r.all -match '(?i)ANGLE';$renderError=$r.all -match '(?i)Failed to initialize|Unable to initialize video driver|OpenGL.*not supported|Unknown rendering driver|Invalid rendering driver|Could not initialize';$audioError=$r.all -match '(?i)audio.*(failed|error)'
 $good=$r.identity -and !$r.timedOut -and $r.code -eq 0 -and $enter -and $ready -and $frame.Success -and $exit -and ($headless -or ($r.window -and $display -ine 'headless'))
 Write-Host "M3640_ENGINE_CASE case=$case headless=$headless driver=$driver identity=$($r.identity) window=$($r.window) timed_out=$($r.timedOut) exit_code=$($r.code) enter=$enter native_ready=$ready frame=$($frame.Success) display=$display script_exit=$exit opengl=$opengl angle=$angle render_error=$renderError audio_error=$audioError result=$good"
 return $good
}
