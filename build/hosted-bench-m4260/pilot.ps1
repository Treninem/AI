param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference='Stop'
$rootFull=[IO.Path]::GetFullPath($Root)
$tempFull=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
if (!$rootFull.StartsWith($tempFull,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($rootFull) -cne 'tq-bench-m4260') {throw 'Not job-owned bench root'}
$install=Join-Path $rootFull 'installed'
$exe=Join-Path $install 'AuroraFox.exe'
$model=Join-Path $install 'core_runtime\engine\aurorafox-core.gguf'
if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant() -cne '8a9870fda2e5874d45f69a73348dd794fbd07996aaf58f0eb08c2af2421225a1' -or (Get-FileHash -LiteralPath $model -Algorithm SHA256).Hash.ToLowerInvariant() -cne 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5') {throw 'Exact pilot input payload mismatch'}
$inputFile=Join-Path $PSScriptRoot 'pilot-input.json'
if ((Get-FileHash -LiteralPath $inputFile -Algorithm SHA256).Hash.ToLowerInvariant() -cne '40ed095b609ee7399f84320d80a95801e299b8150e718c39c39c557a3d8eb3c2') {throw 'Pilot input hash mismatch'}
$rows=@(Get-Content -Raw -LiteralPath $inputFile -Encoding utf8 | ConvertFrom-Json)
if($rows.Count -ne 25 -or @($rows.id|Sort-Object -Unique).Count -ne 25 -or @($rows.topic_id|Sort-Object -Unique).Count -ne 25){throw 'Pilot input count mismatch'}
# Never use the installer's profile or any existing profile.
$profileRoot=Join-Path $rootFull 'pilot-profile'
if(Test-Path -LiteralPath $profileRoot){throw 'Pilot profile already exists'}
$env:APPDATA=Join-Path $profileRoot 'Roaming'; $env:LOCALAPPDATA=Join-Path $profileRoot 'Local'
New-Item -ItemType Directory -Force $env:APPDATA,$env:LOCALAPPDATA|Out-Null
$history=Join-Path $env:APPDATA 'Godot\app_userdata\AuroraFox\aurorafox_chats.json'
# No model or program writes. Use only native UIA patterns on exact process controls.
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
if(@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -ne 0){throw 'Firewall profiles must be enabled'}
$allFiles=@(Get-ChildItem -LiteralPath $install -Recurse -Force)
if(@($allFiles|Where-Object {($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0}).Count){throw 'Installed reparse point refused'}
$executables=@($allFiles|Where-Object {!$_.PSIsContainer -and $_.Extension -ieq '.exe'}|ForEach-Object {$_.FullName})
if($executables.Count -lt 3 -or $exe -notin $executables){throw 'Installed executable inventory unexpectedly small'}
$addresses=@('0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff')
$rules=[Collections.Generic.List[string]]::new()
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class M4280Identity {
 [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, EntryPoint="QueryFullProcessImageNameW")]
 private static extern bool Query(IntPtr process, int flags, StringBuilder path, ref int length);
 public static string Path(IntPtr process) {
  var text=new StringBuilder(32768); int n=text.Capacity;
  if(!Query(process,0,text,ref n)) return null;
  return text.ToString();
 }
}
'@
$p=$null; $completed=0; $submitted=0
function Assert-Process {
  $p.Refresh(); if($p.HasExited){throw 'Product exited before pilot completed'}
  $actual=[M4280Identity]::Path($p.Handle)
  if(!$actual -or ![string]::Equals([IO.Path]::GetFullPath($actual),$exe,[StringComparison]::OrdinalIgnoreCase)){throw 'Product process identity unavailable or wrong'}
}
function Read-Chat {
  if(!(Test-Path -LiteralPath $history -PathType Leaf)){return $null}
  try {return (Get-Content -LiteralPath $history -Raw -Encoding utf8 | ConvertFrom-Json -ErrorAction Stop)} catch{return $null}
}
function Get-Active($state){
  if(!$state){return $null}; $matches=@($state.chats|Where-Object {$_.id -ceq $state.active_chat_id}); if($matches.Count -ne 1){return $null}; return $matches[0]
}
function Wait-State([scriptblock]$test,[int]$seconds){
  $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $seconds){
    Assert-Process; $s=Read-Chat; if($s -and (& $test $s)){return $s}; Start-Sleep -Milliseconds 200
  }; return $null
}
function Get-UIRoot {
  Assert-Process; $p.Refresh(); if($p.MainWindowHandle -eq 0){return $null}
  $e=[Windows.Automation.AutomationElement]::FromHandle($p.MainWindowHandle)
  if(!$e -or $e.Current.ProcessId -ne $p.Id){throw 'UI root identity mismatch'}; return $e
}
function Find-Control($root,[string]$kind){
  $matches=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
  foreach($e in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
    try { $c=$e.Current; if($c.ProcessId -ne $p.Id -or !$c.IsEnabled -or $c.IsOffscreen){continue}
      $isButton=$c.ControlType -eq [Windows.Automation.ControlType]::Button
      $isEdit=$c.ControlType -in @([Windows.Automation.ControlType]::Edit,[Windows.Automation.ControlType]::Document)
      $ok=switch($kind){
        'new' {$isButton -and ($c.Name -ceq 'Новый чат' -or $c.AutomationId -cin @('NewChatButton','SidebarIconNewChat'))}
        'send' {$isButton -and ($c.Name -ceq 'Отправить' -or $c.HelpText -ceq 'Отправить' -or $c.AutomationId -ceq 'SendButton')}
        'input' {$isEdit -and ($c.AutomationId -ceq 'MessageInput' -or $c.Name -ceq 'Текст сообщения' -or $c.Name -like 'Сообщение для *' -or $c.HelpText -like 'Сообщение для *')}
        default {throw 'Unknown control selector'}
      }; if($ok){$matches.Add($e)}
    } catch [Windows.Automation.ElementNotAvailableException] {continue}
  }
  # Historical exact source: only the regular and icon-rail new-chat controls invoke the same handler.
  # Choose the widest exact match when both are exposed, but never accept more than two.
  if($kind -ceq 'new'){
    if($matches.Count -lt 1 -or $matches.Count -gt 2){return $null}
    if($matches.Count -eq 2){
      if(@($matches|Where-Object {$_.Current.Name -cne 'Новый чат'}).Count){return $null}
      return @($matches|Sort-Object -Property @{Expression={$_.Current.BoundingRectangle.Width};Descending=$true})[0]
    }
  }
  if($matches.Count -ne 1){return $null}; return $matches[0]
}
function Wait-Control([string]$kind,[int]$seconds){
  $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $seconds){
    $rootUi=Get-UIRoot; if($rootUi){$control=Find-Control $rootUi $kind; if($control){return $control}}
    Start-Sleep -Milliseconds 250
  }; return $null
}
function Write-UIEvidence([string]$stage){
    $rootUi=Get-UIRoot; if(!$rootUi){return}
    $details=[Collections.Generic.List[object]]::new()
    foreach($e in $rootUi.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
      if($details.Count -ge 60){break}
      try{
        $c=$e.Current; if($c.ProcessId -ne $p.Id){continue}
        $n=[string]$c.Name; if($n.Length -gt 120){$n=$n.Substring(0,120)}
        $id=[string]$c.AutomationId; if($id.Length -gt 120){$id=$id.Substring(0,120)}
        $help=[string]$c.HelpText; if($help.Length -gt 120){$help=$help.Substring(0,120)}
        $details.Add([ordered]@{type=$c.ControlType.ProgrammaticName; name=$n; automation_id=$id; help=$help; enabled=$c.IsEnabled; offscreen=$c.IsOffscreen; patterns=@($e.GetSupportedPatterns()|ForEach-Object {$_.ProgrammaticName})})
      } catch [Windows.Automation.ElementNotAvailableException] {continue}
    }
    Write-Host ('M4310_OWNED_UI_METADATA stage='+$stage+' '+(ConvertTo-Json -InputObject @($details.ToArray()) -Compress -Depth 4))
}
function Invoke-Exact($element){
  Assert-Process; if(!$element -or $element.Current.ProcessId -ne $p.Id -or !$element.Current.IsEnabled -or $element.Current.IsOffscreen){throw 'UI target unavailable'}
  $pattern=$null; if(!$element.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){throw 'Native InvokePattern unavailable'}
  $pattern.Invoke()
}
function Set-ExactText($element,[string]$text){
  Assert-Process; if(!$element -or $element.Current.ProcessId -ne $p.Id -or !$element.Current.IsEnabled -or $element.Current.IsOffscreen){throw 'Native composer identity unavailable'}
  $pattern=$null; if(!$element.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern) -or $pattern.Current.IsReadOnly){throw 'Native writable ValuePattern unavailable'}
  $pattern.SetValue($text)
  if($pattern.Current.Value -cne $text){throw 'Exact composer value readback mismatch'}
}
try {
  foreach($program in $executables){
    $name='TQBenchM4280-'+[Guid]::NewGuid().ToString('N')
    New-NetFirewallRule -DisplayName $name -Direction Outbound -Program $program -Action Block -Profile Any -RemoteAddress $addresses | Out-Null
    $rules.Add($name)
    $read=Get-NetFirewallRule -DisplayName $name
    if($read.Enabled -ne 'True' -or $read.Action -ne 'Block' -or $read.Direction -ne 'Outbound' -or ![string]::Equals(($read|Get-NetFirewallApplicationFilter).Program,$program,[StringComparison]::OrdinalIgnoreCase)){throw 'Executable firewall readback mismatch'}
    $addr=@(($read|Get-NetFirewallAddressFilter).RemoteAddress)
    $addrFile=Join-Path $rootFull 'pilot-firewall.json'; ConvertTo-Json -InputObject $addr -Compress | Set-Content -LiteralPath $addrFile -Encoding utf8
    python (Join-Path $PSScriptRoot 'firewall_verify.py') $addrFile
    if($LASTEXITCODE -ne 0){throw 'Executable firewall address readback failed'}
  }
  Write-Host "M4280_ALL_INSTALLED_EXE_FIREWALLED count=$($rules.Count)"
  # Actual unchanged installed executable; documented accessibility activation only, not a default-start qualification.
  $p=Start-Process -FilePath $exe -ArgumentList @('--accessibility','always') -WorkingDirectory $install -PassThru
  Assert-Process
  Write-Host 'M4300_ACCESSIBILITY_ALWAYS exact_installed_exe=true nondefault_launch=true'
  $state=Wait-State {param($s) $c=Get-Active $s; $c -and @($c.messages).Count -eq 0} 180
  if(!$state){throw 'No app-authored fresh empty chat after startup; no question submitted'}
  # Send intentionally does not exist in the visible UI while the composer is empty.
  $composer=Wait-Control 'input' 90
  if(!$composer){Write-UIEvidence 'input'; throw 'Exact native composer not identified; no blind input'}
  $valuePattern=$null
  if(!$composer.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$valuePattern) -or $valuePattern.Current.IsReadOnly){Write-UIEvidence 'input-pattern'; throw 'Native writable ValuePattern unavailable'}
  if([string]$valuePattern.Current.Value -cne ''){throw 'Fresh composer not empty'}
  Write-Host 'M4310_EXACT_NATIVE_COMPOSER_IDENTIFIED empty=true'
  $prior=''
  foreach($row in $rows){
    $state=Read-Chat; $chat=Get-Active $state
    if(!$chat){throw 'No current active chat'}
    if($prior){$new=Wait-Control 'new' 20; if(!$new){Write-UIEvidence 'new';throw 'Exact new-chat control unavailable'}; Invoke-Exact $new;$state=Wait-State {param($s) $c=Get-Active $s; $c -and $c.id -cne $prior -and @($c.messages).Count -eq 0} 20; if(!$state){throw 'New empty chat not persisted'}; $chat=Get-Active $state}
    if(@($chat.messages).Count -ne 0 -or $chat.id -ceq $prior){throw 'Chat not newly empty'}
    $cid=[string]$chat.id; $composer=Wait-Control 'input' 20
    if(!$composer){Write-UIEvidence 'input';throw 'Exact native composer unavailable'}
    try {Set-ExactText $composer ([string]$row.prompt)} catch {Write-UIEvidence 'set-text'; throw}
    Write-Host "M4310_EXACT_VALUE_READBACK id=$($row.id)"
    $send=Wait-Control 'send' 20
    if(!$send){Write-UIEvidence 'send-after-text';throw 'Exact visible send control unavailable after typed value; no blind input'}
    $composer=Wait-Control 'input' 5; $verify=$null
    if(!$composer -or !$composer.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$verify) -or $verify.Current.Value -cne [string]$row.prompt){throw 'Composer changed before send'}
    Write-Host "M4310_EXACT_SEND_IDENTIFIED id=$($row.id)"
    $elapsed=[Diagnostics.Stopwatch]::StartNew(); Invoke-Exact $send
    $s=Wait-State {param($s) $c=Get-Active $s; $c -and $c.id -ceq $cid -and @($c.messages).Count -ge 1} 20
    if(!$s){throw 'Submission not confirmed by application storage'}
    $c=Get-Active $s; $u=@($c.messages)[0]
    if($u.role -cne 'user' -or $u.content -cne $row.prompt -or $u.metadata.input_origin -cne 'typed'){throw 'Persisted typed prompt does not match frozen input'}
    $submitted++; Write-Host "M4280_SUBMITTED id=$($row.id)"
    $s=Wait-State {param($s) $c=Get-Active $s; $c -and $c.id -ceq $cid -and @($c.messages).Count -ge 2} 180
    if(!$s){Write-Host "M4280_TIMEOUT id=$($row.id) elapsed_ms=$($elapsed.ElapsedMilliseconds)";break}
    $c=Get-Active $s; $a=@($c.messages)[1]; $u=@($c.messages)[0]
    if(@($c.messages).Count -ne 2 -or $u.role -cne 'user' -or $u.content -cne $row.prompt -or $a.role -cne 'assistant' -or !$a.id -or $a.id -ceq $u.id -or $a.metadata.app_version -notmatch '^V?1\.5\.0\.3$'){throw 'Unexpected application-authored answer evidence'}
    $completed++; $prior=$cid
    $result=[ordered]@{id=$row.id; elapsed_ms=$elapsed.ElapsedMilliseconds; answer=[string]$a.content; origin=[string]$a.metadata.response_origin; core_failed=[bool]$a.metadata.core_failed; version=[string]$a.metadata.app_version}
    # Only public synthetic question output, no profile paths, messages from users, tokens, or uploads.
    if($result.answer.Length -gt 12000){throw 'Unexpectedly large synthetic answer; not printed'}
    Write-Host ('M4280_ANSWER '+($result|ConvertTo-Json -Compress -Depth 4))
  }
} finally {
  Write-Host "M4280_PILOT_SUMMARY submitted=$submitted completed=$completed planned=25"
  # Close only job-owned process images; keep network block until processes stop.
  $prefix=$install.TrimEnd('\')+'\'
  Get-CimInstance Win32_Process | Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)} | ForEach-Object {
    $again=Get-CimInstance Win32_Process -Filter ('ProcessId='+$_.ProcessId)
    if($again -and $again.ExecutablePath -ceq $_.ExecutablePath -and $again.CreationDate -eq $_.CreationDate){Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue}
  }
  Start-Sleep -Seconds 2
  if(@(Get-CimInstance Win32_Process|Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)}).Count){throw 'Owned process cleanup not verified; network blocks retained'}
  foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop}
  Write-Host 'M4280_PILOT_PROCESS_CLEANUP_OK'
}
