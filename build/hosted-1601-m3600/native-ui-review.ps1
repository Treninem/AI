[CmdletBinding()]
param([Parameter(Mandatory)][Diagnostics.Process]$Process,
      [Parameter(Mandatory)][string]$Live,
      [Parameter(Mandatory)][string]$ExpectedSha256,
      [Parameter(Mandatory)][string]$Source,
      [Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1602-native-qualification' -and $env:GITHUB_EVENT_NAME -ceq 'push') 'Owned native review only.'
foreach($secret in @('GH_TOKEN','GITHUB_TOKEN','UPDATE_KEY_B64','AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64')){Need (![Environment]::GetEnvironmentVariable($secret,'Process')) 'Credentials prohibited in review.'}
$prefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$Evidence=[IO.Path]::GetFullPath($Evidence)
Need ($Evidence.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($Evidence) -ceq 'tq-1602-ui-evidence' -and !(Test-Path -LiteralPath $Evidence)) 'Unsafe or existing evidence directory.'
Need ([IO.Path]::GetFullPath($Live).StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Get-FileHash -LiteralPath $Live -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $ExpectedSha256) 'Wrong live candidate.'
Need ((& git -C $Source rev-parse HEAD).Trim() -ceq '416f111f83a6c2150111bb09e89393f54720aa12') 'Wrong reviewed product.'
Add-Type -AssemblyName System.Drawing, UIAutomationClient, UIAutomationTypes
if(-not ('Tq1602ReviewNative' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Tq1602ReviewNative {
 [StructLayout(LayoutKind.Sequential)] public struct RECT {public int Left,Top,Right,Bottom;}
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int cmd);
 [StructLayout(LayoutKind.Sequential)] public struct POINT {public int X,Y;}
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h,ref POINT p);
 public static void ScrollOwned(IntPtr h,int detents) {
  RECT r;
  if(GetForegroundWindow()!=h || !GetClientRect(h,out r)) throw new InvalidOperationException("Wrong foreground for scroll");
  var pt=new POINT{X=r.Right*3/4,Y=r.Bottom/2};
  if(!ClientToScreen(h,ref pt) || GetAncestor(WindowFromPoint(pt),2)!=h || !SetCursorPos(pt.X,pt.Y) || GetForegroundWindow()!=h || GetAncestor(WindowFromPoint(pt),2)!=h)
   throw new InvalidOperationException("Scroll point not owned");
  mouse_event(0x0800,0,0,unchecked((uint)(detents*120)),UIntPtr.Zero);
 }
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT p);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h,uint flags);
 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int cx,int cy,uint flags);
 [DllImport("user32.dll")] private static extern void keybd_event(byte vk,byte scan,uint flags,UIntPtr extra);
 public static void OpenSettingsOwned(IntPtr h) {
  if(h==IntPtr.Zero || GetForegroundWindow()!=h) throw new InvalidOperationException("Wrong foreground for settings shortcut");
  keybd_event(0x11,0,0,UIntPtr.Zero);
  try {
   if(GetForegroundWindow()!=h) throw new InvalidOperationException("Foreground changed before shortcut");
   keybd_event(0xBC,0,0,UIntPtr.Zero); keybd_event(0xBC,0,2,UIntPtr.Zero);
  } finally { keybd_event(0x11,0,2,UIntPtr.Zero); }
 }
 [DllImport("user32.dll")] private static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
 public static void ClickOwned(IntPtr h,int x,int y) {
  var pt=new POINT{X=x,Y=y};
  if(h==IntPtr.Zero || GetForegroundWindow()!=h || GetAncestor(WindowFromPoint(pt),2)!=h)
   throw new InvalidOperationException("Mouse point not in exact foreground window");
  if(!SetCursorPos(x,y) || GetForegroundWindow()!=h || GetAncestor(WindowFromPoint(pt),2)!=h)
   throw new InvalidOperationException("Mouse point changed before click");
  mouse_event(0x0002,0,0,0,UIntPtr.Zero);
  mouse_event(0x0004,0,0,0,UIntPtr.Zero);
 }
 [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
}
'@
}
function Root {
 $Process.Refresh()
 Need (!$Process.HasExited -and [M3620ProcessIdentity]::Path($Process.Handle) -ieq $Live) 'Owned app identity lost.'
 $h=$Process.MainWindowHandle
 Need ($h -ne [IntPtr]::Zero) 'Owned app has no top-level window.'
 [uint32]$owner=0; [void][Tq1602ReviewNative]::GetWindowThreadProcessId($h,[ref]$owner)
 Need ($owner -eq $Process.Id) 'Window belongs to another process.'
 $r=[Windows.Automation.AutomationElement]::FromHandle($h)
 Need ($r -and $r.Current.ProcessId -eq $Process.Id) 'Accessibility root not owned.'
 return $r
}
function Visible([string]$Id,[string]$Name,[bool]$Button,[bool]$IncludeOffscreen=$false,[bool]$AllowDisabled=$false){
 $r=Root
 $matches=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
 foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
  try {$c=$e.Current
    $buttonType=($c.ControlType -eq [Windows.Automation.ControlType]::Button -or ($Id -ceq 'SettingsManualImprovementToggle' -and $c.ControlType -eq [Windows.Automation.ControlType]::CheckBox))
    if($c.ProcessId -ne $Process.Id -or (!$IncludeOffscreen -and $c.IsOffscreen) -or ($Button -and ((!$AllowDisabled -and !$c.IsEnabled) -or !$buttonType))){continue}
    if(!$Button -and $c.ControlType -eq [Windows.Automation.ControlType]::Button){continue}
    if(($Id -and $c.AutomationId -ceq $Id) -or ($Name -and $c.Name -ceq $Name)){$matches.Add($e)}
  }catch [Windows.Automation.ElementNotAvailableException]{continue}
 }
 if($matches.Count -eq 1){return $matches[0]}
 if($Id){$exact=@($matches|Where-Object {$_.Current.AutomationId -ceq $Id}); if($exact.Count -eq 1){return $exact[0]}}
 return $null
}
function WaitVisible([string]$Id,[string]$Name,[bool]$Button,[bool]$AllowPageScroll=$false){
 $sw=[Diagnostics.Stopwatch]::StartNew()
 while($sw.Elapsed.TotalSeconds -lt 12){
  $e=Visible $Id $Name $Button
  if($e){return $e}
  if($Button){
   $off=Visible $Id $Name $true $true
   $scroll=$null
   if($off -and $off.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){
    $scroll.ScrollIntoView()
   }elseif($AllowPageScroll){
    $null=Root
    [Tq1602ReviewNative]::ScrollOwned($Process.MainWindowHandle,-1)
   }
  }
  Start-Sleep -Milliseconds 250
 }
 throw ('Expected visible owned control absent or ambiguous: '+$Id+'/'+$Name)
}
function Activate([string]$Id,[string]$Name,[bool]$AllowPageScroll=$false){
 $e=WaitVisible $Id $Name $true $AllowPageScroll
 $pattern=$null
 if($e.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){
  $pattern.Invoke()
 }elseif($Id -ceq 'SettingsManualImprovementToggle' -and $e.TryGetCurrentPattern([Windows.Automation.TogglePattern]::Pattern,[ref]$pattern)){
  $pattern.Toggle()
 }else{throw ('No admitted native button pattern for '+$Id)}

 Start-Sleep -Milliseconds 350
 $null=Root
}
function MouseActivate([string]$Id,[string]$Name){
 $e=WaitVisible $Id $Name $true
 $h=$Process.MainWindowHandle
 [void][Tq1602ReviewNative]::SetForegroundWindow($h)
 Need ([Tq1602ReviewNative]::GetForegroundWindow() -eq $h) 'Owned app not foreground for mouse navigation.'
 $pt=$null
 try{$pt=$e.GetClickablePoint()}catch [Windows.Automation.NoClickablePointException]{
  $bounds=$e.Current.BoundingRectangle
  Need (!$bounds.IsEmpty -and $bounds.Width -gt 0 -and $bounds.Height -gt 0) 'No nonempty accessible bounds.'
  $pt=[Windows.Point]::new($bounds.X+$bounds.Width/2,$bounds.Y+$bounds.Height/2)
 }
 $hit=[Windows.Automation.AutomationElement]::FromPoint($pt)
 Need ($hit -and $hit.Current.ProcessId -eq $Process.Id) 'Mouse accessibility hit not owned.'
 # Confirm the target or its descendant, not a different owned control.
 $walker=[Windows.Automation.TreeWalker]::RawViewWalker
 $found=$false
 for($i=0;$hit -and $i -lt 8;$i++){
  if($hit.Equals($e)){$found=$true;break}
  $hit=$walker.GetParent($hit)
 }
 Need $found 'Clickable point did not hit intended control.'
 $null=Root
 [Tq1602ReviewNative]::ClickOwned($h,[int]$pt.X,[int]$pt.Y)
 Start-Sleep -Milliseconds 400
 $null=Root
}
function OpenSettings {
 $null=Root
 $h=$Process.MainWindowHandle
 [void][Tq1602ReviewNative]::SetForegroundWindow($h)
 Need ([Tq1602ReviewNative]::GetForegroundWindow() -eq $h) 'Owned app not foreground for settings.'
 [Tq1602ReviewNative]::OpenSettingsOwned($h)
 $null=WaitVisible 'SettingsTitle' 'Настройки' $false
}
$rows=[Collections.Generic.List[object]]::new()
function WriteManifest([string]$state){
 $manifest=[ordered]@{schema='trenvoq.windows.native-ui-review.v2';source_commit='416f111f83a6c2150111bb09e89393f54720aa12';executable_sha256=$ExpectedSha256;native_ui_automation='InvokePattern and guarded foreground mouse';capture_method='PrintWindow client';captures=@($rows.ToArray());visual_review='pending-human-inspection';capture_state=$state;limitations='No mutation execution, native edge-drag or minimum constraint, physical audio, or full visual verdict is proved by captures.'}
 $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $Evidence 'manifest.json') -Encoding utf8
}
function Capture([string]$name){
 $null=Root; $h=$Process.MainWindowHandle
 $rect=New-Object 'Tq1602ReviewNative+RECT'
 Need ([Tq1602ReviewNative]::GetClientRect($h,[ref]$rect)) 'Native client bounds unavailable.'
 $w=$rect.Right-$rect.Left; $height=$rect.Bottom-$rect.Top
 Need ($w -ge 560 -and $height -ge 460 -and $w -le 4000 -and $height -le 2500) 'Native client outside supported review dimensions.'
 $bitmap=[Drawing.Bitmap]::new($w,$height)
 try {
  $g=[Drawing.Graphics]::FromImage($bitmap)
  try {$hdc=$g.GetHdc();try {Need ([Tq1602ReviewNative]::PrintWindow($h,$hdc,3)) 'Native client renderer did not return pixels.'}finally{$g.ReleaseHdc($hdc)}}finally{$g.Dispose()}
  # Reject empty/flat/black images. This is not a visual defect judgment.
  $colors=[Collections.Generic.HashSet[int]]::new()
  for($y=4;$y -lt $height;$y+=8){for($x=4;$x -lt $w;$x+=8){[void]$colors.Add($bitmap.GetPixel($x,$y).ToArgb())}}
  Need ($colors.Count -ge 16) 'Blank or non-rendered client image refused.'
  $file=Join-Path $Evidence ($name+'.png');$bitmap.Save($file,[Drawing.Imaging.ImageFormat]::Png)
  $rows.Add([ordered]@{name=$name;width=$w;height=$height;sha256=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant();sample_colors=$colors.Count})
  WriteManifest 'partial'
  Write-Host ('WINDOWS_OWNED_CLIENT_CAPTURE '+$name+' '+$w+'x'+$height)
 }finally{$bitmap.Dispose()}
}
[void][IO.Directory]::CreateDirectory($Evidence)
# Only this path contains synthetic screenshots. No logs, executables, package or profile are eligible for upload.
Add-Content -LiteralPath $env:GITHUB_ENV -Value ('TQ_UI_REVIEW_ROOT='+$Evidence)
$null=Root
[void][Tq1602ReviewNative]::ShowWindow($Process.MainWindowHandle,3)
Start-Sleep -Milliseconds 750
Capture '01-chat-maximized'
# The original SettingsButton is hidden by the desktop account menu.
# Exercise an actual mouse click on the visible sidebar toggle, then restore.
$toggle=Visible 'DesktopSidebarToggle' 'Свернуть боковую панель' $true
if(!$toggle){$toggle=WaitVisible 'DesktopSidebarToggle' 'Развернуть боковую панель' $true}
$oldName=$toggle.Current.Name
Need ($oldName -in @('Свернуть боковую панель','Развернуть боковую панель')) 'Unexpected sidebar state.'
$newName=if($oldName -ceq 'Свернуть боковую панель'){'Развернуть боковую панель'}else{'Свернуть боковую панель'}
MouseActivate 'DesktopSidebarToggle' $oldName
$null=WaitVisible '' $newName $true
MouseActivate 'DesktopSidebarToggle' $newName
$null=WaitVisible '' $oldName $true
OpenSettings
$nav=@(
 @{key='general';label='Основное'},@{key='voice';label='Голос'},@{key='files';label='Файлы и проекты'},
 @{key='autonomy';label='Автономность'},@{key='tools';label='Инструменты и подключения'},@{key='developer';label='Для разработчика'}
)
foreach($p in $nav){
 Activate ('SettingsNav_'+$p.key) $p.label
 $null=WaitVisible '' $p.label $false
 Capture ('02-settings-'+$p.key)
}
# All three nested surfaces are opened via their actual settings buttons, not by
# changing scene state. The same owned window and Back control must persist.
Activate 'SettingsNav_tools' 'Инструменты и подключения'
$subpages=@(
 @{open='Открыть базу знаний';title='База знаний TRENVOQ AI';key='knowledge'},
 @{open='Настроить компьютерный режим';title='Компьютерный режим';key='computer'},
 @{open='Открыть API и интеграции';title='API и интеграции';key='api'}
)
foreach($sub in $subpages){
 Activate '' $sub.open $true
 $null=WaitVisible '' $sub.title $false
 $null=WaitVisible '' '← Назад к настройкам' $true
 Capture ('03-tools-'+$sub.key)
 Activate '' '← Назад к настройкам'
 $null=WaitVisible '' 'Инструменты и подключения' $false
}
# Idle mutation controls only. Never invoke play/pause/stop, permission switches,
# load a model, or fabricate an active mutation in native evidence.
Activate 'SettingsNav_autonomy' 'Автономность'
Activate 'SettingsManualImprovementToggle' 'Задать цель' $true
$sw=[Diagnostics.Stopwatch]::StartNew()
do {
 $controls=@(
  (Visible 'MutationPlay' 'Пуск' $true $false $true),
  (Visible 'MutationPause' 'Пауза' $true $false $true),
  (Visible 'MutationStop' 'Стоп' $true $false $true))
 if(@($controls | Where-Object {$_}).Count -eq 3){break}
 $off=Visible 'MutationPlay' 'Пуск' $true $true $true
 $scroll=$null
 if($off -and $off.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}else{$null=Root;[Tq1602ReviewNative]::ScrollOwned($Process.MainWindowHandle,-1)}
 Start-Sleep -Milliseconds 250
}while($sw.Elapsed.TotalSeconds -lt 12)
Need (@($controls | Where-Object {$_}).Count -eq 3) 'Three idle mutation controls were not visibly admitted.'
Capture '04-autonomy-idle-mutation-controls'
Activate 'SettingsDoneButton' '← Вернуться в приложение'
$null=WaitVisible 'DesktopSidebarToggle' $oldName $true
Capture '05-chat-return'
# Native restore/compact sizing using the actual HWND, not logical test fixtures.
# This checks real dimensions but intentionally does not claim edge-drag behavior.
$null=Root
$h=$Process.MainWindowHandle
[void][Tq1602ReviewNative]::ShowWindow($h,9)
Start-Sleep -Milliseconds 500
Need ([Tq1602ReviewNative]::SetWindowPos($h,[IntPtr]::Zero,0,0,800,600,0x0016)) 'Owned native resize failed.'
Start-Sleep -Milliseconds 600
$rect=New-Object 'Tq1602ReviewNative+RECT'
Need ([Tq1602ReviewNative]::GetClientRect($h,[ref]$rect)) 'Compact client bounds unavailable.'
Need (($rect.Right-$rect.Left) -ge 560 -and ($rect.Right-$rect.Left) -le 820 -and ($rect.Bottom-$rect.Top) -ge 460 -and ($rect.Bottom-$rect.Top) -le 620) 'Wrong actual compact dimensions.'
Capture '06-chat-compact'
# Use the same shipped desktop shortcut at compact size.
OpenSettings
Capture '07-settings-compact'
Activate 'SettingsDoneButton' '← Вернуться в приложение'
$toggle=Visible 'DesktopSidebarToggle' 'Развернуть боковую панель' $true
if(!$toggle){$null=WaitVisible 'DesktopSidebarToggle' 'Свернуть боковую панель' $true}
[void][Tq1602ReviewNative]::ShowWindow($h,3)
Start-Sleep -Milliseconds 600
Capture '08-chat-maximized-again'
Need ($rows.Count -eq 15) 'Unexpected native screenshot count.'
WriteManifest 'complete'
Write-Host 'WINDOWS_NATIVE_UI_ROOT_NAVIGATION_AND_CAPTURE_COMPLETE VISUAL_REVIEW_PENDING'
