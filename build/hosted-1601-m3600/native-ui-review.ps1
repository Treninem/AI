[CmdletBinding()]
param([Parameter(Mandatory)][Diagnostics.Process]$Process,
      [Parameter(Mandatory)][string]$Live,
      [Parameter(Mandatory)][string]$ExpectedSha256,
      [Parameter(Mandatory)][string]$Source,
      [Parameter(Mandatory)][string]$Evidence)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-native-qualification' -and $env:GITHUB_EVENT_NAME -ceq 'push') 'Owned native review only.'
foreach($secret in @('GH_TOKEN','GITHUB_TOKEN','UPDATE_KEY_B64','AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64')){Need (![Environment]::GetEnvironmentVariable($secret,'Process')) 'Credentials prohibited in review.'}
$prefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$Evidence=[IO.Path]::GetFullPath($Evidence)
Need ($Evidence.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($Evidence) -ceq 'tq-1610-ui-evidence' -and !(Test-Path -LiteralPath $Evidence)) 'Unsafe or existing evidence directory.'
Need ([IO.Path]::GetFullPath($Live).StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and (Get-FileHash -LiteralPath $Live -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $ExpectedSha256) 'Wrong live candidate.'
Need ((& git -C $Source rev-parse HEAD).Trim() -ceq '5ff099fb3b5ea63c7770356d2a4016ede254f489') 'Wrong reviewed product.'
Add-Type -AssemblyName System.Drawing, UIAutomationClient, UIAutomationTypes
if(-not ('Tq1602ReviewNative' -as [type])){Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Tq1602ReviewNative {
 [StructLayout(LayoutKind.Sequential)] public struct RECT {public int Left,Top,Right,Bottom;}
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int cmd);
 [StructLayout(LayoutKind.Sequential)] public struct POINT {public int X,Y;}
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h,ref POINT p);
 // Measure the exact visible solid-fill component, excluding its one-pixel border.
 public static RECT[] FindCompactFillBoxes(int[] pixels,int width,int height,int expectedLeft) {
  if(pixels==null || width<35 || height<30 || pixels.Length!=width*height) throw new ArgumentException("Invalid owned key region");
  int[] queue=new int[pixels.Length]; bool[] visited=new bool[pixels.Length];
  var results=new System.Collections.Generic.List<RECT>();
  for(int i=0;i<pixels.Length;i++) {
   if(visited[i] || !CompactFill(pixels[i])) continue;
   int head=0,tail=0; queue[tail++]=i; visited[i]=true;
   int left=width,top=height,right=-1,bottom=-1;
   while(head<tail) {
    int v=queue[head++],x=v%width,y=v/width;
    left=Math.Min(left,x);right=Math.Max(right,x);top=Math.Min(top,y);bottom=Math.Max(bottom,y);
    if(x>0) Visit(v-1,pixels,visited,queue,ref tail); if(x+1<width) Visit(v+1,pixels,visited,queue,ref tail);
    if(y>0) Visit(v-width,pixels,visited,queue,ref tail); if(y+1<height) Visit(v+width,pixels,visited,queue,ref tail);
   }
   int w=right-left+1,h=bottom-top+1;
   // Only whole left-aligned square action frames. Never accept clipped fragments or incidental pixels.
   if(left>0 && top>0 && right<width-1 && bottom<height-1 && Math.Abs(left-expectedLeft)<=2 && w>=18 && w<=32 && h>=18 && h<=32 && Math.Abs(w-h)<=2 && tail>=w*h/3)
    results.Add(new RECT{Left=left-1,Top=top-1,Right=right+2,Bottom=bottom+2});
  }
  return results.ToArray();
 }
 private static bool CompactFill(int argb){int rgb=argb&0xffffff;return rgb==0x281a3a || rgb==0x1c1725 || rgb==0x3d2656 || rgb==0x50306e || rgb==0x58367a;}
 private static void Visit(int idx,int[] pixels,bool[] visited,int[] queue,ref int tail){if(!visited[idx] && CompactFill(pixels[idx])){visited[idx]=true;queue[tail++]=idx;}}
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
   [StructLayout(LayoutKind.Sequential)] private struct MOUSEINPUT { public int dx,dy; public uint data,flags,time; public UIntPtr extra; }
   [StructLayout(LayoutKind.Sequential)] private struct KEYBDINPUT { public ushort vk,scan; public uint flags,time; public UIntPtr extra; }
   [StructLayout(LayoutKind.Explicit)] private struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mouse; [FieldOffset(0)] public KEYBDINPUT key; }
   [StructLayout(LayoutKind.Sequential)] private struct INPUT { public uint type; public INPUTUNION data; }
   [DllImport("user32.dll")] private static extern short GetAsyncKeyState(int key);
   [DllImport("user32.dll",SetLastError=true)] private static extern uint SendInput(uint count, INPUT[] input, int size);
   public static int CheckLayout() {
     int size=Marshal.SizeOf(typeof(INPUT)); if ((IntPtr.Size==8 && size!=40)||(IntPtr.Size==4 && size!=28)) throw new InvalidOperationException("INPUT layout mismatch"); return size;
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

 public static void ClearLiteral(IntPtr expected) {
   if(expected==IntPtr.Zero || GetForegroundWindow()!=expected) throw new InvalidOperationException("Wrong foreground");
   foreach(int modifier in new int[]{0x10,0x11,0x12,0x5B,0x5C}) if((GetAsyncKeyState(modifier)&0x8000)!=0) throw new InvalidOperationException("Modifier already down");
   var inputs=new INPUT[6]; for(int i=0;i<6;i++) inputs[i].type=1;
   inputs[0].data.key.vk=0x11; inputs[1].data.key.vk=0x41;
   inputs[2].data.key.vk=0x41; inputs[2].data.key.flags=2;
   inputs[3].data.key.vk=0x11; inputs[3].data.key.flags=2;
   inputs[4].data.key.vk=0x2e; inputs[5].data.key.vk=0x2e; inputs[5].data.key.flags=2;
   if(GetForegroundWindow()!=expected || SendInput(6,inputs,CheckLayout())!=6 || GetForegroundWindow()!=expected) throw new InvalidOperationException("Owned draft clear not admitted");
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
    if(($Id -and $c.AutomationId -ceq $Id) -or ($Name -and ($c.Name -ceq $Name -or ($Button -and $c.HelpText -ceq $Name)))){$matches.Add($e)}
  }catch [Windows.Automation.ElementNotAvailableException]{continue}
 }
 if($matches.Count -eq 1){return $matches[0]}
 if($Id){$exact=@($matches|Where-Object {$_.Current.AutomationId -ceq $Id}); if($exact.Count -eq 1){return $exact[0]}}
 return $null
}
# Report only static expected captions/IDs from the reviewed synthetic app.
# Never print arbitrary control values, edit text, keys, or credentials.
function WriteOwnedDiagnostic([string]$Id,[string]$Name,[bool]$Button){
 $r=Root
 $knownNames=@('Настройки','Инструменты и подключения','Открыть базу знаний','База знаний TRENVOQ AI','Настроить компьютерный режим','Компьютерный режим','Разрешить экран, мышь и клавиатуру','Автопродолжение безопасной цепочки','Открыть API и интеграции','API и интеграции','Запускать локальный API вместе с TRENVOQ AI','Назад к настройкам','Вернуться в приложение','Аккаунт и память • В разработке')
 $knownIds=@('SettingsTitle','SettingsDoneButton','SettingsOpenKnowledge','KnowledgeHeading','SettingsOpenComputer','ComputerAgentHeading','ComputerAgentToggle','ComputerAgentAuto','ComputerAgentStatus','SettingsOpenApi','ApiSettingsHeading','SettingsNav_tools','SettingsNav_account')
 if($Name -and $Name -notin $knownNames){$knownNames+= $Name}
 if($Id -and $Id -notin $knownIds){$knownIds+= $Id}
 $counts=[ordered]@{owned=0;offscreen=0;matched=0;reported=0;unavailable=0}
 $nodes=[Collections.Generic.List[object]]::new()
 foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
  try{
   $c=$e.Current
   if($c.ProcessId -ne $Process.Id){continue}
   $counts.owned++
   if($c.IsOffscreen){$counts.offscreen++}
   $knownStatus=($c.Name -ceq 'Компьютерный режим выключен. Проверяю службу…' -or $c.Name -ceq 'Компьютерный режим выключен. Служба не отвечает. Чат доступен отдельно.' -or $c.Name -ceq 'Компьютерный режим выключен. Служба отвечает. Управление компьютером ещё не проверено.' -or $c.Name -ceq 'Компьютерный режим выключен. Служба отвечает; безопасное управление пока недоступно.' -or $c.Name -ceq 'Компьютерный режим выключен. Ответ службы не подтверждён. Чат доступен отдельно.' -or $c.Name -ceq 'Компьютерный режим выключен. Компьютерный режим недоступен на этой платформе.')
   if(!$knownStatus -and $c.Name -notin $knownNames -and $c.AutomationId -notin $knownIds){continue}
   $counts.matched++
   if($nodes.Count -ge 60){continue}
   $b=$c.BoundingRectangle
   $rect=if($b.IsEmpty){@()}else{@([math]::Round($b.X),[math]::Round($b.Y),[math]::Round($b.Width),[math]::Round($b.Height))}
   $nodes.Add([ordered]@{name=$(if($knownStatus -or $c.Name -in $knownNames){$c.Name}else{'other'});id=$(if($c.AutomationId -in $knownIds){$c.AutomationId}else{'other'});type=$c.ControlType.ProgrammaticName;offscreen=$c.IsOffscreen;enabled=$c.IsEnabled;rect=@($rect)})
   $counts.reported++
  }catch [Windows.Automation.ElementNotAvailableException]{$counts.unavailable++}
 }
 Write-Host ('WINDOWS_OWNED_UI_DIAGNOSTIC '+([ordered]@{expected_id=$Id;expected_name=$Name;button=$Button;counts=$counts;nodes=@($nodes.ToArray())}|ConvertTo-Json -Compress -Depth 6))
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
 try {WriteOwnedDiagnostic $Id $Name $Button; Capture 'diagnostic-navigation-failure'} catch {Write-Host 'WINDOWS_OWNED_UI_DIAGNOSTIC_CAPTURE_UNAVAILABLE'}
 throw ('Expected visible owned control absent or ambiguous: '+$Id+'/'+$Name)
}
# AccessKit can retain hidden settings-card labels with IsOffscreen=false.
# The displayed inline heading owns the full-width content area, unlike the
# cards behind it. Demand a unique owned Text in that region and a separate
# full-width, page-specific control below the heading. Never click the latter.
function InlinePageHeading([string]$Id,[string]$Name,[string]$AnchorName,[bool]$RequireDisabledStatus=$false){
 $sw=[Diagnostics.Stopwatch]::StartNew()
 while($sw.Elapsed.TotalSeconds -lt 12){
  $r=Root
  $h=$Process.MainWindowHandle
  $client=New-Object 'Tq1602ReviewNative+RECT'
  $origin=New-Object 'Tq1602ReviewNative+POINT'
  Need ([Tq1602ReviewNative]::GetClientRect($h,[ref]$client) -and [Tq1602ReviewNative]::ClientToScreen($h,[ref]$origin)) 'Inline client coordinates unavailable.'
  $w=$client.Right-$client.Left; $height=$client.Bottom-$client.Top
  Need ($w -ge 560 -and $height -ge 460) 'Inline client unexpectedly small.'
  $headings=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
  $anchors=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
  $status=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
  foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
   try{
    $c=$e.Current; $b=$c.BoundingRectangle
    if($c.ProcessId -ne $Process.Id -or $c.IsOffscreen -or $b.IsEmpty -or $b.Height -le 0){continue}
    $left=$b.X-$origin.X; $top=$b.Y-$origin.Y
    # The settings shell occupies the full client. Inline content starts at
    # the left margin, not after the underlying 212-pixel navigation column.
    if($left -lt 0 -or $left -gt $w*0.15 -or $b.Right -gt $origin.X+$w+2 -or $top -lt 0 -or $b.Bottom -gt $origin.Y+$height+2){continue}
    if($b.Width -ge $w*0.80 -and $c.Name -ceq $Name -and $c.ControlType -eq [Windows.Automation.ControlType]::Text -and $top -ge $height*0.10 -and $top -le $height*0.30){$headings.Add($e)}
    if($b.Width -ge $w*0.80 -and $c.Name -ceq $AnchorName -and ($c.ControlType -eq [Windows.Automation.ControlType]::Button -or $c.ControlType -eq [Windows.Automation.ControlType]::CheckBox)){$anchors.Add($e)}
    if($RequireDisabledStatus -and $b.Width -ge 120 -and $c.ControlType -eq [Windows.Automation.ControlType]::Text -and $c.Name.StartsWith('Компьютерный режим выключен.',[StringComparison]::Ordinal)){$status.Add($e)}
   }catch [Windows.Automation.ElementNotAvailableException]{continue}
  }
  $back=Visible 'SettingsDoneButton' 'Назад к настройкам' $true
  $lastCounts=[ordered]@{headings=$headings.Count;anchors=$anchors.Count;status=$status.Count;back=[bool]$back}
  if($headings.Count -eq 1 -and $anchors.Count -eq 1 -and $back -and $back.Current.Name -ceq 'Назад к настройкам'){
   $headingElement=$headings[0];$anchorElement=$anchors[0]
   if($anchorElement.Current.BoundingRectangle.Y -ge $headingElement.Current.BoundingRectangle.Bottom -and (!$RequireDisabledStatus -or ($status.Count -eq 1 -and $status[0].Current.BoundingRectangle.Y -gt $anchorElement.Current.BoundingRectangle.Y))){
    Write-Host ('WINDOWS_OWNED_INLINE_PAGE_PASS '+$Id+' '+($lastCounts|ConvertTo-Json -Compress))
    return $headingElement
   }
  }
  Start-Sleep -Milliseconds 250
 }
 try {WriteOwnedDiagnostic $Id $Name $false; Capture 'diagnostic-navigation-failure'} catch {Write-Host 'WINDOWS_OWNED_UI_DIAGNOSTIC_CAPTURE_UNAVAILABLE'}
 Write-Host ('WINDOWS_OWNED_INLINE_PAGE_COUNTS '+$Id+' '+($lastCounts|ConvertTo-Json -Compress))
 throw ('Expected unique inline page heading, anchor and back/status absent or ambiguous: '+$Id+'/'+$Name)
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
# Show a real hover tooltip without clicking the Computer settings navigation action.
function HoverOwnedAction([string]$Id,[string]$Name){
 $e=WaitVisible $Id $Name $true $true
 Need ($e.Current.Name -ceq $Name) 'Wrong accessible hover action.'
 $null=Root
 $h=$Process.MainWindowHandle
 [void][Tq1602ReviewNative]::SetForegroundWindow($h)
 Need ([Tq1602ReviewNative]::GetForegroundWindow() -eq $h) 'Owned app not foreground for hover.'
 $b=$e.Current.BoundingRectangle
 Need (!$b.IsEmpty -and $b.Width -gt 0 -and $b.Height -gt 0) 'Hover target has no bounds.'
 $pt=[Windows.Point]::new($b.X+$b.Width/2,$b.Y+$b.Height/2)
 $hit=[Windows.Automation.AutomationElement]::FromPoint($pt)
 $walker=[Windows.Automation.TreeWalker]::RawViewWalker
 $found=$false
 for($i=0;$hit -and $i -lt 8;$i++){
  if($hit.Current.ProcessId -ne $Process.Id){break}
  if($hit.Equals($e)){$found=$true;break}
  $hit=$walker.GetParent($hit)
 }
 Need $found 'Hover hit did not match intended owned action.'
 Need ([Tq1602ReviewNative]::SetCursorPos([int]$pt.X,[int]$pt.Y) -and [Tq1602ReviewNative]::GetForegroundWindow() -eq $h) 'Owned hover movement failed.'
 Start-Sleep -Milliseconds 950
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

function ComposerElement {
 $r=Root
 $matches=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
 foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
  try {$c=$e.Current;if($c.ProcessId -eq $Process.Id -and $c.IsEnabled -and !$c.IsOffscreen -and $c.ControlType -in @([Windows.Automation.ControlType]::Edit,[Windows.Automation.ControlType]::Document) -and ($c.AutomationId -ceq 'MessageInput' -or $c.Name -ceq 'Текст сообщения' -or $c.Name -like 'Сообщение для *' -or $c.HelpText -like 'Сообщение для *')){$matches.Add($e)}}catch [Windows.Automation.ElementNotAvailableException]{continue}
 }
 Need ($matches.Count -eq 1) 'Owned composer missing or ambiguous.'
 return $matches[0]
}
function ReadComposer($e){
 $null=Root
 $value=$null
 if($e.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$value)){return [string]$value.Current.Value}
 $read=$null
 Need ($e.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$read)) 'Composer text pattern not exposed.'
 return [string]$read.DocumentRange.GetText(-1)
}
function FocusComposer($e){
 $null=Root;$h=$Process.MainWindowHandle
 [void][Tq1602ReviewNative]::SetForegroundWindow($h)
 Need ([Tq1602ReviewNative]::GetForegroundWindow() -eq $h) 'Owned composer is not foreground.'
 $e.SetFocus();Start-Sleep -Milliseconds 180
 $f=[Windows.Automation.AutomationElement]::FocusedElement;$current=ComposerElement
 Need ($f -and $f.Current.ProcessId -eq $Process.Id -and $current.Current.HasKeyboardFocus -and ($f.GetRuntimeId() -join ',') -ceq ($e.GetRuntimeId() -join ',') -and ($current.GetRuntimeId() -join ',') -ceq ($e.GetRuntimeId() -join ',') -and [Tq1602ReviewNative]::GetForegroundWindow() -eq $h) 'Owned exact composer focus not proven.'
 return $h
}
function ChangeDraft([string]$before,[string]$after){
 $e=ComposerElement
 Need ((ReadComposer $e) -ceq $before) 'Unexpected composer draft before change.'
 $h=FocusComposer $e
 Need ((ReadComposer $e) -ceq $before) 'Draft changed during focus.'
 $value=$null
 if($e.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$value) -and !$value.Current.IsReadOnly){$value.SetValue($after)}
 elseif($after.Length -gt 0){[Tq1602ReviewNative]::TypeUnicode($h,$after)}else{[Tq1602ReviewNative]::ClearLiteral($h)}
 Start-Sleep -Milliseconds 350
 Need ((ReadComposer (ComposerElement)) -ceq $after) 'Exact composer draft readback mismatch; no submission.'
}
function ComposerActions([string]$expected){
 $r=Root
 $actions=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
 $mics=[Collections.Generic.List[Windows.Automation.AutomationElement]]::new()
 foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
  try{$c=$e.Current;if($c.ProcessId -ne $Process.Id -or $c.IsOffscreen -or $c.BoundingRectangle.IsEmpty -or $c.ControlType -ne [Windows.Automation.ControlType]::Button){continue}
   if($c.AutomationId -cin @('SendButton','DesktopLiveVoiceButton','DesktopComposerStop') -or $c.Name -cin @('Отправить','Голосовой чат','Начать голосовой чат','Остановить ответ','Запрос выполняется; остановка недоступна','Завершить голосовой чат') -or $c.HelpText -cin @('Отправить','Голосовой чат','Начать голосовой чат','Остановить ответ','Запрос выполняется; остановка недоступна','Завершить голосовой чат')){$actions.Add($e)}
   if($c.AutomationId -ceq 'VoiceMicButton' -or $c.Name -cin @('Начать диктовку','Нажмите, чтобы разрешить одну голосовую отправку') -or $c.HelpText -cin @('Начать диктовку','Нажмите, чтобы разрешить одну голосовую отправку')){$mics.Add($e)}
  }catch [Windows.Automation.ElementNotAvailableException]{continue}
 }
 Need ($actions.Count -eq 1 -and $mics.Count -eq 1) ('Exactly one visible composer action and separate microphone required: '+$actions.Count+'/'+$mics.Count)
 $c=$actions[0].Current
 if($expected -ceq 'voice'){Need ($c.AutomationId -ceq 'DesktopLiveVoiceButton' -or $c.Name -cin @('Голосовой чат','Начать голосовой чат') -or $c.HelpText -cin @('Голосовой чат','Начать голосовой чат')) 'Expected idle voice action.'}
 elseif($expected -ceq 'send'){Need ($c.AutomationId -ceq 'SendButton' -or $c.Name -ceq 'Отправить' -or $c.HelpText -ceq 'Отправить') 'Expected typed send action.'}
 else{throw 'Unsupported composer review action.'}
 CheckCompactGeometry $actions[0] ('composer '+$expected) 32 30
 CheckCompactGeometry $mics[0] ('composer mic '+$expected) 37 30
 $a=$c.BoundingRectangle;$m=$mics[0].Current.BoundingRectangle
 Need ([math]::Abs($a.Left-$m.Right-1) -le 2 -and [math]::Abs($a.Top-$m.Top) -le 1) 'Microphone not immediately left of single action.'
 return [ordered]@{action=@($a.Left,$a.Top,$a.Width,$a.Height);mic=@($m.Left,$m.Top,$m.Width,$m.Height)}
}
function MeasureBright([string]$capture,[double[]]$bounds,[string]$kind){
 $origin=New-Object 'Tq1602ReviewNative+POINT'
 Need ([Tq1602ReviewNative]::ClientToScreen($Process.MainWindowHandle,[ref]$origin)) 'Owned client origin unavailable.'
 $bitmap=[Drawing.Bitmap]::new((Join-Path $Evidence ($capture+'.png')))
 try{
  $x0=[int][math]::Round($bounds[0]-$origin.X);$y0=[int][math]::Round($bounds[1]-$origin.Y);$w=[int][math]::Round($bounds[2]);$h=[int][math]::Round($bounds[3])
  Need ($x0 -ge 0 -and $y0 -ge 0 -and $x0+$w -le $bitmap.Width -and $y0+$h -le $bitmap.Height) 'Bright glyph region outside capture.'
  $pts=[Collections.Generic.List[object]]::new()
  for($y=3;$y -lt $h-3;$y++){for($x=3;$x -lt $w-3;$x++){$c=$bitmap.GetPixel($x0+$x,$y0+$y);if($c.R -gt 170 -and $c.G -gt 125 -and $c.B -gt 170){$pts.Add([pscustomobject]@{x=$x;y=$y})}}}
  Need ($pts.Count -ge 12) 'Actual bright composer glyph not visible.'
  $left=($pts.x|Measure-Object -Minimum).Minimum;$right=($pts.x|Measure-Object -Maximum).Maximum;$top=($pts.y|Measure-Object -Minimum).Minimum;$bottom=($pts.y|Measure-Object -Maximum).Maximum
  $bw=$right-$left+1;$bh=$bottom-$top+1
  if($kind -ceq 'send'){
   $tip=@($pts|Where-Object {$_.x -eq $right});$tipY=($tip.y|Measure-Object -Average).Average
   Need ($bw -ge 10 -and $bw -le 18 -and $bh -ge 10 -and $bh -le 18 -and [math]::Abs($tipY-($h-1)/2) -le 3) 'Actual send glyph too large, missing, or not rightward centered.'
   $center=@($pts|Where-Object {[math]::Abs($_.y-$tipY) -le 2})
   Need (($center.x|Measure-Object -Maximum).Maximum -eq $right -and (($center.x|Measure-Object -Maximum).Maximum-($center.x|Measure-Object -Minimum).Minimum) -ge 6) 'Paper plane center-to-right bright stroke absent.'
  }else{Need ($bw -ge 6 -and $bw -le 20 -and $bh -ge 8 -and $bh -le 20) 'Adjacent visible composer glyph footprint outside expected bound.'}
  $geometry.Add([ordered]@{name=$kind;method='actual screenshot bright-pixel bounds';capture=$capture;bounds=@($left,$top,$bw,$bh);tipY=$(if($kind -ceq 'send'){$tipY}else{$null})})
 }finally{$bitmap.Dispose()}
}

$rows=[Collections.Generic.List[object]]::new()
$geometry=[Collections.Generic.List[object]]::new()
function CheckCompactGeometry($element,[string]$name,[int]$width,[int]$height){
 $b=$element.Current.BoundingRectangle
 $dpi=[Tq1602ReviewNative]::GetDpiForWindow($Process.MainWindowHandle)
 Need ($dpi -ge 96 -and $dpi -le 240) "Unsupported native DPI."
 # Godot may return DPI-independent actual pixels on this app; accept only the two defined physical interpretations.
 $scaled=$dpi/96.0
 $fits=(([math]::Abs($b.Width-$width) -le 2 -and [math]::Abs($b.Height-$height) -le 2) -or ([math]::Abs($b.Width-$width*$scaled) -le 2 -and [math]::Abs($b.Height-$height*$scaled) -le 2))
 Need (!$b.IsEmpty -and $fits) ("Compact geometry differs: "+$name+" "+$b.Width+"x"+$b.Height+" dpi="+$dpi)
 $geometry.Add([ordered]@{name=$name;expected=@($width,$height);actual=@($b.Width,$b.Height);dpi=$dpi})
}
# Independently measure the actual captured visual control frames. AccessKit's
# AutomationId need not equal a Godot node name, especially for icon-only buttons.
# Each ROI is owned by this exact app capture and anchored to the actual labeled
# player row's left edge. Only the expected number of complete square frames
# are allowed; no successful fallback if the old 28px frame is still rendered.
function CheckCompactPixels([string]$capture,[int]$left,[int]$y0,[int]$y1,[string[]]$names){
 $file=Join-Path $Evidence ($capture+'.png')
 Need (Test-Path -LiteralPath $file -PathType Leaf) 'Missing exact owned PNG for compact proof.'
 $bitmap=[Drawing.Bitmap]::new($file)
 try{
  $x0=$left-5;$x1=$left+40
  Need ($x0 -ge 0 -and $x1 -lt $bitmap.Width -and $y0 -ge 0 -and $y1 -lt $bitmap.Height -and $y1-$y0 -ge 30) 'Owned pixel region outside actual screenshot.'
  $width=$x1-$x0;$height=$y1-$y0
  $pixels=[int[]]::new($width*$height)
  for($y=0;$y -lt $height;$y++){for($x=0;$x -lt $width;$x++){$pixels[$y*$width+$x]=$bitmap.GetPixel($x0+$x,$y0+$y).ToArgb()}}
  $boxes=@([Tq1602ReviewNative]::FindCompactFillBoxes($pixels,$width,$height,6) | Sort-Object Top,Left)
  Need ($boxes.Count -eq $names.Count) ('Expected exact owned compact visual frame count in '+$capture+': observed '+$boxes.Count+' expected '+$names.Count)
  for($i=0;$i -lt $boxes.Count;$i++){
   $box=$boxes[$i];$w=$box.Right-$box.Left;$h=$box.Bottom-$box.Top
   Need ([math]::Abs($w-24) -le 1 -and [math]::Abs($h-24) -le 1) ('Actual compact pixel dimensions differ: '+$names[$i]+' '+$w+'x'+$h)
   $geometry.Add([ordered]@{name=$names[$i];method='owned screenshot exact solid-fill extent + 1px border';capture=$capture;expected=@(24,24);actual=@($w,$h);rect=@(($x0+$box.Left),($y0+$box.Top),$w,$h)})
  }
  WriteManifest 'partial'
  Write-Host ('TQ1610_NATIVE_COMPACT_PIXEL_GEOMETRY_OK '+$capture+' boxes='+$boxes.Count)
 }finally{$bitmap.Dispose()}
}
function WriteManifest([string]$state){
 $manifest=[ordered]@{schema='trenvoq.windows.native-ui-review.v2';source_commit='5ff099fb3b5ea63c7770356d2a4016ede254f489';executable_sha256=$ExpectedSha256;native_ui_automation='InvokePattern and guarded foreground mouse';capture_method='PrintWindow client';captures=@($rows.ToArray());geometry=@($geometry.ToArray());visual_review='pending-human-inspection';capture_state=$state;limitations='No mutation execution, native edge-drag or minimum constraint, physical audio, or full visual verdict is proved by captures.'}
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
$idle=ComposerActions 'voice'
MeasureBright '01-chat-maximized' $idle.mic 'mic-empty'
MeasureBright '01-chat-maximized' $idle.action 'voice'
ChangeDraft '' 'TQ 1610'
Capture '02-chat-typed'
$typed=ComposerActions 'send'
Need (($idle.mic -join ',') -ceq ($typed.mic -join ',') -and ($idle.action -join ',') -ceq ($typed.action -join ',')) 'Actual microphone or right slot shifted when text entered.'
MeasureBright '02-chat-typed' $typed.mic 'mic-typed'
MeasureBright '02-chat-typed' $typed.action 'send'
ChangeDraft 'TQ 1610' ''
Capture '03-chat-cleared'
$cleared=ComposerActions 'voice'
Need (($idle.mic -join ',') -ceq ($cleared.mic -join ',') -and ($idle.action -join ',') -ceq ($cleared.action -join ',')) 'Actual empty slot not restored after clear.'
WriteManifest 'partial'
Write-Host 'TQ1610_NATIVE_COMPOSER_EMPTY_TYPED_CLEARED_ONE_SLOT_BRIGHT_GLYPH_OK NO_SUBMISSION' 
$toggle=Visible 'DesktopSidebarToggle' 'Свернуть боковую панель' $true
if(!$toggle){$toggle=WaitVisible 'DesktopSidebarToggle' 'Развернуть боковую панель' $true}
$oldName=$toggle.Current.Name
OpenSettings
# Idle mutation controls only. Never invoke play/pause/stop, permission switches,
# load a model, or fabricate an active mutation in native evidence.
Activate 'SettingsNav_autonomy' 'Автономность'
Activate 'SettingsManualImprovementToggle' 'Задать цель' $true
$sw=[Diagnostics.Stopwatch]::StartNew()
do {
 $controls=@(
  (Visible 'MutationPlay' 'Запустить или продолжить мутации' $true $false $true),
  (Visible 'MutationPause' 'Приостановить на безопасном этапе' $true $false $true),
  (Visible 'MutationStop' 'Остановить и не применять результаты' $true $false $true))
 if(@($controls | Where-Object {$_}).Count -eq 3){break}
 $off=Visible 'MutationPlay' 'Запустить или продолжить мутации' $true $true $true
 $scroll=$null
 if($off -and $off.TryGetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}else{$null=Root;[Tq1602ReviewNative]::ScrollOwned($Process.MainWindowHandle,-1)}
 Start-Sleep -Milliseconds 250
}while($sw.Elapsed.TotalSeconds -lt 12)
Capture '04-autonomy-idle-mutation-controls'
Need (@($controls | Where-Object {$_}).Count -eq 3) 'Three idle mutation controls were not visibly admitted.'
$rects=@($controls | ForEach-Object {$_.Current.BoundingRectangle})
$widthSpread=($rects.Width | Measure-Object -Maximum).Maximum-($rects.Width | Measure-Object -Minimum).Minimum
$heightSpread=($rects.Height | Measure-Object -Maximum).Maximum-($rects.Height | Measure-Object -Minimum).Minimum
Need ($widthSpread -le 3 -and $heightSpread -le 3 -and $rects[0].Width -gt 20 -and $rects[0].Height -gt 15) 'Real mutation controls have mismatched dimensions.'
Need ($rects[0].Right -le $rects[1].Left+2 -and $rects[1].Right -le $rects[2].Left+2) 'Real mutation controls overlap.'
$hints=@('Запустить или продолжить мутации','Приостановить на безопасном этапе','Остановить и не применять результаты')
for($i=0;$i -lt 3;$i++){
 Need ($controls[$i].Current.Name -ceq $hints[$i] -or $controls[$i].Current.HelpText -ceq $hints[$i]) 'Exact mutation accessible hint unavailable.'
 CheckCompactGeometry $controls[$i] $hints[$i] 24 24
}
Need ([math]::Abs($rects[1].Left-$rects[0].Left-32) -le 2 -and [math]::Abs($rects[2].Left-$rects[1].Left-32) -le 2 -and [math]::Abs($rects[1].Top-$rects[0].Top) -le 1 -and [math]::Abs($rects[2].Top-$rects[0].Top) -le 1) 'Actual three icon-only row not equally spaced.'
$labels=@()
$r=Root
foreach($e in $r.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
 try{$c=$e.Current;if($c.ProcessId -eq $Process.Id -and !$c.IsOffscreen -and $c.Name.StartsWith('Мутации • В разработке',[StringComparison]::Ordinal)){$labels+= $e}}catch [Windows.Automation.ElementNotAvailableException]{continue}
}
Need ($labels.Count -ge 1) 'Visible honest mutation development status not exposed.'

$origin=New-Object 'Tq1602ReviewNative+POINT'
Need ([Tq1602ReviewNative]::ClientToScreen($Process.MainWindowHandle,[ref]$origin)) 'Owned client origin unavailable.'
$actionLeft=[int][math]::Round($rects[0].Left-$origin.X)
$manualTop=[int][math]::Round($rects[0].Top-$origin.Y)
$auto=Visible 'SettingsAutonomyRunNow' 'Запустить автоматическую проверку' $true $false $true
if($null -ne $auto){try{CheckCompactGeometry $auto 'Автоматическое развитие (UIA)' 24 24}catch{Write-Host 'TQ1610_AUTO_ICON_UIA_RECT_DISAGREES_PIXEL_PROOF_REQUIRED'}}else{Write-Host 'TQ1610_AUTO_ICON_UIA_ID_OR_CAPTION_UNEXPOSED_PIXEL_PROOF_REQUIRED'}
CheckCompactPixels '04-autonomy-idle-mutation-controls' $actionLeft 110 ($manualTop-10) @('Автоматическое развитие')
for($i=0;$i -lt 3;$i++){
 $left=[int][math]::Round($rects[$i].Left-$origin.X)
 CheckCompactPixels '04-autonomy-idle-mutation-controls' $left ($manualTop-7) ($manualTop+31) @($hints[$i])
}
Write-Host 'TQ1610_COMPACT_NATIVE_MUTATION_GEOMETRY_OK'
Activate 'SettingsDoneButton' 'Вернуться в приложение'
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
$refresh=Visible '' 'Обновить состояние ИИ и голоса' $true $false $true
$shortcut=Visible 'SettingsRepairDesktopShortcut' 'Добавить ярлык' $true $false $true
if($null -ne $refresh){try{CheckCompactGeometry $refresh 'Локальные модули (UIA)' 24 24}catch{Write-Host 'TQ1610_REFRESH_ICON_UIA_RECT_DISAGREES_PIXEL_PROOF_REQUIRED'}}else{Write-Host 'TQ1610_REFRESH_ICON_UIA_CAPTION_UNEXPOSED_PIXEL_PROOF_REQUIRED'}
if($null -ne $shortcut){try{CheckCompactGeometry $shortcut 'Ярлык (UIA)' 24 24}catch{Write-Host 'TQ1610_SHORTCUT_ICON_UIA_RECT_DISAGREES_PIXEL_PROOF_REQUIRED'}}else{Write-Host 'TQ1610_SHORTCUT_ICON_UIA_ID_OR_CAPTION_UNEXPOSED_PIXEL_PROOF_REQUIRED'}
CheckCompactPixels '07-settings-compact' $actionLeft 110 550 @('Локальные модули','Ярлык') 
Activate 'SettingsDoneButton' 'Вернуться в приложение'
$toggle=Visible 'DesktopSidebarToggle' 'Развернуть боковую панель' $true
if(!$toggle){$null=WaitVisible 'DesktopSidebarToggle' 'Свернуть боковую панель' $true}
[void][Tq1602ReviewNative]::ShowWindow($h,3)
Start-Sleep -Milliseconds 600
Capture '08-chat-maximized-again'
Need ($rows.Count -eq 8) 'Unexpected native screenshot count.'
WriteManifest 'complete'
Write-Host 'WINDOWS_NATIVE_UI_ROOT_NAVIGATION_AND_CAPTURE_COMPLETE VISUAL_REVIEW_PENDING'
