[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repo)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
$branch='refs/heads/work/trenvoq-v1601-renderer-probe-m3610'
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_REF -ceq $branch) 'Wrong runner/ref.'
$claim='10ff171bf564be0faf88d23cdaf084e8afb2fa79'
Need ((& git -C $Repo rev-parse HEAD).Trim() -ceq $env:GITHUB_SHA -and (& git -C $Repo rev-parse HEAD^).Trim() -ceq $claim) 'Wrong checkout/claim.'
$allow=@('.github/workflows/trenvoq-1601-renderer-probe-m3610.yml','build/hosted-1601-m3610/probe.ps1','build/hosted-1601-m3610/fixture.gd','build/hosted-1601-m3610/project.godot')
$changed=@(& git -C $Repo diff --no-renames --name-only $claim HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allow.Count -and @(Compare-Object ($allow|Sort-Object -CaseSensitive) ($changed|Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected source delta.'
Need (@(& git -C $Repo status --porcelain --untracked-files=all).Count -eq 0) 'Dirty checkout.'
$tok=$null;$err=$null;[void][Management.Automation.Language.Parser]::ParseFile($PSCommandPath,[ref]$tok,[ref]$err)
Need ($err.Count -eq 0) 'Native PowerShell parse failed.'
Write-Host 'M3610_PRECHECK_OK_NO_PRODUCT_BUILD'
$root=Join-Path $env:RUNNER_TEMP ('tq-m3610-'+[Guid]::NewGuid().ToString('N'))
$runner=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
Need ($root.StartsWith($runner,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($root) -cmatch '^tq-m3610-[a-f0-9]{32}$' -and !(Test-Path -LiteralPath $root)) 'Unsafe owned root.'
[void][IO.Directory]::CreateDirectory($root)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3610_ROOT=$root"
$rule='TRENVOQ-M3610-'+[Guid]::NewGuid().ToString('N');$ruleOwned=$false
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class M3610ProcessIdentity {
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
function Markers([string]$case,[string]$channel,[string]$data){
    if($null -eq $data){return}
    Need ($data.Length -le 1048576) 'Unexpected diagnostic stream size.'
    $rules=[ordered]@{
      engine='Godot Engine v4\.7\.1';tree='(?m)^M3610_SYNTH_TREE\s*$';frame='(?m)^M3610_SYNTH_FRAME display=[A-Za-z0-9_]+\s*$';exit='(?m)^M3610_SYNTH_EXIT\s*$';
      opengl='(?i)OpenGL API';renderer_error='(?i)(Could not initialize|Cannot create|Failed to initialize|OpenGL.*(not supported|error))';script_error='(?i)SCRIPT ERROR|Parse Error';audio_error='(?i)audio.*(failed|error)'
    }
    foreach($name in $rules.Keys){if([regex]::IsMatch($data,$rules[$name])){Write-Host "M3610_MARKER case=$case channel=$channel name=$name"}}
}
function Probe([string]$case,[bool]$headless){
    $caseRoot=Join-Path $root $case;[void][IO.Directory]::CreateDirectory($caseRoot)
    $app=Join-Path $caseRoot 'Roaming';$local=Join-Path $caseRoot 'Local';$temp=Join-Path $caseRoot 'Temp';$project=Join-Path $caseRoot 'project'
    foreach($d in @($app,$local,$temp,$project)){[void][IO.Directory]::CreateDirectory($d)}
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'project.godot'),(Join-Path $PSScriptRoot 'fixture.gd') -Destination $project
    $log=Join-Path $caseRoot 'engine.log'
    $psi=[Diagnostics.ProcessStartInfo]::new();$psi.FileName=$exe;$psi.WorkingDirectory=$project;$psi.UseShellExecute=$false;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
    $psi.Environment['APPDATA']=$app;$psi.Environment['LOCALAPPDATA']=$local;$psi.Environment['TEMP']=$temp;$psi.Environment['TMP']=$temp
    foreach($arg in @('--path',$project,'--log-file',$log,'--verbose','--script','res://fixture.gd')){$psi.ArgumentList.Add($arg)}
    if($headless){$psi.ArgumentList.Insert(0,'--headless')}
    $p=[Diagnostics.Process]::Start($psi);Need ($null -ne $p) 'Stock process did not start.'
    $identity=$false;$mainEqual=0;$mainMissing=0;$mainDifferent=0;$queryMissing=0;$visibleTitle=$false;$window=$false;$timedOut=$false;$exitCode='unknown';$out='';$stderr=''
    $so=$p.StandardOutput.ReadToEndAsync();$se=$p.StandardError.ReadToEndAsync();$timer=[Diagnostics.Stopwatch]::StartNew()
    try{
        # The Process object/handle was acquired directly from Start, never a PID lookup.
        # The exact executable path must be positively verified before any termination.
        while(!$p.HasExited -and $timer.Elapsed.TotalSeconds -lt 28){
            $p.Refresh();if($p.HasExited){break}
            $actual=[M3610ProcessIdentity]::Path($p.Handle)
            if([string]::IsNullOrWhiteSpace($actual)){$queryMissing++}
            else{
                Need ([IO.Path]::GetFullPath($actual) -ieq $exe) 'Handle points to different executable.'
                $identity=$true
            }
            $oldPath=$null
            try{$oldPath=$p.MainModule.FileName}catch{$oldPath=$null}
            if([string]::IsNullOrWhiteSpace($oldPath)){$mainMissing++}
            elseif([IO.Path]::GetFullPath($oldPath) -ieq $exe){$mainEqual++}else{$mainDifferent++}
            if($identity){$window=$window -or ($p.MainWindowHandle -ne [IntPtr]::Zero);$visibleTitle=$visibleTitle -or ($p.MainWindowTitle -ceq 'TRENVOQ M3610 synthetic diagnostics')}
            Start-Sleep -Milliseconds 250
        }
        if(!$p.HasExited){$timedOut=$true}
    }finally{
        if(!$p.HasExited){
            $current=[M3610ProcessIdentity]::Path($p.Handle)
            Need ($identity -and ![string]::IsNullOrWhiteSpace($current) -and [IO.Path]::GetFullPath($current) -ieq $exe) 'Cannot positively identify process for cleanup; leave disposable runner to stop it.'
            $p.Kill($true);Need ($p.WaitForExit(10000)) 'Owned process did not stop.'
        }
        $exitCode=$p.ExitCode;$out=$so.GetAwaiter().GetResult();$stderr=$se.GetAwaiter().GetResult();$p.Dispose()
    }
    Markers $case 'stdout' $out;Markers $case 'stderr' $stderr
    $fileLog='';if(Test-Path -LiteralPath $log){Need ((Get-Item -LiteralPath $log).Length -le 1048576) 'Log exceeds cap.';$fileLog=[IO.File]::ReadAllText($log);Markers $case 'file' $fileLog}
    $combined=$out+"`n"+$fileLog
    $frame=[regex]::Match($combined,'(?m)^M3610_SYNTH_FRAME display=([A-Za-z0-9_]+)\s*$');$display=if($frame.Success){$frame.Groups[1].Value}else{'none'}
    $good=$identity -and !$timedOut -and $exitCode -eq 0 -and $frame.Success -and $combined.Contains('M3610_SYNTH_EXIT') -and ($headless -or ($window -and $visibleTitle))
    Write-Host "M3610_CASE case=$case headless=$headless result=$good identity=$identity main_equal=$mainEqual main_missing=$mainMissing main_different=$mainDifferent query_missing=$queryMissing window=$window title=$visibleTitle timed_out=$timedOut exit=$exitCode display=$display"
    return $good
}
try{
    $zip=Join-Path $root 'godot.zip'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_win64.exe.zip' -OutFile $zip -TimeoutSec 120
    Need ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -ceq 'c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1') 'Pinned editor mismatch.'
    $unpack=Join-Path $root 'editor';Expand-Archive -LiteralPath $zip -DestinationPath $unpack
    $matches=@(Get-ChildItem -LiteralPath $unpack -Recurse -File -Filter 'Godot_v4.7.1-stable_win64.exe')
    Need ($matches.Count -eq 1) 'Expected exact stock editor executable not found.'
    $exe=[IO.Path]::GetFullPath($matches[0].FullName);$hash=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Host "M3610_PINNED_EDITOR_OK exe_sha=$hash"
    Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
    New-NetFirewallRule -DisplayName $rule -Direction Outbound -Program $exe -Action Block -Profile Any | Out-Null;$ruleOwned=$true
    $fr=Get-NetFirewallRule -DisplayName $rule;$af=$fr|Get-NetFirewallApplicationFilter
    Need ($fr.Enabled -eq 'True' -and $fr.Action -eq 'Block' -and $fr.Direction -eq 'Outbound' -and $af.Program -ieq $exe) 'Firewall readback failed.'
    $ha=Probe 'headless-a' $true;$hb=Probe 'headless-b' $true;$va=Probe 'visible-a' $false;$vb=Probe 'visible-b' $false
    Need ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $hash) 'Stock executable bytes changed.'
    Write-Host "M3610_DIAGNOSTIC_RESULT headless_a=$ha headless_b=$hb visible_a=$va visible_b=$vb NO_PRODUCT_BUILD_NO_UPDATE_NO_RELEASE"
    Need ($ha -and $hb) 'Headless fixture did not establish control; visible results not interpretable.'
    # Visible inability is a recorded diagnostic outcome, not product qualification.
}finally{
    if($ruleOwned){Remove-NetFirewallRule -DisplayName $rule -ErrorAction Stop}
}
