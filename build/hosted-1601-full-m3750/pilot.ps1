[CmdletBinding()]
param([Parameter(Mandatory)][string]$Offer,[Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Install,[Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Profile)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$file) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() }
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1603-compact-qualification') 'Exact disposable runner required.'
Need ([string]::IsNullOrEmpty($env:UPDATE_KEY_B64)) 'Signing key must not reach runtime.'
Need ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA) 'STA clipboard guard requires native STA worker.'
Add-Type -AssemblyName System.Windows.Forms, UIAutomationClient, UIAutomationTypes
$rootFull=[IO.Path]::GetFullPath($Root)
$knownLocal=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$knownRoaming=[Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)
$installExpected=Join-Path $knownLocal 'Programs/AuroraFox'
$profileExpected=Join-Path $knownRoaming 'Godot/app_userdata/AuroraFox'
Need ($knownLocal -and $knownRoaming -and [IO.Path]::GetFullPath($Install) -ieq $installExpected -and [IO.Path]::GetFullPath($Profile) -ieq $profileExpected -and $rootFull -ieq (Join-Path $env:RUNNER_TEMP 'tq-full-prior-m3750')) 'Unexpected native root or profile.'
$exe=Join-Path $installExpected 'AuroraFox.exe'
$history=Join-Path $profileExpected 'aurorafox_chats.json'
$manifest=Join-Path $Offer 'update.json'
& openssl dgst -sha256 -verify (Join-Path $Source 'update/release_public.pub') -signature (Join-Path $Offer 'update.sig') $manifest
Need ($LASTEXITCODE -eq 0 -and (Sha $manifest) -ceq $env:TQ_UNSIGNED_MANIFEST_SHA) 'Manifest signature/identity mismatch.'
$m=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$d=$m.windows_components.descriptor
Need ($m.version -ceq '1.6.0.3' -and $d.target_version -ceq '1.6.0.3' -and $d.target_commit -ceq '5b0aefae4ec635cca6d7c5542046199c1a3d4387') 'Unexpected exact candidate.'
Need (@($d.files).Count -eq 3) 'Unexpected signed inventory.'
foreach($path in @('AuroraFox.exe','core_runtime/engine/aurorafox-core.gguf','core_runtime/engine/llama-server.exe')){
  Need (@($d.files | Where-Object path -CEQ $path).Count -eq 1) 'Missing or duplicate signed inventory path.'
}
Need ((& git -C $Source rev-parse HEAD).Trim() -ceq '5b0aefae4ec635cca6d7c5542046199c1a3d4387') 'Wrong exact candidate source.'
foreach($name in @('AURORAFOX_INSTALLED_SMOKE_MODE','AURORAFOX_KNOWLEDGE_SMOKE_RESULT')){
  Need ([string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name,'Process'))) 'Smoke fixture environment present.'
}
foreach($row in @($d.files)){
  Need ($row.path -cin @('AuroraFox.exe','core_runtime/engine/aurorafox-core.gguf','core_runtime/engine/llama-server.exe')) 'Unknown signed path.'
  $f=Join-Path $installExpected $row.path
  Need ([IO.File]::Exists($f) -and !((Get-Item -LiteralPath $f).Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Get-Item -LiteralPath $f).Length -eq [long]$row.size -and (Sha $f) -ceq $row.sha256) 'Current signed file mismatch.'
}
$seed=Get-Content -LiteralPath $history -Raw | ConvertFrom-Json
Need ($seed.active_chat_id -ceq 'fixture-chat' -and @($seed.chats).Count -eq 1 -and $seed.chats[0].messages[0].id -ceq 'fixture-msg' -and $seed.chats[0].messages[0].content -ceq 'synthetic persisted message') 'Prior synthetic history missing.'
$rows=@(
  @{id='M3890-M001';kind='model';prompt='Как называется столица Италии?'},
  @{id='M3890-A001';kind='math';prompt='В треугольнике два внутренних угла равны 43° и 68°. Найди третий угол.';exact='Третий угол: 180° − 43° − 68° = 69°.'},
  @{id='M3890-M002';kind='model';prompt='Какая планета Солнечной системы находится ближе всего к Солнцу?'},
  @{id='M3890-A002';kind='math';prompt='Сократи дробь 96/144 до несократимого вида.';exact='96/144 = 2/3.'},
  @{id='M3890-M003';kind='model';prompt='Как называется переход вещества из жидкого состояния в газообразное?'},
  @{id='M3890-A003';kind='math';prompt='Вычисли 18 + 7 * 9.';exact='18 + 7 * 9 = 81.'}
)
$addresses=@('0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff')
$rules=[Collections.Generic.List[string]]::new()
Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
$allFiles=@(Get-ChildItem -LiteralPath $installExpected -Recurse -Force)
Need (@($allFiles|Where-Object {($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0}).Count -eq 0) 'Installed reparse point refused.'
$executables=@($allFiles|Where-Object {!$_.PSIsContainer -and $_.Extension -ieq '.exe'}|ForEach-Object {$_.FullName})
Need ($executables.Count -ge 3 -and $exe -in $executables) 'Installed executable inventory unexpectedly small.'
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

   [StructLayout(LayoutKind.Sequential)] private struct MOUSEINPUT { public int dx,dy; public uint data,flags,time; public UIntPtr extra; }
   [StructLayout(LayoutKind.Sequential)] private struct KEYBDINPUT { public ushort vk,scan; public uint flags,time; public UIntPtr extra; }
   [StructLayout(LayoutKind.Explicit)] private struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mouse; [FieldOffset(0)] public KEYBDINPUT key; }
   [StructLayout(LayoutKind.Sequential)] private struct INPUT { public uint type; public INPUTUNION data; }
   [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
   [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
   [DllImport("user32.dll",SetLastError=true)] private static extern uint SendInput(uint count, INPUT[] input, int size);
   public static int CheckLayout() {
     int size=Marshal.SizeOf(typeof(INPUT)); if ((IntPtr.Size==8 && size!=40)||(IntPtr.Size==4 && size!=28)) throw new InvalidOperationException("INPUT layout mismatch"); return size;
   }
   [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
   [DllImport("user32.dll")] private static extern IntPtr GetClipboardOwner();
   [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
   public static uint ClipboardOwnerPid() {
     IntPtr owner=GetClipboardOwner(); uint pid=0;
     if(owner!=IntPtr.Zero) GetWindowThreadProcessId(owner,out pid); return pid;
   }
   public static void SelectOrCopy(IntPtr expected, ushort key) {
     if(key!=0x41 && key!=0x43) throw new InvalidOperationException("Only exact select and copy permitted");
     if(expected==IntPtr.Zero || GetForegroundWindow()!=expected) throw new InvalidOperationException("Wrong foreground");
     foreach(int modifier in new int[]{0x10,0x11,0x12,0x5B,0x5C}) if((GetAsyncKeyState(modifier)&0x8000)!=0) throw new InvalidOperationException("Modifier already down");
     var inputs=new INPUT[4];
     for(int i=0;i<4;i++) inputs[i].type=1;
     inputs[0].data.key.vk=0x11;
     inputs[1].data.key.vk=key;
     inputs[2].data.key.vk=key; inputs[2].data.key.flags=2;
     inputs[3].data.key.vk=0x11; inputs[3].data.key.flags=2;
     if(GetForegroundWindow()!=expected) throw new InvalidOperationException("Foreground changed before copy");
     if(SendInput(4,inputs,CheckLayout())!=4) throw new InvalidOperationException("Select or copy not fully admitted");
     if(GetForegroundWindow()!=expected) throw new InvalidOperationException("Foreground changed during copy");
   }
   public static void PressFocusedNewChat(IntPtr expected) {
     if(expected==IntPtr.Zero || GetForegroundWindow()!=expected) throw new InvalidOperationException("Wrong foreground");
     foreach(int modifier in new int[]{0x10,0x11,0x12,0x5B,0x5C,0x20}) if((GetAsyncKeyState(modifier)&0x8000)!=0) throw new InvalidOperationException("Modifier or space already down");
     var inputs=new INPUT[2];
     inputs[0].type=1; inputs[0].data.key.vk=0x20;
     inputs[1].type=1; inputs[1].data.key.vk=0x20; inputs[1].data.key.flags=2;
     if(GetForegroundWindow()!=expected) throw new InvalidOperationException("Foreground changed before focused button action");
     if(SendInput(2,inputs,CheckLayout())!=2) throw new InvalidOperationException("Focused button action was not fully admitted");
     if(GetForegroundWindow()!=expected) throw new InvalidOperationException("Foreground changed after focused button action");
   }
   public static void TypeUnicode(IntPtr expected, string text) {
     if(expected==IntPtr.Zero || GetForegroundWindow()!=expected) throw new InvalidOperationException("Wrong foreground");
     if(String.IsNullOrEmpty(text)||text.Length>512) throw new InvalidOperationException("Invalid bounded text");
     foreach(int modifier in new int[]{0x10,0x11,0x12,0x5B,0x5C}) if((GetAsyncKeyState(modifier)&0x8000)!=0) throw new InvalidOperationException("Modifier already down");
     var inputs=new INPUT[text.Length*2];
     for(int i=0;i<text.Length;i++) {
       char ch=text[i]; if(Char.IsControl(ch)||Char.IsSurrogate(ch)) throw new InvalidOperationException("Nonliteral character refused");
       inputs[2*i].type=1; inputs[2*i].data.key.scan=ch; inputs[2*i].data.key.flags=4;
       inputs[2*i+1].type=1; inputs[2*i+1].data.key.scan=ch; inputs[2*i+1].data.key.flags=6;
     }
     if(GetForegroundWindow()!=expected) throw new InvalidOperationException("Foreground changed before input");
     if(SendInput((uint)inputs.Length,inputs,CheckLayout())!=(uint)inputs.Length) throw new InvalidOperationException("Unicode input was not fully admitted");
     if(GetForegroundWindow()!=expected) throw new InvalidOperationException("Foreground changed during input");
   }

}
'@
$p=$null; $completed=0; $submitted=0; $mathCompleted=0; $modelCompleted=0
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
$script:peakOwnedWorkingSet=0L
$script:peakOwnedPrivate=0L
$script:minFreePhysicalKiB=[long]::MaxValue
$script:totalPhysicalKiB=0L
$script:memorySamples=0
$script:observedEngine=$false
$script:observedModelArg=$false
$script:memoryClock=[Diagnostics.Stopwatch]::StartNew()
$script:lastMemorySample=-2.0
function Sample-Memory {
  if($script:memoryClock.Elapsed.TotalSeconds - $script:lastMemorySample -lt 2){return}
  $script:lastMemorySample=$script:memoryClock.Elapsed.TotalSeconds
  $os=Get-CimInstance Win32_OperatingSystem
  Need ($os.TotalVisibleMemorySize -gt 0 -and $os.FreePhysicalMemory -ge 0) 'System memory metric unavailable.'
  $script:totalPhysicalKiB=[long]$os.TotalVisibleMemorySize
  $script:minFreePhysicalKiB=[Math]::Min($script:minFreePhysicalKiB,[long]$os.FreePhysicalMemory)
  $prefix=$installExpected.TrimEnd('\')+'\'
  $ws=0L; $private=0L
  foreach($entry in @(Get-CimInstance Win32_Process | Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)})){
    try{$worker=[Diagnostics.Process]::GetProcessById([int]$entry.ProcessId)}catch{continue}
    try {
      if(!$worker.HasExited -and [M4280Identity]::Path($worker.Handle) -ieq $entry.ExecutablePath){
        $worker.Refresh(); $ws+=$worker.WorkingSet64; $private+=$worker.PrivateMemorySize64
        if($entry.ExecutablePath -ieq (Join-Path $installExpected 'core_runtime/engine/llama-server.exe')){
          $script:observedEngine=$true
          $line=([string]$entry.CommandLine).Replace('/','\')
          $expectedModel=(Join-Path $installExpected 'core_runtime/engine/aurorafox-core.gguf')
          if($line.IndexOf($expectedModel,[StringComparison]::OrdinalIgnoreCase) -ge 0 -and $line -match '--host\s+"?127\.0\.0\.1"?\s' -and $line -match '--port\s+"?8766"?\s'){
            $script:observedModelArg=$true
          }
        }
      }
    }finally{$worker.Dispose()}
  }
  $script:peakOwnedWorkingSet=[Math]::Max($script:peakOwnedWorkingSet,$ws)
  $script:peakOwnedPrivate=[Math]::Max($script:peakOwnedPrivate,$private)
  $script:memorySamples++
}
function Wait-State([scriptblock]$test,[int]$seconds){
  $sw=[Diagnostics.Stopwatch]::StartNew(); while($sw.Elapsed.TotalSeconds -lt $seconds){
    Assert-Process; Sample-Memory; $s=Read-Chat; if($s -and (& $test $s)){return $s}; Start-Sleep -Milliseconds 200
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
      $ordered=@($matches|Sort-Object -Property @{Expression={$_.Current.BoundingRectangle.Width};Descending=$true})
      if($ordered[0].Current.BoundingRectangle.Width -le $ordered[1].Current.BoundingRectangle.Width){return $null}
      return $ordered[0]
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

function Wait-IdleComposer([int]$seconds){
  $watch=[Diagnostics.Stopwatch]::StartNew(); $stable=0; $stableId=''
  while($watch.Elapsed.TotalSeconds -lt $seconds){
    $rootUi=Get-UIRoot
    if($rootUi){
      $hasStop=$false
      foreach($e in $rootUi.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
        try {
          $c=$e.Current
          if($c.ProcessId -eq $p.Id -and !$c.IsOffscreen -and $c.ControlType -eq [Windows.Automation.ControlType]::Button -and ($c.Name -ceq 'Остановить ответ' -or $c.AutomationId -ceq 'DesktopComposerStop')){$hasStop=$true}
        }catch [Windows.Automation.ElementNotAvailableException]{continue}
      }
      $composer=Find-Control $rootUi 'input'
      if(!$hasStop -and $composer -and (Read-ExactText $composer) -ceq ''){
        $id=$composer.GetRuntimeId() -join ','
        if(!$id -or $id -cne $stableId){$stable=0; $stableId=$id}
        if($id){$stable++; if($stable -ge 5){return $composer}}
      } else {$stable=0; $stableId=''}
    }else{$stable=0; $stableId=''}
    Start-Sleep -Milliseconds 250
  }
  return $null
}
function Invoke-FocusedNewChat($element){
  Assert-Process; $p.Refresh(); $window=$p.MainWindowHandle
  if(!$window -or [M4280Identity]::GetForegroundWindow() -ne $window){throw 'Exact new-chat foreground unavailable'}
  if(!$element -or $element.Current.ProcessId -ne $p.Id -or !$element.Current.IsEnabled -or $element.Current.IsOffscreen -or !$element.Current.IsKeyboardFocusable){throw 'Exact new-chat button not focusable'}
  $id=$element.GetRuntimeId() -join ','
  if(!$id){throw 'Exact new-chat runtime identity unavailable'}
  $element.SetFocus(); Start-Sleep -Milliseconds 200
  $rootUi=Get-UIRoot; $current=Find-Control $rootUi 'new'
  $focused=[Windows.Automation.AutomationElement]::FocusedElement
  if(!$current -or !$focused -or $focused.Current.ProcessId -ne $p.Id -or !$current.Current.IsEnabled -or $current.Current.IsOffscreen -or !$current.Current.HasKeyboardFocus -or ($current.GetRuntimeId() -join ',') -cne $id -or ($focused.GetRuntimeId() -join ',') -cne $id){throw 'Exact new-chat focus/runtime identity not proven'}
  if([M4280Identity]::GetForegroundWindow() -ne $window){throw 'Exact foreground changed before button action'}
  Write-Host 'M3820_OWNED_NEW_CHAT_FOCUS_OK'
  [M4280Identity]::PressFocusedNewChat($window)
  Write-Host 'M3820_FOCUSED_NEW_CHAT_KEY_SENT_ONCE'
}
function Write-ChatTransitionEvidence([string]$prior){
  $state=Read-Chat; $chat=Get-Active $state
  $old=@($state.chats|Where-Object id -CEQ $prior)
  Write-Host ('M3820_CHAT_TRANSITION_EVIDENCE valid_state='+[bool]$state+' active_found='+[bool]$chat+' active_is_prior='+[bool]($chat -and $chat.id -ceq $prior)+' chat_count='+@($state.chats).Count+' active_rows='+@($chat.messages).Count+' prior_matches='+$old.Count+' prior_rows='+@($old.messages).Count)
  Write-UIEvidence 'new-chat-transition'
}
function Read-ExactText($element){
  Assert-Process
  if(!$element -or $element.Current.ProcessId -ne $p.Id -or !$element.Current.IsEnabled -or $element.Current.IsOffscreen){throw 'Exact composer identity unavailable'}
  $value=$null
  if($element.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$value)){return [string]$value.Current.Value}
  $read=$null
  if(!$element.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$read)){throw 'Exact composer has no readable text pattern'}
  return [string]$read.DocumentRange.GetText(-1)
}
function Assert-ExactFocus($element){
  Assert-Process; $p.Refresh(); $window=$p.MainWindowHandle
  if($window -eq 0 -or [M4280Identity]::GetForegroundWindow() -ne $window){throw 'Exact process is not foreground'}
  $rootUi=Get-UIRoot; $current=Find-Control $rootUi 'input'
  $focused=[Windows.Automation.AutomationElement]::FocusedElement
  if(!$current -or !$focused -or $focused.Current.ProcessId -ne $p.Id -or !$current.Current.HasKeyboardFocus -or !$current.Current.IsEnabled -or $current.Current.IsOffscreen){throw 'Exact composer focus not proven'}
  $id=$element.GetRuntimeId() -join ','
  if(!$id -or ($current.GetRuntimeId() -join ',') -cne $id -or ($focused.GetRuntimeId() -join ',') -cne $id){throw 'Exact composer runtime identity mismatch'}
  return $window
}
function Confirm-ExactBuffer($element,[string]$expected){
    # UIA wrapping may reorder its document range; the actual text selected by
    # the native input control is copied to a fresh synthetic clipboard sentinel.
    # Never read preexisting or another process's clipboard data.
    $window=Assert-ExactFocus $element
    $sentinel='TQ_SYNTHETIC_CLIPBOARD_'+[guid]::NewGuid().ToString('N')
    [System.Windows.Forms.Clipboard]::SetText($sentinel,[System.Windows.Forms.TextDataFormat]::UnicodeText)
    $seq0=[M4280Identity]::GetClipboardSequenceNumber()
    $window=Assert-ExactFocus $element
    [M4280Identity]::SelectOrCopy($window,0x41)
    $window=Assert-ExactFocus $element
    [M4280Identity]::SelectOrCopy($window,0x43)
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $seq=0
    while($watch.Elapsed.TotalSeconds -lt 3){
        $null=Assert-ExactFocus $element
        $seq=[M4280Identity]::GetClipboardSequenceNumber()
        if($seq -ne $seq0 -and [M4280Identity]::ClipboardOwnerPid() -eq $p.Id){break}
        Start-Sleep -Milliseconds 100
    }
    if($seq -eq $seq0 -or [M4280Identity]::ClipboardOwnerPid() -ne $p.Id){throw 'Exact composer clipboard ownership not proven; no submit'}
    try{
        $null=Assert-ExactFocus $element
        if([M4280Identity]::GetClipboardSequenceNumber() -ne $seq -or [M4280Identity]::ClipboardOwnerPid() -ne $p.Id){throw 'Clipboard ownership changed; no submit'}
        $observed=[System.Windows.Forms.Clipboard]::GetText([System.Windows.Forms.TextDataFormat]::UnicodeText)
        if([M4280Identity]::GetClipboardSequenceNumber() -ne $seq -or [M4280Identity]::ClipboardOwnerPid() -ne $p.Id){throw 'Clipboard changed while reading; no submit'}
        if(![string]::Equals($observed,$expected,[StringComparison]::Ordinal)){Write-Host ('M4350_EXACT_COPY_MISMATCH length='+$observed.Length+' expected='+$expected.Length);throw 'Exact copied composer mismatch; no submit'}
        Write-Host ('M4350_EXACT_COPY_OK chars='+$expected.Length)
    }finally{
        # Clear only the sequence owned by the exact synthetic app copy.
        if([M4280Identity]::GetClipboardSequenceNumber() -eq $seq -and [M4280Identity]::ClipboardOwnerPid() -eq $p.Id){[System.Windows.Forms.Clipboard]::Clear()}
    }
}
function Set-ExactText($element,[string]$text){
  if((Read-ExactText $element) -cne ''){throw 'Composer must be empty before input'}
  if(!$text -or $text.Length -gt 512 -or $text -match '[\p{Cc}\p{Cs}]'){throw 'Invalid bounded literal text'}
  $p.Refresh()
  if($p.MainWindowHandle -eq 0 -or [M4280Identity]::GetForegroundWindow() -ne $p.MainWindowHandle){throw 'Exact foreground unavailable before focusing'}
  $element.SetFocus(); Start-Sleep -Milliseconds 200
  $window=Assert-ExactFocus $element
  if((Read-ExactText $element) -cne ''){throw 'Composer changed after focus'}
  $pattern=$null
  if($element.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern) -and !$pattern.Current.IsReadOnly){$pattern.SetValue($text)}
  else{[M4280Identity]::TypeUnicode($window,$text)}
  Start-Sleep -Milliseconds 400
  Confirm-ExactBuffer $element $text
}

try {
  foreach($program in $executables){
    $name='TQBenchM4280-'+[Guid]::NewGuid().ToString('N')
    New-NetFirewallRule -DisplayName $name -Direction Outbound -Program $program -Action Block -Profile Any -RemoteAddress $addresses | Out-Null
    $rules.Add($name)
    $read=Get-NetFirewallRule -PolicyStore ActiveStore -DisplayName $name
    if($read.Enabled -ne 'True' -or $read.Action -ne 'Block' -or $read.Direction -ne 'Outbound' -or ![string]::Equals(($read|Get-NetFirewallApplicationFilter).Program,$program,[StringComparison]::OrdinalIgnoreCase)){throw 'Executable firewall readback mismatch'}
    $addr=@(($read|Get-NetFirewallAddressFilter).RemoteAddress)
    $addrFile=Join-Path $rootFull 'pilot-firewall.json'; ConvertTo-Json -InputObject $addr -Compress | Set-Content -LiteralPath $addrFile -Encoding utf8
    python (Join-Path $PSScriptRoot 'firewall_verify.py') $addrFile
    if($LASTEXITCODE -ne 0){throw 'Executable firewall address readback failed'}
  }
  Write-Host "M4280_ALL_INSTALLED_EXE_FIREWALLED count=$($rules.Count)"
  $prefix=$installExpected.TrimEnd('\')+'\'
  # The prior committed handoff has stopped its app. A leftover engine worker may
  # be closed only if its exact installed path is in the reviewed inventory
  # and its PID/creation time are still identical, while firewall blocks remain.
  foreach($entry in @(Get-CimInstance Win32_Process|Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)})){
    Need ($entry.ExecutablePath -in $executables) 'Unexpected installed worker; refuse.'
    $again=Get-CimInstance Win32_Process -Filter ('ProcessId='+$entry.ProcessId)
    if($again -and $again.ExecutablePath -ceq $entry.ExecutablePath -and $again.CreationDate -eq $entry.CreationDate){Stop-Process -Id $entry.ProcessId -Force -ErrorAction Stop}
  }
  Start-Sleep -Seconds 2
  Need (@(Get-CimInstance Win32_Process|Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)}).Count -eq 0) 'Prior owned process still running; refuse before input.' 
  # Actual unchanged installed executable; documented accessibility activation only, not a default-start qualification.
  $p=Start-Process -FilePath $exe -ArgumentList @('--accessibility','always') -WorkingDirectory $installExpected -PassThru
  Assert-Process
  Write-Host 'M4300_ACCESSIBILITY_ALWAYS exact_installed_exe=true nondefault_launch=true'
  $state=Wait-State {param($s) $c=Get-Active $s; $c -and $c.id -ceq 'fixture-chat' -and @($c.messages).Count -eq 1} 180
  if(!$state){throw 'Preserved fixture chat did not load; no question submitted'}
  # Send intentionally does not exist in the visible UI while the composer is empty.
  $composer=Wait-Control 'input' 90
  if(!$composer){Write-UIEvidence 'input'; throw 'Exact native composer not identified; no blind input'}
  if((Read-ExactText $composer) -cne ''){throw 'Fresh composer not empty'}
  Write-Host 'M4310_EXACT_NATIVE_COMPOSER_IDENTIFIED empty=true'
  $prior='fixture-chat'
  $seenIds=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  [void]$seenIds.Add($prior)
  $retainedRows=[Collections.Generic.List[object]]::new()
  $pilotBudget=[Diagnostics.Stopwatch]::StartNew()
  foreach($row in $rows){
    # Retain cleanup margin; measure first request after normal startup, not unloaded-model cold start.
    if($pilotBudget.Elapsed.TotalMinutes -ge 13){Write-Host ('M4340_PILOT_BUDGET_STOP completed='+$completed);break}
    $state=Read-Chat; $chat=Get-Active $state
    if(!$chat){throw 'No current active chat'}
    if($prior){
      if(!(Wait-IdleComposer 30)){Write-ChatTransitionEvidence $prior;throw 'Idle composer not proven before new chat'}
      $new=Wait-Control 'new' 20
      if(!$new){Write-ChatTransitionEvidence $prior;throw 'Exact new-chat control unavailable'}
      try {Invoke-FocusedNewChat $new} catch {Write-ChatTransitionEvidence $prior;throw}
      $state=Wait-State {param($s) $c=Get-Active $s; $c -and $c.id -cne $prior -and @($c.messages).Count -eq 0} 20
      if(!$state){Write-ChatTransitionEvidence $prior;throw 'New empty chat not persisted after one focused action'}
      $chat=Get-Active $state
      Write-Host 'M3820_NEW_EMPTY_CHAT_PERSISTED'
    }
    if(@($chat.messages).Count -ne 0 -or $chat.id -ceq $prior){throw 'Chat not newly empty'}
    $cid=[string]$chat.id; Need ($seenIds.Add($cid)) 'Fresh chat ID repeated.'; $composer=Wait-Control 'input' 20
    if(!$composer){Write-UIEvidence 'input';throw 'Exact native composer unavailable'}
    try {Set-ExactText $composer ([string]$row.prompt)} catch {Write-UIEvidence 'set-text'; throw}
    Write-Host "M4310_EXACT_VALUE_READBACK id=$($row.id)"
    $send=Wait-Control 'send' 20
    if(!$send){Write-UIEvidence 'send-after-text';throw 'Exact visible send control unavailable after typed value; no blind input'}
    $composer=Wait-Control 'input' 5
    if(!$composer){throw 'Exact composer unavailable before send'}
    Confirm-ExactBuffer $composer ([string]$row.prompt)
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
    if(@($c.messages).Count -ne 2 -or $u.role -cne 'user' -or $u.content -cne $row.prompt -or $a.role -cne 'assistant' -or !$a.id -or $a.id -ceq $u.id -or $a.metadata.app_version -notin @([string]$m.version,('V'+[string]$m.version))){
      Write-Host ("TQ1602_ANSWER_EVIDENCE_REFUSED count=$(@($c.messages).Count) user_role=$($u.role -ceq 'user') prompt_exact=$($u.content -ceq $row.prompt) assistant_role=$($a.role -ceq 'assistant') assistant_id_present=$([bool]$a.id) distinct_id=$($a.id -cne $u.id) signed_version_exact=$($a.metadata.app_version -in @([string]$m.version,('V'+[string]$m.version)))")
      throw 'Unexpected application-authored answer evidence'
    }
    Need ($a.metadata.core_failed -is [bool] -and !$a.metadata.core_failed -and ![string]::IsNullOrWhiteSpace([string]$a.content) -and @($a.metadata.composer_activity).Count -eq 0) 'Expected successful response without tool activity.'
    if($row.kind -ceq 'math'){
      Need ($a.metadata.response_origin -ceq 'deterministic_local_math' -and $a.metadata.runtime -ceq 'local_exact_math' -and [string]::IsNullOrEmpty([string]$a.metadata.active_model) -and $a.content -ceq $row.exact) 'Exact local math response or origin mismatch.'
      $mathCompleted++
    } elseif($row.kind -ceq 'model'){
      Need ($a.metadata.response_origin -ceq 'aurorafox_core' -and $a.metadata.active_model -ceq 'aurorafox-core.gguf') 'No actual pinned local model response.'
      $modelCompleted++
    } else {throw 'Unexpected frozen question kind.'}
    $completed++; $prior=$cid
    $retainedRows.Add([ordered]@{id=$cid;prompt=[string]$u.content;answer=[string]$a.content;answer_id=[string]$a.id})
    $result=[ordered]@{id=$row.id; elapsed_ms=$elapsed.ElapsedMilliseconds; answer=[string]$a.content; origin=[string]$a.metadata.response_origin; active_model=[string]$a.metadata.active_model; runtime=[string]$a.metadata.runtime; core_failed=[bool]$a.metadata.core_failed; version=[string]$a.metadata.app_version}
    # Only public synthetic question output, no profile paths, messages from users, tokens, or uploads.
    if($result.answer.Length -gt 12000){throw 'Unexpectedly large synthetic answer; not printed'}
    Write-Host ('M4280_ANSWER '+($result|ConvertTo-Json -Compress -Depth 4))
    Write-Host ("M3820_PARTIAL_ENGINE_MEMORY id=$($row.id) engine_observed=$script:observedEngine exact_model_arg=$script:observedModelArg samples=$script:memorySamples total_physical_kib=$script:totalPhysicalKiB min_free_kib=$script:minFreePhysicalKiB peak_owned_working_set_bytes=$script:peakOwnedWorkingSet peak_owned_private_bytes=$script:peakOwnedPrivate")

  }
  Need ($submitted -eq 6 -and $completed -eq 6 -and $mathCompleted -eq 3 -and $modelCompleted -eq 3) 'Current candidate six-question benchmark incomplete.'
  $allChats=@((Read-Chat).chats)
  foreach($rr in $retainedRows){
    $found=@($allChats|Where-Object id -CEQ $rr.id)
    Need ($found.Count -eq 1 -and @($found[0].messages).Count -eq 2 -and $found[0].messages[0].content -ceq $rr.prompt -and $found[0].messages[1].content -ceq $rr.answer -and $found[0].messages[1].id -ceq $rr.answer_id) 'Prior distinct benchmark chat did not persist unchanged.'
  }
  Write-Host 'M3890_SIX_DISTINCT_PERSISTED_CHAT_PAIRS_OK'

  $retained=@((Read-Chat).chats|Where-Object id -CEQ 'fixture-chat')
  Need ($retained.Count -eq 1 -and @($retained[0].messages).Count -eq 1 -and $retained[0].messages[0].content -ceq 'synthetic persisted message') 'Fixture chat not preserved after generation.'
  foreach($row in @($d.files)){
    $f=Join-Path $installExpected $row.path
    Need ([IO.File]::Exists($f) -and (Get-Item -LiteralPath $f).Length -eq [long]$row.size -and (Sha $f) -ceq $row.sha256) 'Installed signed file changed during inference.'
  }
  Need ($script:observedEngine -and $script:observedModelArg) 'Actual installed engine and exact local model command not observed.'
  Write-Host 'M3800_ACTUAL_ENGINE_PROCESS_AND_PINNED_MODEL_ARG_OBSERVED'
  Need ($script:memorySamples -ge 2 -and $script:peakOwnedWorkingSet -gt 0 -and $script:peakOwnedPrivate -gt 0) 'Memory samples unavailable.'
  Write-Host ("M3800_OBSERVED_MEMORY samples=$script:memorySamples total_physical_kib=$script:totalPhysicalKiB min_free_kib=$script:minFreePhysicalKiB peak_owned_working_set_bytes=$script:peakOwnedWorkingSet peak_owned_private_bytes=$script:peakOwnedPrivate")
  Write-Host 'M3890_ACTUAL_UPDATED_LOCAL_BENCHMARK_OK THREE_MODEL_THREE_EXACT_MATH NO_BUTTON_NO_EXTERNAL_HTTP NO_4GB_CLAIM'
} finally {
  Write-Host "M4280_PILOT_SUMMARY submitted=$submitted completed=$completed math=$mathCompleted model=$modelCompleted planned=6"
  # Close only job-owned process images; keep network block until processes stop.
  $prefix=$installExpected.TrimEnd('\')+'\'
  Get-CimInstance Win32_Process | Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)} | ForEach-Object {
    $again=Get-CimInstance Win32_Process -Filter ('ProcessId='+$_.ProcessId)
    if($again -and $again.ExecutablePath -ceq $_.ExecutablePath -and $again.CreationDate -eq $_.CreationDate){Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue}
  }
  Start-Sleep -Seconds 2
  if(@(Get-CimInstance Win32_Process|Where-Object {$_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)}).Count){throw 'Owned process cleanup not verified; network blocks retained'}
  foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop; Need (@(Get-NetFirewallRule -PolicyStore ActiveStore -DisplayName $name -ErrorAction SilentlyContinue).Count -eq 0) 'Owned firewall rule cleanup not verified.'}
  Write-Host 'M4280_PILOT_PROCESS_CLEANUP_OK'
}
