[CmdletBinding()]
param([Parameter(Mandatory)][string]$Exe,
      [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedSha256,
      [Parameter(Mandatory)][string]$Source)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) {if(!$ok){throw $why}}
function Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and $env:CI -ceq 'true' -and $env:GITHUB_ACTIONS -ceq 'true' -and
      $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and
      $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-completion-observation-qualification') 'Exact disposable hosted job only.'
foreach($name in @('GH_TOKEN','GITHUB_TOKEN','AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64','AURORA_ANDROID_KEYSTORE_BASE64')){
    Need (![Environment]::GetEnvironmentVariable($name,'Process')) 'Credentials prohibited.'
}
$runner=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$original=(Resolve-Path -LiteralPath $Exe).Path
Need ($original.StartsWith($runner,[StringComparison]::OrdinalIgnoreCase) -and (Sha $original) -ceq $ExpectedSha256 -and
    (Get-AuthenticodeSignature -LiteralPath $original).Status -eq 'NotSigned') 'Exact unsigned artifact required.'
Need ((& git -C $Source rev-parse HEAD).Trim() -ceq '918842fc6cd1aff191f3bd169b7036d11715e3eb') 'Wrong exact product.'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
$knownLocal=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$knownRoaming=[Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
Need ($knownLocal -and $knownRoaming -and !(Test-Path -LiteralPath $key) -and
      !(Test-Path -LiteralPath (Join-Path $knownLocal 'TRENVOQ.ManagedUpdate'))) 'Existing installation or managed state; refuse.'
$defaultLog=Join-Path $knownRoaming 'Godot/app_userdata/AuroraFox/logs/aurora_update.log'
function Stamp([string]$path){
    if([IO.File]::Exists($path)){return (Get-Item -LiteralPath $path).LastWriteTimeUtc.Ticks}
    return -1
}
$defaultStamp=Stamp $defaultLog
$root=Join-Path $runner ('tq-m3620-'+[Guid]::NewGuid().ToString('N'))
$install=Join-Path $root 'custom install'
$live=Join-Path $install 'AuroraFox.exe'
$rule='TRENVOQ-M3620-'+[Guid]::NewGuid().ToString('N')
$createdKey=$false; $createdRule=$false
[void][IO.Directory]::CreateDirectory($install)
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class M3620ProcessIdentity {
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
# No raw logs leave the runner. Only bounded known markers and public res:// locations.
function ReadBounded([string]$path){
    if(![IO.File]::Exists($path)){return ''}
    $f=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try{
        $cap=[Math]::Min([long]1048576,$f.Length)
        $buf=[byte[]]::new([int]$cap)
        $n=$f.Read($buf,0,$buf.Length)
        if($f.Length -gt $cap){Write-Host 'M3620_LOG_CAPPED=true'}
        return [Text.Encoding]::UTF8.GetString($buf,0,$n)
    }finally{$f.Dispose()}
}
function Markers([string]$case,[string]$channel,[string]$data){
    $known=[ordered]@{
        claim_rejected='bound component startup claim rejected; no readiness proof emitted'
        claim_accepted='bound component startup claim accepted'
        legacy_ready='post-update health marker written after main and autonomy startup'
        main_not_current='main_scene_not_current'
        main_not_ready='main_scene_not_ready'
        composer_not_ready='normal_composer_not_ready'
        controls_not_ready='window_controls_not_ready'
        autonomy_guard_missing='autonomy_guard_not_present'
        preferences_not_applied='startup_preferences_not_applied'
        autonomy_services_missing='autonomy_services_not_bound'
        autonomy_guard_unbound='autonomy_guard_not_bound'
        autonomy_timer_stopped='autonomy_timer_not_running'
        autonomy_recovery_blocked='autonomy_recovery_blocked'
        output_unavailable='post-update startup proof output unavailable'
        output_atomic_failure='post-update startup proof could not be written atomically'
        script_error='SCRIPT ERROR:'
        parse_error='Parse Error:'
        rendering_error='Failed to initialize|Unable to initialize video driver|OpenGL.*not supported|Vulkan.*not supported|Could not initialize'
        held_start='startup is held|startup held|startup admission'
        godot_engine='Godot Engine'
        angle='ANGLE'
        opengl='OpenGL API'
        audio_error='(?i)audio.*(failed|error)'
    }
    foreach($kv in $known.GetEnumerator()){
        if([regex]::IsMatch($data,$kv.Value,[Text.RegularExpressions.RegexOptions]::IgnoreCase)){
            Write-Host "M3620_MARKER case=$case channel=$channel name=$($kv.Key)"
        }
    }
    $locations=@([regex]::Matches($data,'res://[a-zA-Z0-9_./-]{1,180}\.gd:\d{1,6}') | ForEach-Object {$_.Value} | Sort-Object -Unique | Select-Object -First 12)
    foreach($location in $locations){Write-Host "M3620_SOURCE_LOCATION case=$case channel=$channel location=$location"}
}
# Read-only actual GUI accessibility gate before any signing or inference.
function Test-OwnedComposer([Diagnostics.Process]$p){
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $lastCount=0; $lastOwned=0
    while(!$p.HasExited -and $watch.Elapsed.TotalSeconds -lt 30){
        $p.Refresh()
        if($p.HasExited){break}
        Need ([M3620ProcessIdentity]::Path($p.Handle) -ieq $live) 'AccessKit process identity changed.'
        if($p.MainWindowHandle -eq [IntPtr]::Zero){Start-Sleep -Milliseconds 250;continue}
        try{
            $u=[Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
            Need ($u -and $u.Current.ProcessId -eq $p.Id) 'AccessKit UI root identity changed.'
            $matches=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
            $lastOwned=0
            foreach($e in $u.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
                try{
                    $c=$e.Current
                    if($c.ProcessId -ne $p.Id){continue}
                    $lastOwned++
                    if(!$c.IsEnabled -or $c.IsOffscreen){continue}
                    $isEdit=$c.ControlType -in @([Windows.Automation.ControlType]::Edit,[Windows.Automation.ControlType]::Document)
                    if($isEdit -and ($c.AutomationId -ceq 'MessageInput' -or $c.Name -ceq 'Текст сообщения' -or $c.Name -like 'Сообщение для *' -or $c.HelpText -like 'Сообщение для *')){$matches.Add($e)}
                }catch [Windows.Automation.ElementNotAvailableException]{continue}
            }
            $lastCount=$matches.Count
            if($lastCount -eq 1){
                $e=$matches[0]
                $v=$null; $t=$null; $readable=$false; $contents=$null
                if($e.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$v)){$readable=$true;$contents=[string]$v.Current.Value}
                elseif($e.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$t)){$readable=$true;$contents=[string]$t.DocumentRange.GetText(-1)}
                if($readable -and $contents -ceq ''){
                    Write-Host "M3810_ACCESSKIT_OWNED_COMPOSER_OK descendants=$lastOwned matches=$lastCount readable=true empty=true NO_INPUT_SENT"
                    return $true
                }
            }
        }catch [Windows.Automation.ElementNotAvailableException]{}
        Start-Sleep -Milliseconds 250
    }
    Write-Host "M3810_ACCESSKIT_OWNED_COMPOSER_MISSING descendants=$lastOwned matches=$lastCount NO_INPUT_SENT"
    return $false
}
function Invoke-Case([string]$case,[bool]$headless,[bool]$boundNegative,[bool]$dummyAudio,[bool]$explicitAngle=$false,[bool]$accessKit=$false){
    $caseRoot=Join-Path $root $case
    $roaming=Join-Path $caseRoot 'Roaming';$local=Join-Path $caseRoot 'Local';$temp=Join-Path $caseRoot 'Temp'
    $profile=Join-Path $roaming 'Godot/app_userdata/AuroraFox'
    foreach($p in @($roaming,$local,$temp,$profile)){[void][IO.Directory]::CreateDirectory($p)}
    $settings=Join-Path $profile 'aurora_update_settings.json'
    [IO.File]::WriteAllText($settings,'{"auto_check":false,"auto_download":false,"auto_apply":false,"channel":"stable"}')
    if($accessKit){
        [IO.File]::WriteAllText((Join-Path $profile 'aurorafox_chats.json'),'{"active_chat_id":"fixture-chat","chats":[{"id":"fixture-chat","title":"Fixture history","created_at":"2026-12-28T00:00:00","updated_at":"2026-12-28T00:00:00","messages":[{"id":"fixture-msg","role":"user","content":"synthetic persisted message","attachments":[],"time":"2026-12-28T00:00:00","metadata":{},"feedback":{}}],"attachments":[]}]}')
        [IO.File]::WriteAllText((Join-Path $profile 'aurora_voice_settings.json'),'{"enabled":false,"auto_speak":false,"startup_greeting":false,"mic_mode":"off"}')
    }
    $godotLog=Join-Path $caseRoot 'engine.log'
    $updateLog=Join-Path $profile 'logs/aurora_update.log'
    $health=Join-Path $profile 'updates/health-1.6.1.0.ok'
    Need (!(Test-Path -LiteralPath $health)) 'Unexpected existing diagnostic receipt.'
    $nonce=[Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N')
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$live; $psi.WorkingDirectory=$install
    $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $psi.Environment['APPDATA']=$roaming;$psi.Environment['LOCALAPPDATA']=$local
    $psi.Environment['TEMP']=$temp;$psi.Environment['TMP']=$temp
    foreach($name in @('AURORAFOX_INSTALLED_SMOKE_MODE','AURORAFOX_KNOWLEDGE_SMOKE_RESULT')){
        [void]$psi.Environment.Remove($name)
    }
    if($headless){$psi.ArgumentList.Add('--headless')}
    if($dummyAudio){$psi.ArgumentList.Add('--audio-driver');$psi.ArgumentList.Add('Dummy')}
    if($explicitAngle){$psi.ArgumentList.Add('--rendering-driver');$psi.ArgumentList.Add('opengl3_angle')}
    if($accessKit){$psi.ArgumentList.Add('--accessibility');$psi.ArgumentList.Add('always')}
    foreach($a in @('--log-file',$godotLog,'--verbose','--')){$psi.ArgumentList.Add($a)}
    if($boundNegative){
        foreach($a in @('--trenvoq-component-ready','1.6.1.0',$nonce)){$psi.ArgumentList.Add($a)}
    }else{
        foreach($a in @('--aurora-update-health',$health,'--aurora-update-version','1.6.1.0','--aurora-update-nonce',$nonce)){$psi.ArgumentList.Add($a)}
    }
    Write-Host "M3620_CASE_START case=$case headless=$headless dummy_audio=$dummyAudio bound_negative=$boundNegative"
    $p=[Diagnostics.Process]::Start($psi)
    Need ($null -ne $p) 'Process did not start.'
    $stdout=$p.StandardOutput.ReadToEndAsync();$stderr=$p.StandardError.ReadToEndAsync()
    $composer=$false;$identity=$false;$queryMissing=0;$mainMissing=0;$mainDifferent=0
    $wasAlive=$false; $titleMatched=$false; $windowSeen=$false; $validReceipt=$false; $rejected=$false; $firstRejectedAt=-1
    try{
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $next=0
        while(!$p.HasExited -and $timer.Elapsed.TotalSeconds -lt 80){
            $p.Refresh()
            if($p.HasExited){break}
            $actual=[M3620ProcessIdentity]::Path($p.Handle)
            if([string]::IsNullOrWhiteSpace($actual)){$queryMissing++}
            else{
                Need ([IO.Path]::GetFullPath($actual) -ieq $live) 'Handle points to different executable.'
                $identity=$true
            }
            $oldPath=$null
            try{$oldPath=$p.MainModule.FileName}catch{$oldPath=$null}
            if([string]::IsNullOrWhiteSpace($oldPath)){$mainMissing++}
            elseif([IO.Path]::GetFullPath($oldPath) -ine $live){$mainDifferent++}
            if(!$identity){Start-Sleep -Milliseconds 250;continue}
            $wasAlive=$true
            $windowSeen=$windowSeen -or $p.MainWindowHandle -ne [IntPtr]::Zero
            $titleMatched=$titleMatched -or $p.MainWindowTitle -ceq 'TRENVOQ AI'
            [string]$log=ReadBounded $updateLog
            $rejected=$rejected -or $log.Contains('bound component startup claim rejected; no readiness proof emitted')
            if([IO.File]::Exists($health)){
                Need (!$boundNegative) 'Unbacked component claim unexpectedly wrote legacy receipt.'
                Need ((Get-Item -LiteralPath $health).Length -le 512) 'Unexpected receipt size.'
                $validReceipt=([IO.File]::ReadAllText($health) -ceq "ok|1.6.1.0|$nonce|$($p.Id)")
                Need $validReceipt 'Incorrect real legacy receipt.'
                break
            }
            # Rejection is a normal logged return, not process exit, in the exact product.
            if($boundNegative -and $rejected){
                if($firstRejectedAt -lt 0){$firstRejectedAt=$timer.Elapsed.TotalSeconds}
                if($timer.Elapsed.TotalSeconds -ge ($firstRejectedAt+3)){break}
            }
            if($timer.Elapsed.TotalSeconds -ge $next){
                Write-Host "M3620_STATE case=$case elapsed=$([int]$timer.Elapsed.TotalSeconds) alive=true window=$windowSeen main_title=$titleMatched engine_log=$([IO.File]::Exists($godotLog)) updater_log=$([IO.File]::Exists($updateLog))"
                $next+=10
            }
            Start-Sleep -Milliseconds 500
        }
        # A receipt is only evidence from the exact process, including if it exited between polls.
        if($identity){
            [string]$lastLog=ReadBounded $updateLog
            $rejected=$rejected -or $lastLog.Contains('bound component startup claim rejected; no readiness proof emitted')
            if([IO.File]::Exists($health)){
                Need (!$boundNegative) 'Unbacked component claim unexpectedly wrote legacy receipt.'
                Need ((Get-Item -LiteralPath $health).Length -le 512) 'Unexpected receipt size.'
                $validReceipt=([IO.File]::ReadAllText($health) -ceq "ok|1.6.1.0|$nonce|$($p.Id)")
                Need $validReceipt 'Incorrect real legacy receipt.'
            }
        }
        if($accessKit -and $validReceipt -and $identity -and !$p.HasExited){
            $composer=Test-OwnedComposer $p
            if($composer){& (Join-Path $PSScriptRoot 'native-ui-review.ps1') -Process $p -Live $live -ExpectedSha256 $ExpectedSha256 -Source $Source -Evidence (Join-Path $env:RUNNER_TEMP 'tq-1610-ui-evidence')}
        }
        $ended=$p.HasExited
        $code=if($ended){$p.ExitCode}else{'still-running'}
        Write-Host "M3620_CASE case=$case identity=$identity query_missing=$queryMissing main_missing=$mainMissing main_different=$mainDifferent alive_seen=$wasAlive window_seen=$windowSeen main_title=$titleMatched exited=$ended code=$code reject_marker=$rejected legacy_receipt=$validReceipt"
    }finally{
        if(!$p.HasExited){
            $current=[M3620ProcessIdentity]::Path($p.Handle)
            Need ($identity -and ![string]::IsNullOrWhiteSpace($current) -and [IO.Path]::GetFullPath($current) -ieq $live) 'Cannot positively identify process for cleanup; leave disposable runner to stop it.'
            $p.Kill($true);Need ($p.WaitForExit(10000)) 'Owned process did not stop.'
        }
        $nativeOut=$stdout.GetAwaiter().GetResult()
        $nativeErr=$stderr.GetAwaiter().GetResult()
        Markers $case 'stdout' $nativeOut
        Markers $case 'stderr' $nativeErr
        $p.Dispose()
    }
    Markers $case 'engine_file' (ReadBounded $godotLog)
    Markers $case 'updater_file' (ReadBounded $updateLog)
    $logs=@(Get-ChildItem -LiteralPath $roaming -File -Recurse -Force | Where-Object {$_.Name -ceq 'aurora_update.log'})
    Write-Host "M3620_PROFILE case=$case known_expected_profile=$([IO.Directory]::Exists((Join-Path $profile 'logs'))) update_log_count=$($logs.Count) default_log_unchanged=$((Stamp $defaultLog) -eq $defaultStamp)"
    Need ((Stamp $defaultLog) -eq $defaultStamp) 'Unexpected default profile log write.'
    # Missing marker is a diagnostic result; do not call it a successful qualification.
    return [ordered]@{case=$case;bound_negative=$boundNegative;headless=$headless;rejected=$rejected;visible_title=$titleMatched;visible_window=$windowSeen;legacy_receipt=$validReceipt;identity=$identity;dummy_audio=$dummyAudio;code=$code;composer=$composer}
}
try{
    [IO.File]::Copy($original,$live,$false)
    Need ((Sha $live) -ceq $ExpectedSha256) 'Candidate copy mismatch.'
    Need (!(Test-Path -LiteralPath $key)) 'Existing registration appeared.'
    $reg=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryView]::Registry64)
    try{
        $entry=$reg.CreateSubKey($key.Substring('HKCU:\'.Length))
        Need ($null -ne $entry) 'Registration failed.'
        $createdKey=$true
        try{$entry.SetValue('InstallLocation',$install,[Microsoft.Win32.RegistryValueKind]::String)}finally{$entry.Dispose()}
    }finally{$reg.Dispose()}
    Need ((Get-ItemPropertyValue -LiteralPath $key -Name InstallLocation) -ceq $install) 'Registration readback mismatch.'
    Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
    New-NetFirewallRule -DisplayName $rule -Direction Outbound -Program $live -Action Block -Profile Any | Out-Null
    $createdRule=$true
    $fr=Get-NetFirewallRule -DisplayName $rule;$af=$fr | Get-NetFirewallApplicationFilter
    Need ($fr.Enabled -eq 'True' -and $fr.Action -eq 'Block' -and $fr.Direction -eq 'Outbound' -and $af.Program -ieq $live) 'Firewall readback failed.'
    $headless=Invoke-Case 'headless-legacy' $true $false $false
    $visible=Invoke-Case 'visible-legacy' $false $false $false
    $dummy=Invoke-Case 'visible-legacy-dummy' $false $false $true
    $angle=Invoke-Case 'visible-legacy-explicit-angle' $false $false $false $true
    $accessible=Invoke-Case 'visible-accesskit-composer' $false $false $false $false $true
    $negative=Invoke-Case 'visible-bound-negative' $false $true $false
    Need ((Sha $live) -ceq $ExpectedSha256 -and (Sha $original) -ceq $ExpectedSha256) 'Candidate changed.'
    Write-Host "M3620_DIAGNOSTIC_RESULT invalid_claim_rejected=$($negative.rejected) visible_main_title=$($visible.visible_title) visible_actual_legacy_receipt=$($visible.legacy_receipt) headless_actual_legacy_receipt=$($headless.legacy_receipt) dummy_actual_legacy_receipt=$($dummy.legacy_receipt) identities=$($headless.identity),$($visible.identity),$($dummy.identity),$($negative.identity) NO_COMPONENT_COMMIT"
    Write-Host "M3720_REAL_PRODUCT_RESULTS visible_window=$($visible.visible_window) visible_title=$($visible.visible_title) visible_receipt=$($visible.legacy_receipt) dummy_window=$($dummy.visible_window) dummy_receipt=$($dummy.legacy_receipt) explicit_angle_window=$($angle.visible_window) explicit_angle_receipt=$($angle.legacy_receipt) invalid_rejected=$($negative.rejected) invalid_exit=$($negative.code) headless_receipt=$($headless.legacy_receipt)"
    Need ($headless.identity -and $headless.legacy_receipt -and $visible.identity -and $visible.visible_window -and $visible.legacy_receipt -and $dummy.identity -and $dummy.visible_window -and $dummy.legacy_receipt -and $angle.identity -and $angle.visible_window -and $angle.legacy_receipt -and $negative.identity -and $negative.rejected -and !$negative.legacy_receipt) 'Actual product startup gates not all qualified.'
    Need ($accessible.identity -and $accessible.visible_window -and $accessible.legacy_receipt -and $accessible.composer) 'Actual unsigned composer accessibility gate refused; do not sign.'
    Write-Host 'M3720_REAL_UNSIGNED_PRODUCT_DIRECT_GATES_OK_NO_COMPONENT_COMMIT'
}finally{
    if($createdKey){
        Need ((Get-ItemPropertyValue -LiteralPath $key -Name InstallLocation) -ceq $install) 'Registration changed, refusing cleanup.'
        Remove-Item -LiteralPath $key -Force -ErrorAction Stop
    }
    if($createdRule){Remove-NetFirewallRule -DisplayName $rule -ErrorAction Stop}
    Need ($root.StartsWith($runner,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($root) -cmatch '^tq-m3620-[a-f0-9]{32}$') 'Unsafe cleanup root.'
    if([IO.Directory]::Exists($root)){[IO.Directory]::Delete($root,$true)}
}
Need (!(Test-Path -LiteralPath $key) -and !(Test-Path -LiteralPath (Join-Path $knownLocal 'TRENVOQ.ManagedUpdate'))) 'Unexpected residual native state.'
Write-Host 'M3620_OWNED_CLEANUP_OK'
