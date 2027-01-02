[CmdletBinding()]
param([Parameter(Mandatory)][string]$Offer,[Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Install,[Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Profile)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$file) { (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() }
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-welcome-transition-qualification') 'Exact disposable runner required.'
Need ([string]::IsNullOrEmpty($env:UPDATE_KEY_B64)) 'Signing key must not reach runtime.'
Need ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA) 'STA clipboard guard requires native STA worker.'
Add-Type -AssemblyName System.Windows.Forms, UIAutomationClient, UIAutomationTypes, System.Drawing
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
Need ($m.version -ceq '1.6.1.0' -and $d.target_version -ceq '1.6.1.0' -and $d.target_commit -ceq '918842fc6cd1aff191f3bd169b7036d11715e3eb') 'Unexpected exact candidate.'
Need (@($d.files).Count -eq 3) 'Unexpected signed inventory.'
foreach($path in @('AuroraFox.exe','core_runtime/engine/aurorafox-core.gguf','core_runtime/engine/llama-server.exe')){
  Need (@($d.files | Where-Object path -CEQ $path).Count -eq 1) 'Missing or duplicate signed inventory path.'
}
Need ((& git -C $Source rev-parse HEAD).Trim() -ceq '918842fc6cd1aff191f3bd169b7036d11715e3eb') 'Wrong exact candidate source.'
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
$native1610Seed=@{
  'knowledge/knowledge.jsonl'='7a2db232dc4e19ec3229a58ce22716377cf49320c7f6ec0ea8ff44b3f57b0c39'
  'knowledge/sources.json'='e6108ef723c8b702496d8d9e157cf171e993b8d2fce1516683c8d2f5b1143159'
  'native1610-P01.txt'='c7bc10525497537f6c68a907681abaed6d22d2f21cb93ba8728a821ce859d085'
  'native1610-P02.txt'='8da0be8a894fd7da877b533e978644b95af79101d410952b2e6c11766408bc6e'
  'native1610-P03.txt'='6ca156eadc9985ea053f2cd715c259ec617f83d1cb082f9a296b5cffea897121'
}
function Assert-Seed {
  foreach($rel in $native1610Seed.Keys){
    $f=Join-Path $profileExpected $rel
    Need ((Test-Path -LiteralPath $f -PathType Leaf) -and !((Get-Item -LiteralPath $f).Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Sha $f) -ceq $native1610Seed[$rel]) ('Exact synthetic KB source/registry bytes changed: '+$rel)
  }
  $kb=Join-Path $profileExpected 'knowledge'
  Need (!((Get-Item -LiteralPath $kb).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Linked knowledge seed directory refused.'
}
Assert-Seed
Write-Host 'TQ1610_NATIVE_SYNTHETIC_KB_SEED_PRESERVED_BEFORE_MODEL'
$rows=@(
  @{id='M3890-M001';kind='model';prompt='Как называется столица Италии?';expected='(?i)\bРим(?:а|е|ом)?\b'},
  @{id='M3890-A001';kind='math';prompt='В треугольнике два внутренних угла равны 43° и 68°. Найди третий угол.';exact='Третий угол: 180° − 43° − 68° = 69°.'},
  @{id='M3890-M002';kind='model';prompt='Какая планета Солнечной системы находится ближе всего к Солнцу?';expected='(?i)\bМеркурий\b'},
  @{id='M3890-A002';kind='math';prompt='Сократи дробь 96/144 до несократимого вида.';exact='96/144 = 2/3.'},
  @{id='M3890-M003';kind='model';prompt='Как называется переход вещества из жидкого состояния в газообразное?';expected='(?i)\bпарообразован[а-яё]*\b'},
  @{id='M3890-A003';kind='math';prompt='Вычисли 18 + 7 * 9.';exact='18 + 7 * 9 = 81.'},
  @{id='P01';kind='factual';prompt='Кто был наблюдателем 21/08/2021 у причала? Ответь кратко.';marker='ЛУЧ-683'},
  @{id='P02';kind='factual';prompt='Какой режим у протокола ZIR/9 версии 2.4? Ответь кратко.';marker='СНЕГ-517'},
  @{id='P03';kind='factual';prompt='Что нового в версии 9.18.35?';marker='ОРЕОЛ-246'}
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
   [StructLayout(LayoutKind.Sequential)] public struct DRAWRECT { public int Left,Top,Right,Bottom; }
   [StructLayout(LayoutKind.Sequential)] public struct DRAWPOINT { public int X,Y; }
   [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out DRAWRECT r);
   [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h,ref DRAWPOINT p);
   [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
   [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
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
$p=$null; $completed=0; $submitted=0; $mathCompleted=0; $modelCompleted=0; $genericPassed=0; $factualCompleted=0; $factualPassed=0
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
      $hasStop=!(Pilot-ActionRects 'voice')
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

$evidence=Join-Path $env:RUNNER_TEMP 'tq-1610-installed-pilot-evidence'
Need (!(Test-Path -LiteralPath $evidence)) 'Pilot evidence root already exists.'
[void][IO.Directory]::CreateDirectory($evidence)
Add-Content -LiteralPath $env:GITHUB_ENV -Value ('TQ_INSTALLED_PILOT_EVIDENCE_ROOT='+$evidence)
$pilotCaptures=[Collections.Generic.List[object]]::new()
$pilotCaptureDiagnostics=[Collections.Generic.List[object]]::new()
$pilotGrades=[Collections.Generic.List[object]]::new()
function Write-PilotEvidence([string]$state){
  $ordered=[ordered]@{schema='trenvoq.windows.installed-factual-pilot.v1';capture_state=$state;source_commit='918842fc6cd1aff191f3bd169b7036d11715e3eb';executable_sha256=$d.files[0].sha256;captures=@($pilotCaptures.ToArray());capture_diagnostics=@($pilotCaptureDiagnostics.ToArray());grades=@($pilotGrades.ToArray());limitations='Owned native installed window, synthetic prompts only. No physical microphone, 4GB, owner PC, or comparative Windows speed claim.'}
  $ordered|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $evidence 'manifest.json') -Encoding utf8
}
 . (Join-Path $PSScriptRoot '../hosted-1601-m3600/composer-visible-slot.ps1')
function Pilot-ActionRects([string]$expected){
  $rootUi=Get-UIRoot
  if(!$rootUi){return $null}
  $records=@(Read-ComposerSlotRecords $rootUi $p.Id)
  $slot=Select-ComposerSlot $records $expected
  if(!$slot -or $records.Count -ne 2){return $null}
  $mr=$slot.mic.element.Current.BoundingRectangle;$ar=$slot.action.element.Current.BoundingRectangle
  # Prior actual Windows compact proof regular 96dpi; admit scaled physical coordinates too.
  $dpi=[M4280Identity]::GetDpiForWindow($p.MainWindowHandle)
  Need ($dpi -ge 96 -and $dpi -le 240) 'Unexpected pilot window DPI.'
  $scale=$dpi/96.0
  $fits=$false
  foreach($s in @(1.0,$scale)){
    if([math]::Abs($mr.Width-37*$s) -le 2 -and [math]::Abs($mr.Height-30*$s) -le 2 -and [math]::Abs($ar.Width-32*$s) -le 2 -and [math]::Abs($ar.Height-30*$s) -le 2 -and [math]::Abs($ar.Left-$mr.Right-$s) -le 2 -and [math]::Abs($ar.Top-$mr.Top) -le 2){$fits=$true}
  }
  if(!$fits){return $null}
  $layout=Get-PilotCaptureGeometry $p.MainWindowHandle
  $result=[pscustomobject]@{mic=@($mr.X,$mr.Y,$mr.Width,$mr.Height);action=@($ar.X,$ar.Y,$ar.Width,$ar.Height);dpi=$dpi;state=$expected;action_id=$slot.action.id;mic_id=$slot.mic.id;client=$layout.client;monitor=$layout.monitor;work=$layout.work;count=$records.Count}
  if(!(Test-PilotPair $result)){return $null}
  return $result
}
# Full-client proof is separate from semantic/action and glyph proof. An
# out-of-work-area or partially black capture must never become a glyph verdict.
function Test-PilotCaptureGeometry {
  param([double[]]$client,[double[]]$monitor,[double[]]$work,[double[]]$action,[double[]]$mic)
  function Test-Inside([double[]]$outer,[double[]]$inner){
    if($outer.Count -ne 4 -or $inner.Count -ne 4){return $false}
    if($outer[2] -le 0 -or $outer[3] -le 0 -or $inner[2] -le 0 -or $inner[3] -le 0){return $false}
    return ($inner[0] -ge $outer[0] -and $inner[1] -ge $outer[1] -and ($inner[0]+$inner[2]) -le ($outer[0]+$outer[2]) -and ($inner[1]+$inner[3]) -le ($outer[1]+$outer[3]))
  }
  return ((Test-Inside $monitor $client) -and (Test-Inside $work $client) -and (Test-Inside $client $action) -and (Test-Inside $client $mic))
}
function Test-PilotCaptureCoverage {
  param([int]$colors,[int]$rightInk,[int]$bottomInk)
  return ($colors -ge 16 -and $rightInk -gt 0 -and $bottomInk -gt 0)
}
# Exactly one visible owned mic and one current action; physical pair geometry,
# monitor/work containment, and UIA identity must survive each stable layout.
function Test-PilotPair($pair){
  if(!$pair -or $pair.count -ne 2 -or !$pair.mic_id -or !$pair.action_id -or $pair.mic_id -ceq $pair.action_id){return $false}
  if(!(Test-PilotCaptureGeometry $pair.client $pair.monitor $pair.work $pair.action $pair.mic)){return $false}
  return ($pair.mic[0]+$pair.mic[2] -le $pair.action[0] -and [math]::Abs($pair.mic[1]-$pair.action[1]) -le 2)
}
function Test-PilotStablePair($a,$b){
  if(!(Test-PilotPair $a) -or !(Test-PilotPair $b)){return $false}
  return ($a.mic_id -ceq $b.mic_id -and $a.action_id -ceq $b.action_id -and $a.dpi -eq $b.dpi -and ($a.mic -join ',') -ceq ($b.mic -join ',') -and ($a.action -join ',') -ceq ($b.action -join ',') -and ($a.client -join ',') -ceq ($b.client -join ',') -and ($a.monitor -join ',') -ceq ($b.monitor -join ',') -and ($a.work -join ',') -ceq ($b.work -join ','))
}
function Test-PilotWelcomeTransition($a,$b){
  if(!(Test-PilotPair $a) -or !(Test-PilotPair $b)){return $false}
  if($a.state -cne 'send' -or $b.state -cnotin @('stop','voice')){return $false}
  if(@($a.mic_id,$a.action_id,$b.mic_id,$b.action_id|Sort-Object -Unique).Count -ne 4){return $false}
  if($a.dpi -ne $b.dpi -or ($a.client -join ',') -cne ($b.client -join ',') -or ($a.monitor -join ',') -cne ($b.monitor -join ',') -or ($a.work -join ',') -cne ($b.work -join ',')){return $false}
  if(($a.mic[2..3] -join ',') -cne ($b.mic[2..3] -join ',') -or ($a.action[2..3] -join ',') -cne ($b.action[2..3] -join ',')){return $false}
  $dy=$b.mic[1]-$a.mic[1];$dx=$b.mic[0]-$a.mic[0]
  if($dy -lt $a.client[3]*0.1 -or [math]::Abs(($b.action[1]-$a.action[1])-$dy) -gt 2 -or [math]::Abs(($b.action[0]-$a.action[0])-$dx) -gt 2){return $false}
  return ($a.mic[1] -lt ($a.client[1]+0.75*$a.client[3]) -and $b.mic[1] -ge ($b.client[1]+0.75*$b.client[3]))
}
function Wait-PilotPair([string]$mode,[int]$seconds){
  $watch=[Diagnostics.Stopwatch]::StartNew()
  while($watch.Elapsed.TotalSeconds -lt $seconds){
    $pair=Pilot-ActionRects $mode
    if($pair){return $pair}
    Start-Sleep -Milliseconds 100
  }
  return $null
}
function Test-PilotPrompt($state,[string]$chatId,[string]$prompt){
  $chat=Get-Active $state
  if(!$chat -or $chat.id -cne $chatId -or @($chat.messages).Count -lt 1 -or @($chat.messages).Count -gt 2){return $false}
  $first=@($chat.messages)[0]
  return ($first.role -ceq 'user' -and $first.content -ceq $prompt -and $first.metadata.input_origin -ceq 'typed')
}
function Assert-PilotTransition($before,$after,[string]$chatId,[string]$prompt){
  Need (Test-PilotPrompt (Read-Chat) $chatId $prompt) 'Expected exact persisted fresh chat first Send not proven.'
  Need (Test-PilotWelcomeTransition $before $after) 'Unexpected composer identity/geometry change at first Send.'
  Write-Host ('TQ1610_EXPECTED_WELCOME_TO_CONVERSATION_TRANSITION '+(ConvertTo-Json -Compress @($before,$after)))
}
function Get-PilotCaptureGeometry([IntPtr]$window){
  $r=New-Object 'M4280Identity+DRAWRECT';Need ([M4280Identity]::GetClientRect($window,[ref]$r)) 'Native pilot client unavailable.'
  $point=New-Object 'M4280Identity+DRAWPOINT';Need ([M4280Identity]::ClientToScreen($window,[ref]$point)) 'Native pilot client origin unavailable.'
  $screen=[System.Windows.Forms.Screen]::FromHandle($window)
  Need ($null -ne $screen) 'Native pilot monitor unavailable.'
  $bounds=$screen.Bounds;$work=$screen.WorkingArea
  return [pscustomobject]@{client=@($point.X,$point.Y,($r.Right-$r.Left),($r.Bottom-$r.Top));monitor=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height);work=@($work.X,$work.Y,$work.Width,$work.Height)}
}
function Capture-Pilot([string]$name,[string]$expected,[int]$seconds=8,$transitionFrom=$null){
  $watch=[Diagnostics.Stopwatch]::StartNew();$rects=$null
  while($watch.Elapsed.TotalSeconds -lt $seconds){
    $rects=Pilot-ActionRects $expected
    if($rects){
      if(!$transitionFrom -or (Test-PilotWelcomeTransition $transitionFrom $rects)){break}
      Need (Test-PilotStablePair $transitionFrom $rects) 'Unexpected half/replacement composer transition before capture.'
      $rects=$null
    }
    Start-Sleep -Milliseconds 100
  }
  Write-ComposerSlotRecords @(Read-ComposerSlotRecords (Get-UIRoot) $p.Id) $expected
  Need ([bool]$rects) ('Exactly one owned native composer action not established: '+$expected)
  Assert-Process;$window=$p.MainWindowHandle
  Need ($window -ne 0 -and [M4280Identity]::GetForegroundWindow() -eq $window) 'Owned native pilot window not foreground.'
  $layout=Get-PilotCaptureGeometry $window
  $w=[int]$layout.client[2];$h=[int]$layout.client[3]
  Need ($w -ge 560 -and $h -ge 460 -and $w -le 4000 -and $h -le 2500) 'Native pilot window size outside reviewed range.'
  $bitmap=[Drawing.Bitmap]::new($w,$h)
  try{
    $graphics=[Drawing.Graphics]::FromImage($bitmap)
    try{$dc=$graphics.GetHdc();try{Need ([M4280Identity]::PrintWindow($window,$dc,3)) 'Native pilot client render failed.'}finally{$graphics.ReleaseHdc($dc)}}finally{$graphics.Dispose()}
    $colors=[Collections.Generic.HashSet[int]]::new();$rightInk=0;$bottomInk=0
    for($y=4;$y -lt $h;$y+=8){for($x=4;$x -lt $w;$x+=8){[void]$colors.Add($bitmap.GetPixel($x,$y).ToArgb())}}
    for($y=8;$y -lt ($h-8);$y+=8){$c=$bitmap.GetPixel(($w-8),$y);if(($c.R -bor $c.G -bor $c.B) -ne 0){$rightInk++}}
    for($x=8;$x -lt ($w-8);$x+=8){$c=$bitmap.GetPixel($x,($h-8));if(($c.R -bor $c.G -bor $c.B) -ne 0){$bottomInk++}}
    $out=Join-Path $evidence ($name+'.png');$bitmap.Save($out,[Drawing.Imaging.ImageFormat]::Png)
    Assert-Process;$sameWindow=($p.MainWindowHandle -eq $window -and [M4280Identity]::GetForegroundWindow() -eq $window)
    $afterLayout=Get-PilotCaptureGeometry $window
    $stable=($sameWindow -and (($layout.client -join ',') -ceq ($afterLayout.client -join ',')) -and (($layout.monitor -join ',') -ceq ($afterLayout.monitor -join ',')) -and (($layout.work -join ',') -ceq ($afterLayout.work -join ',')))
    $fullWindow=Test-PilotCaptureGeometry $layout.client $layout.monitor $layout.work $rects.action $rects.mic
    $fullPixels=Test-PilotCaptureCoverage $colors.Count $rightInk $bottomInk
    $captureValid=($stable -and $fullWindow -and $fullPixels)
    $pilotCaptureDiagnostics.Add([ordered]@{name=$name;expected=$expected;sha256=(Sha $out);client=$layout.client;monitor=$layout.monitor;work_area=$layout.work;mic=$rects.mic;action=$rects.action;stable_window=$stable;full_window=$fullWindow;full_pixels=$fullPixels;capture_valid=$captureValid;sample_colors=$colors.Count;right_edge_nonblack=$rightInk;bottom_edge_nonblack=$bottomInk})
    Write-PilotEvidence 'partial-capture'
    Write-Host ('TQ1610_INSTALLED_CAPTURE_VALIDITY '+(ConvertTo-Json -Compress $pilotCaptureDiagnostics[$pilotCaptureDiagnostics.Count-1]))
    if(!$captureValid){Write-PilotEvidence 'invalid-capture';throw 'Native installed client capture clipped, outside work area, blank or unstable; no glyph verdict.'}
    $postCapture=Pilot-ActionRects $expected
    Need (Test-PilotStablePair $rects $postCapture) 'Native composer pair changed during full capture.'
    $glyph=Measure-ComposerGlyph $bitmap $rects.action $layout.client[0] $layout.client[1] $expected
    if(!$glyph){Write-PilotEvidence 'glyph-mismatch';throw ('Actual installed composer glyph disagrees with expected '+$expected)}
    $pilotCaptures.Add([ordered]@{name=$name;capture_state=$expected;width=$w;height=$h;sha256=(Sha $out);mic=$rects.mic;action=$rects.action;dpi=$rects.dpi;glyph=$glyph;action_id=$rects.action_id;mic_id=$rects.mic_id})
    Write-PilotEvidence 'partial'
  }finally{$bitmap.Dispose()}
  Write-Host ('TQ1610_INSTALLED_NATIVE_CAPTURE '+$name+' '+$expected)
  return $rects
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
    if($pilotBudget.Elapsed.TotalMinutes -ge 22){Write-Host ('M4340_PILOT_BUDGET_STOP completed='+$completed);break}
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
    $emptyRects=if($row.id -ceq 'M3890-M001'){Capture-Pilot '01-installed-empty' 'voice'}else{Wait-PilotPair 'voice' 8}
    Need ([bool]$emptyRects) 'Fresh empty composer pair not established.'
    try {Set-ExactText $composer ([string]$row.prompt)} catch {Write-UIEvidence 'set-text'; throw}
    Write-Host "M4310_EXACT_VALUE_READBACK id=$($row.id)"
    $send=Wait-Control 'send' 20
    if(!$send){Write-UIEvidence 'send-after-text';throw 'Exact visible send control unavailable after typed value; no blind input'}
    $composer=Wait-Control 'input' 5
    if(!$composer){throw 'Exact composer unavailable before send'}
    Confirm-ExactBuffer $composer ([string]$row.prompt)
    Write-Host "M4310_EXACT_SEND_IDENTIFIED id=$($row.id)"
    $typedRects=if($row.id -ceq 'M3890-M001'){Capture-Pilot '02-installed-typed' 'send'}else{Wait-PilotPair 'send' 8}
    Need (Test-PilotStablePair $emptyRects $typedRects) 'Installed action/mic identity or geometry changed while typing on the welcome layout.'
    Need (Test-PilotStablePair $typedRects (Pilot-ActionRects 'send')) 'Unique current unchanged safe Send action not established before submission.'
    Need (($send.GetRuntimeId() -join ',') -ceq $typedRects.action_id) 'Invoke target is not the proven current Send action.'
    $elapsed=[Diagnostics.Stopwatch]::StartNew(); Invoke-Exact $send
    $answerRects=$null
    if($row.id -ceq 'M3890-M001'){
      $answerRects=Capture-Pilot '03-installed-answering' 'stop' 12 $typedRects
    }else{
      # Math can finish synchronously: accept voice only with an already persisted
      # full response, never as an inferred in-flight stop. No extra prompt.
      $transitionClock=[Diagnostics.Stopwatch]::StartNew()
      while($transitionClock.Elapsed.TotalSeconds -lt 12){
        $current=Get-Active (Read-Chat)
        if($current -and $current.id -ceq $cid -and @($current.messages).Count -ge 1){
          $answerRects=Pilot-ActionRects 'stop'
          if(!$answerRects -and @($current.messages).Count -eq 2){$answerRects=Pilot-ActionRects 'voice'}
          if($answerRects -and (Test-PilotWelcomeTransition $typedRects $answerRects)){break}
          if($answerRects){Need (Test-PilotStablePair $typedRects $answerRects) 'Unexpected half/replacement composer transition.'}
          $answerRects=$null
        }
        Start-Sleep -Milliseconds 100
      }
    }
    Need ([bool]$answerRects) 'Conversation pair not established after intentional first Send.'
    Assert-PilotTransition $typedRects $answerRects $cid ([string]$row.prompt)
    $s=Wait-State {param($s) $c=Get-Active $s; $c -and $c.id -ceq $cid -and @($c.messages).Count -ge 1} 20
    if(!$s){throw 'Submission not confirmed by application storage'}
    $c=Get-Active $s; $u=@($c.messages)[0]
    if($u.role -cne 'user' -or $u.content -cne $row.prompt -or $u.metadata.input_origin -cne 'typed'){throw 'Persisted typed prompt does not match frozen input'}
    $submitted++; Write-Host "M4280_SUBMITTED id=$($row.id)"
    $s=Wait-State {param($s)
      $c=Get-Active $s
      Need (Test-PilotPrompt $s $cid ([string]$row.prompt)) 'Response chat/prompt changed during native observation.'
      $done=@($c.messages).Count -eq 2
      $currentPair=Pilot-ActionRects 'stop'
      if(!$currentPair -and $done){$currentPair=Pilot-ActionRects 'voice'}
      Need (Test-PilotStablePair $answerRects $currentPair) 'Second composer identity/geometry transition or duplicate during same conversation.'
      return $done
    } 180
    if(!$s){Write-Host "M4280_TIMEOUT id=$($row.id) elapsed_ms=$($elapsed.ElapsedMilliseconds)";break}
    $settled=if($row.id -ceq 'M3890-M001'){Capture-Pilot '04-installed-settled' 'voice' 15}else{Wait-PilotPair 'voice' 15}
    Need (Test-PilotStablePair $answerRects $settled) 'Conversation microphone/action pair changed after response.'
    Need (Test-PilotStablePair $settled (Pilot-ActionRects 'voice')) 'Settled conversation action is unstable.'
    Write-Host ('TQ1610_CONVERSATION_STABLE_THROUGH_RESPONSE_AND_IDLE '+$row.id)
    $c=Get-Active $s; $a=@($c.messages)[1]; $u=@($c.messages)[0]
    if(@($c.messages).Count -ne 2 -or $u.role -cne 'user' -or $u.content -cne $row.prompt -or $a.role -cne 'assistant' -or !$a.id -or $a.id -ceq $u.id -or $a.metadata.app_version -notin @([string]$m.version,('V'+[string]$m.version))){
      Write-Host ("TQ1602_ANSWER_EVIDENCE_REFUSED count=$(@($c.messages).Count) user_role=$($u.role -ceq 'user') prompt_exact=$($u.content -ceq $row.prompt) assistant_role=$($a.role -ceq 'assistant') assistant_id_present=$([bool]$a.id) distinct_id=$($a.id -cne $u.id) signed_version_exact=$($a.metadata.app_version -in @([string]$m.version,('V'+[string]$m.version)))")
      throw 'Unexpected application-authored answer evidence'
    }
    Need ($a.metadata.core_failed -is [bool] -and !$a.metadata.core_failed -and ![string]::IsNullOrWhiteSpace([string]$a.content) -and @($a.metadata.composer_activity).Count -eq 0) 'Expected successful response without tool activity.'
    if($row.kind -ceq 'math'){
      Need ($a.metadata.response_origin -ceq 'deterministic_local_math' -and $a.metadata.runtime -ceq 'local_exact_math' -and [string]::IsNullOrEmpty([string]$a.metadata.active_model) -and $a.content -ceq $row.exact) 'Exact local math response or origin mismatch.'
      $mathCompleted++
    } elseif($row.kind -cin @('model','factual')){
      Need ($a.metadata.response_origin -ceq 'aurorafox_core' -and $a.metadata.active_model -ceq 'aurorafox-core.gguf') 'No actual pinned local model response.'
      if($row.kind -ceq 'model'){
        $modelCompleted++
        $grade=([string]$a.content -match $row.expected)
        if($grade){$genericPassed++}
      }else{
        $factualCompleted++
        $markers=@('ЛУЧ-683','СНЕГ-517','ОРЕОЛ-246')
        $present=@($markers|Where-Object {([string]$a.content).Contains($_,[StringComparison]::Ordinal)})
        $grade=($present.Count -eq 1 -and $present[0] -ceq $row.marker -and [string]$a.content -notmatch ('(?i)\b(?:не|нет)\s+'+[regex]::Escape($row.marker)))
        if($grade){$factualPassed++}
      }
      $pilotGrades.Add([ordered]@{id=$row.id;kind=$row.kind;strict_lexical_pass=[bool]$grade;expected=$(if($row.kind -ceq 'factual'){$row.marker}else{$row.expected});answer=[string]$a.content;answer_id=[string]$a.id})
      Write-PilotEvidence 'partial'
    } else {throw 'Unexpected frozen question kind.'}
    Assert-Seed
    $completed++; $prior=$cid
    $retainedRows.Add([ordered]@{id=$cid;prompt=[string]$u.content;answer=[string]$a.content;answer_id=[string]$a.id})
    $result=[ordered]@{id=$row.id; elapsed_ms=$elapsed.ElapsedMilliseconds; answer=[string]$a.content; origin=[string]$a.metadata.response_origin; active_model=[string]$a.metadata.active_model; runtime=[string]$a.metadata.runtime; core_failed=[bool]$a.metadata.core_failed; version=[string]$a.metadata.app_version}
    # Only public synthetic question output, no profile paths, messages from users, tokens, or uploads.
    if($result.answer.Length -gt 12000){throw 'Unexpectedly large synthetic answer; not printed'}
    Write-Host ('M4280_ANSWER '+($result|ConvertTo-Json -Compress -Depth 4))
    Write-Host ("M3820_PARTIAL_ENGINE_MEMORY id=$($row.id) engine_observed=$script:observedEngine exact_model_arg=$script:observedModelArg samples=$script:memorySamples total_physical_kib=$script:totalPhysicalKiB min_free_kib=$script:minFreePhysicalKiB peak_owned_working_set_bytes=$script:peakOwnedWorkingSet peak_owned_private_bytes=$script:peakOwnedPrivate")

  }
  Need ($submitted -eq 9 -and $completed -eq 9 -and $mathCompleted -eq 3 -and $modelCompleted -eq 3 -and $factualCompleted -eq 3) 'Current candidate nine-question benchmark incomplete.'
  Need ($genericPassed -ge 2 -and $factualPassed -eq 3) ('Native real factual quality gate failed: generic='+$genericPassed+'/3 factual='+$factualPassed+'/3')
  Need ($pilotCaptures.Count -eq 4) 'Required native installed composer captures incomplete.'
  Assert-Seed
  Write-Host ('TQ1610_NATIVE_REAL_QUALITY_GATE generic='+$genericPassed+'/3 factual='+$factualPassed+'/3 math='+$mathCompleted+'/3 exact_seed_preserved=true raw_answers_retained=true')
  Write-PilotEvidence 'complete'
  $allChats=@((Read-Chat).chats)
  foreach($rr in $retainedRows){
    $found=@($allChats|Where-Object id -CEQ $rr.id)
    Need ($found.Count -eq 1 -and @($found[0].messages).Count -eq 2 -and $found[0].messages[0].content -ceq $rr.prompt -and $found[0].messages[1].content -ceq $rr.answer -and $found[0].messages[1].id -ceq $rr.answer_id) 'Prior distinct benchmark chat did not persist unchanged.'
  }
  Write-Host 'TQ1610_NINE_DISTINCT_PERSISTED_CHAT_PAIRS_OK'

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
  Write-Host 'TQ1610_ACTUAL_UPDATED_LOCAL_BENCHMARK_OK THREE_GENERIC_THREE_FACTUAL_THREE_EXACT_MATH NO_EXTERNAL_HTTP NO_4GB_CLAIM'
} finally {
  Write-Host "M4280_PILOT_SUMMARY submitted=$submitted completed=$completed math=$mathCompleted generic=$modelCompleted generic_passed=$genericPassed factual=$factualCompleted factual_passed=$factualPassed planned=9"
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
