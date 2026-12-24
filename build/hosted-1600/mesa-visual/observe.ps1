$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and [Environment]::Is64BitProcess -and [Environment]::OSVersion.Version.Build -ge 26100 -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-native-qualification' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_JOB -ceq 'qualify' -and $env:GITHUB_SHA -cmatch '^[0-9a-f]{40}$' -and $env:TQ_BASE_VERSION -ceq '1.5.1.5' -and $env:TQ_MODE -ceq 'Commit' -and -not $env:GH_TOKEN -and -not $env:GITHUB_TOKEN -and -not $env:UPDATE_KEY_B64) 'Guard refused'
$tok=$null;$err=$null
$null=[Management.Automation.Language.Parser]::ParseFile($MyInvocation.MyCommand.Path,[ref]$tok,[ref]$err)
Need ($err.Count -eq 0) 'AST refused'
$runner=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')
$fixture=(Resolve-Path -LiteralPath $env:TQ_FIXTURE_ROOT).Path
Need ($fixture.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase) -and -not ((Get-Item -LiteralPath $fixture).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Fixture root refused'
$proof=Join-Path $fixture 'first-paint'
Need (-not(Test-Path -LiteralPath $proof)) 'Existing proof root refused'
[void][IO.Directory]::CreateDirectory($proof)
$png=Join-Path $proof 'own-window.png';$report=Join-Path $proof 'result.json'
$r=[ordered]@{schema='trenvoq.windows.mesa-module-window-diagnostic.v2';mesa_app_local=$false;mesa_modules_verified=$false;normal_main_window_accepted=$false;software_graphics_only=$true;status='BLOCKED';reason='not_completed';workflow_commit=$env:GITHUB_SHA;candidate_source='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647';signed_artifact=17762453173;target_sha='b36ffb566ca84abdd8e47cdf019657debb8b94a0d00668c77d98a91dacdaa3a2';headless=$false;input_or_resize=$false;desktop_capture=$false;window_capture=$false;compositor_pixels_proven=$false;actual_first_render_frame_proven=$false}
function SaveReport{$r|ConvertTo-Json -Depth 12 -Compress|Set-Content -LiteralPath $report -Encoding utf8NoBOM}
SaveReport
$p=$null;$bitmap=$null;$graphics=$null;$dc=[IntPtr]::Zero;$stage='native_receipt'
try{
 $n=Get-Content -Raw -LiteralPath (Join-Path $fixture 'native-summary.json')|ConvertFrom-Json
 Need ($n.signed_native_handoff_pass -eq $true -and $n.base_version -ceq '1.5.1.5' -and $n.mode -ceq 'Commit' -and $n.workflow_commit -ceq $env:GITHUB_SHA -and $n.source -ceq $r.candidate_source -and $n.signed_artifact -eq 17762453173 -and $n.signed_zip_sha -ceq '7942bc475aa63f39f61ba485b0c9576aedcfa4752a4104820279fd8771ec77f6' -and $n.target_sha -ceq $r.target_sha -and $n.target_bytes -eq 107855664) 'Receipt mismatch'
 $stage='installed_identity'
 $local=[Environment]::GetFolderPath('LocalApplicationData');$roaming=[Environment]::GetFolderPath('ApplicationData')
 Need ($local -ieq $env:LOCALAPPDATA -and $roaming -ieq $env:APPDATA) 'Known folders required'
 $reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
 $install=(Get-ItemProperty -LiteralPath $reg).InstallLocation.TrimEnd('\')
 Need ($install -ieq (Join-Path $local 'Programs/AuroraFox') -or $install -ieq (Join-Path $local 'Programs/TRENVOQ AI')) 'Wrong registry root'
 $app=Join-Path $install 'AuroraFox.exe'
 $file=Get-Item -LiteralPath $app
 Need (-not($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $file.Length -eq 107855664 -and (Hash $app) -ceq $r.target_sha) 'Candidate image mismatch'
 $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($app)
 Need ($v.FileMajorPart -eq 1 -and $v.FileMinorPart -eq 6 -and $v.FileBuildPart -eq 0 -and $v.FilePrivatePart -eq 0) 'Version mismatch'
 Need (@(Get-Process -Name AuroraFox -ErrorAction SilentlyContinue).Count -eq 0) 'Prior process remains'
 $stage='isolated_profile'
 $profile=Join-Path $roaming 'Godot/app_userdata/AuroraFox'
 Need (-not((Get-Item -LiteralPath $profile).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Bad profile root'
 $chat=Get-Content -Raw -LiteralPath (Join-Path $profile 'aurorafox_chats.json')|ConvertFrom-Json
 Need (@($chat.chats).Count -eq 1 -and $chat.chats[0].id -ceq 'q1600-synthetic' -and $chat.chats[0].title -ceq 'Synthetic qualification' -and @($chat.chats[0].messages).Count -eq 0) 'Not the isolated synthetic chat'
 $u=Get-Content -Raw -LiteralPath (Join-Path $profile 'aurora_update_settings.json')|ConvertFrom-Json
 $a=Get-Content -Raw -LiteralPath (Join-Path $profile 'aurora_voice_settings.json')|ConvertFrom-Json
 foreach($k in @('auto_check','auto_download','auto_apply')){Need ($u.$k -is [bool] -and -not $u.$k) 'Auto-update fixture disabled required'}
 foreach($k in @('enabled','auto_speak','startup_greeting')){Need ($a.$k -is [bool] -and -not $a.$k) 'Voice fixture disabled required'}
 Need ($a.mic_mode -ceq 'off') 'Microphone fixture disabled required'
 $stage='verified_mesa_app_local'
 Need (-not ((Get-Item -LiteralPath $install).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Install root reparse point'
 $expectedPath=Join-Path $env:TQ_WORKTREE 'build/hosted-1600/mesa-visual/r5-pins.json'
 Need ((Hash $expectedPath) -ceq '09667e04cae5ab0c03e008cd852538a8d7255c31d366838ce11da9f9792a5ef0') 'Exact R5 pin bytes'
 $expected=Get-Content -Raw -LiteralPath $expectedPath|ConvertFrom-Json
 $mesaProof=(Resolve-Path -LiteralPath $env:TQ_MESA_PROOF).Path
 Need ($mesaProof.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase) -and -not ((Get-Item -LiteralPath $mesaProof).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Mesa fixture root refused'
 $fresh=Get-Content -Raw -LiteralPath (Join-Path $mesaProof 'result.json')|ConvertFrom-Json
 Need ($fresh.workflow_commit -ceq $env:GITHUB_SHA -and $fresh.status -ceq 'WGL_SOFTWARE_CORE_PROBE_PASS' -and $fresh.package_signature_verified -eq $true -and $fresh.package_version -ceq $expected.package_version -and $fresh.archive_sha256 -ceq $expected.archive_sha256 -and $fresh.candidate_installed -eq $false -and $fresh.actual_gui -eq $false -and $fresh.probe.renderer -ceq $expected.probe.renderer -and $fresh.probe.version -ceq $expected.probe.version -and $fresh.probe.local_mesa_modules -eq $true -and $fresh.probe.core_profile -eq $true) 'Fresh standalone Mesa proof refused'
 $mesaWork=Split-Path -Parent $mesaProof
 Need ($mesaWork.StartsWith($runner+'\',[StringComparison]::OrdinalIgnoreCase) -and -not ((Get-Item -LiteralPath $mesaWork).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Mesa work root refused'
 Need (@($expected.dlls).Count -eq 16 -and @($fresh.dlls).Count -eq 16) 'Exact DLL count required'
 $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 foreach($d in $expected.dlls){
   Need ($d.name -cmatch '^[A-Za-z0-9._+\-]+\.dll$' -and $names.Add($d.name)) 'DLL name rejected'
   $f=@($fresh.dlls|Where-Object {$_.name -ceq $d.name})
   Need ($f.Count -eq 1 -and $f[0].sha256 -ceq $d.sha256 -and $f[0].bytes -eq $d.bytes -and $f[0].owner -ceq $d.owner) 'Fresh Mesa dependency identity differs'
   $from=Join-Path $mesaWork $d.name;$to=Join-Path $install $d.name
   $fi=Get-Item -LiteralPath $from
   Need (-not($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $fi.Length -eq $d.bytes -and (Hash $from) -ceq $d.sha256 -and -not(Test-Path -LiteralPath $to)) 'DLL not exact or destination occupied'
 }
 foreach($d in $expected.dlls){
   $from=Join-Path $mesaWork $d.name;$to=Join-Path $install $d.name
   [IO.File]::Copy($from,$to,$false)
   Need ((Hash $to) -ceq $d.sha256) 'Copied DLL changed'
 }
 Need ((Hash $app) -ceq $r.target_sha) 'Signed EXE changed'
 $r.mesa_app_local=$true;$r.mesa_package_version=$fresh.package_version;$r.mesa_probe_renderer=$fresh.probe.renderer;$r.mesa_probe_version=$fresh.probe.version;$r.mesa_dll_count=16;SaveReport
 $env:GALLIUM_DRIVER='llvmpipe';$env:LIBGL_ALWAYS_SOFTWARE='true'
 function ConfirmMesaModules {
   $p.Refresh()
   foreach($name in @('opengl32.dll','libgallium_wgl.dll')){
     $mods=@($p.Modules|Where-Object {$_.ModuleName -ieq $name})
     $pin=@($expected.dlls|Where-Object {$_.name -ceq $name})
     if($mods.Count -ne 1 -or $pin.Count -ne 1 -or $mods[0].FileName -ine (Join-Path $install $name) -or (Hash $mods[0].FileName) -cne $pin[0].sha256){return $false}
   }
   return $true
 }
 function SelectedGraphicsModules {
   $out=[ordered]@{}
   try {
    $p.Refresh()
    if($p.HasExited){return @{status='exited'}}
    $sys=[Environment]::SystemDirectory
    foreach($name in @('opengl32.dll','libgallium_wgl.dll','libEGL.dll','libGLESv2.dll','d3d11.dll','d3d12.dll','dxgi.dll','vulkan-1.dll')){
     $mods=@($p.Modules|Where-Object {$_.ModuleName -ieq $name})
     $o=@()
     foreach($m in $mods){
       $origin=if($m.FileName -ieq (Join-Path $install $name)){'app_local'}elseif($m.FileName -ieq (Join-Path $sys $name)){'system32'}else{'other'}
       $o+=@{origin=$origin}
     }
     $out[$name]=$o
    }
    return @{status='observed';modules=$out}
   }catch{return @{status='unavailable'}}
 }
 $stage='desktop_read'
 Add-Type -AssemblyName System.Drawing.Common
 Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class OwnWindowFirstPaint {
 [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
 [StructLayout(LayoutKind.Sequential)] public struct Point {public int X,Y;}
 private delegate bool EnumCallback(IntPtr hwnd,IntPtr data);
 [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
 [DllImport("user32.dll")] private static extern IntPtr GetProcessWindowStation();
 [DllImport("user32.dll")] private static extern IntPtr GetThreadDesktop(uint id);
 [DllImport("user32.dll")] private static extern IntPtr OpenInputDesktop(uint f,bool inherit,uint access);
 [DllImport("user32.dll")] private static extern bool CloseDesktop(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] private static extern bool GetUserObjectInformationW(IntPtr h,int index,StringBuilder text,uint size,out uint needed);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h,out uint id);
 [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h,uint flags);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h,ref Point p);
 [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr h,EnumCallback proc,IntPtr data);
 [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
 [DllImport("user32.dll",EntryPoint="SystemParametersInfoW")] public static extern bool ReadSystemParameters(uint action,uint arg,out Rect r,uint flags);
 [DllImport("dwmapi.dll",EntryPoint="DwmGetWindowAttribute")] public static extern int Frame(IntPtr h,int attr,out Rect r,int size);
 [DllImport("dwmapi.dll",EntryPoint="DwmGetWindowAttribute")] public static extern int Cloak(IntPtr h,int attr,out int value,int size);
 [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h,IntPtr dc,uint flags);
 private static string Name(IntPtr h){var s=new StringBuilder(512);uint n;return h!=IntPtr.Zero&&GetUserObjectInformationW(h,2,s,1024,out n)?s.ToString():"";}
 public static bool Interactive(){
  if(!Environment.UserInteractive||Name(GetProcessWindowStation())!="WinSta0"||Name(GetThreadDesktop(GetCurrentThreadId()))!="Default")return false;
  IntPtr d=OpenInputDesktop(0,false,1);if(d==IntPtr.Zero)return false;
  bool def=false,closed=false;try{def=Name(d)=="Default";}finally{closed=CloseDesktop(d);}return def&&closed;
 }
 public static uint Owner(IntPtr h){uint p;return GetWindowThreadProcessId(h,out p)!=0?p:0;}
 public static bool OwnChildren(IntPtr h,uint owner){
  bool all=true;EnumChildWindows(h,(c,unused)=>{if(Owner(c)!=owner){all=false;return false;}return true;},IntPtr.Zero);return all;
 }
}
'@ -Language CSharp
 $self=[Diagnostics.Process]::GetCurrentProcess()
 try{$session=$self.SessionId}finally{$self.Dispose()}
 Need ($session -gt 0 -and [OwnWindowFirstPaint]::Interactive()) 'Interactive default desktop required'
 $pre=[OwnWindowFirstPaint]::GetForegroundWindow()
 $prePid=[OwnWindowFirstPaint]::Owner($pre)
 Need ($pre -ne [IntPtr]::Zero -and $prePid -gt 0 -and $prePid -le [int]::MaxValue) 'Foreground missing'
 $preProc=[Diagnostics.Process]::GetProcessById([int]$prePid)
 try{Need ($preProc.SessionId -eq $session) 'Foreground session mismatch'}finally{$preProc.Dispose()}
 Need ([OwnWindowFirstPaint]::GetForegroundWindow() -eq $pre -and [OwnWindowFirstPaint]::Owner($pre) -eq $prePid) 'Foreground unstable'
 $stage='screen_geometry'
 $sw=[OwnWindowFirstPaint]::GetSystemMetrics(0);$sh=[OwnWindowFirstPaint]::GetSystemMetrics(1)
 $work=New-Object OwnWindowFirstPaint+Rect
 Need ([OwnWindowFirstPaint]::GetSystemMetrics(80) -eq 1 -and $sw -gt 0 -and $sh -gt 0 -and [OwnWindowFirstPaint]::ReadSystemParameters(0x0030,0,[ref]$work,0) -and $work.Right -gt $work.Left -and $work.Bottom -gt $work.Top -and [OwnWindowFirstPaint]::GetDpiForSystem() -eq 96 -and [OwnWindowFirstPaint]::GetDpiForWindow($pre) -eq 96) 'Single ordinary 96-DPI screen required'
 $r.desktop=@{session_id=$session;screen_width=$sw;screen_height=$sh;workarea=@($work.Left,$work.Top,$work.Right,$work.Bottom);system_context_dpi=96}
 $stage='normal_launch'
 $clock=[Diagnostics.Stopwatch]::StartNew()
 $p=Start-Process -FilePath $app -WorkingDirectory $install -PassThru -RedirectStandardOutput (Join-Path $fixture 'first-paint-app.stdout') -RedirectStandardError (Join-Path $fixture 'first-paint-app.stderr')
 $null=$p.Handle
 $started=$p.StartTime
 $diag=[ordered]@{polls=0;counts=[ordered]@{};last_own_geometry=$null;last_own_geometry_at_poll=0;last_own_flags=$null;last_own_flags_at_poll=0}
 $r.snapshot_diagnostics=$diag
 $diag.graphics_module_samples=@()
 $diag.last_graphics_modules=$null
 function Seen([string]$key){
  if(-not $diag.counts.Contains($key)){$diag.counts[$key]=0}
  $diag.counts[$key]=[int]$diag.counts[$key]+1
 }
 function Snapshot{
  $diag.polls=[int]$diag.polls+1
  try{
   $p.Refresh()
   if($p.HasExited){Seen 'process_exited';return $null}
   Seen 'process_alive'
   if($p.SessionId -ne $session -or $p.StartTime -ne $started -or $p.MainModule.FileName -ine $app){Seen 'process_identity_mismatch';return $null}
   Seen 'process_identity_ok'
   if($diag.polls -le 20 -or $diag.polls % 10 -eq 0){
    $sample=SelectedGraphicsModules
    $encoded=$sample|ConvertTo-Json -Depth 6 -Compress
    if($encoded -cne $diag.last_graphics_modules -and $diag.graphics_module_samples.Count -lt 12){
     $diag.graphics_module_samples+=@{at_ms=$clock.ElapsedMilliseconds;observation=$sample};$diag.last_graphics_modules=$encoded
    }
   }
   $fg=[OwnWindowFirstPaint]::GetForegroundWindow()
   $fgOwn=($fg -ne [IntPtr]::Zero -and [OwnWindowFirstPaint]::Owner($fg) -eq [uint32]$p.Id)
   if($fg -eq [IntPtr]::Zero){Seen 'foreground_missing'}elseif($fgOwn){Seen 'foreground_own'}else{Seen 'foreground_not_own'}
   $h=$p.MainWindowHandle
   if($h -eq [IntPtr]::Zero){Seen 'main_window_missing';return $null}
   if(-not [OwnWindowFirstPaint]::IsWindow($h) -or [OwnWindowFirstPaint]::Owner($h) -ne [uint32]$p.Id){Seen 'main_window_not_verified_own';return $null}
   Seen 'main_window_verified_own'
   $mainForeground=($fgOwn -and $fg -eq $h)
   if(-not $mainForeground){Seen 'main_window_not_foreground'}
   $root=([OwnWindowFirstPaint]::GetAncestor($h,2) -eq $h)
   $visible=[OwnWindowFirstPaint]::IsWindowVisible($h)
   $iconic=[OwnWindowFirstPaint]::IsIconic($h)
   $zoomed=[OwnWindowFirstPaint]::IsZoomed($h)
   $dpi=[OwnWindowFirstPaint]::GetDpiForWindow($h)
   $children=[OwnWindowFirstPaint]::OwnChildren($h,[uint32]$p.Id)
   $diag.last_own_flags=[ordered]@{foreground_own=$fgOwn;main_foreground=$mainForeground;root=$root;visible=$visible;iconic=$iconic;zoomed=$zoomed;dpi=$dpi;own_children=$children}
   $diag.last_own_flags_at_poll=$diag.polls
   if(-not $root){Seen 'main_window_not_root'}
   if(-not $visible){Seen 'main_window_not_visible'}
   if($iconic){Seen 'main_window_iconic'}
   if($zoomed){Seen 'main_window_zoomed'}
   if($dpi -ne 96){Seen 'main_window_dpi_not_96'}
   if(-not $children){Seen 'main_window_foreign_child'}
   $wr=New-Object OwnWindowFirstPaint+Rect;$fr=New-Object OwnWindowFirstPaint+Rect;$cr=New-Object OwnWindowFirstPaint+Rect;$cp=New-Object OwnWindowFirstPaint+Point;[int]$cloaked=0
   $wrOk=[OwnWindowFirstPaint]::GetWindowRect($h,[ref]$wr)
   $crOk=[OwnWindowFirstPaint]::GetClientRect($h,[ref]$cr)
   $cpOk=[OwnWindowFirstPaint]::ClientToScreen($h,[ref]$cp)
   $frOk=([OwnWindowFirstPaint]::Frame($h,9,[ref]$fr,16) -eq 0)
   $cloakOk=([OwnWindowFirstPaint]::Cloak($h,14,[ref]$cloaked,4) -eq 0)
   if(-not $wrOk){Seen 'window_rect_unavailable'}
   if(-not $crOk){Seen 'client_rect_unavailable'}
   if(-not $cpOk){Seen 'client_origin_unavailable'}
   if(-not $frOk){Seen 'visible_frame_unavailable'}
   if(-not $cloakOk){Seen 'cloak_state_unavailable'}elseif($cloaked -ne 0){Seen 'main_window_cloaked'}
   if(-not ($wrOk -and $crOk -and $cpOk -and $frOk -and $cloakOk)){return $null}
   $w=$wr.Right-$wr.Left;$height=$wr.Bottom-$wr.Top;$cw=$cr.Right-$cr.Left;$ch=$cr.Bottom-$cr.Top
   $geometry=[ordered]@{window=@($wr.Left,$wr.Top,$wr.Right,$wr.Bottom);visible_frame=@($fr.Left,$fr.Top,$fr.Right,$fr.Bottom);client_origin=@($cp.X,$cp.Y);client_size=@($cw,$ch);window_size=@($w,$height);window_dpi=$dpi;zoomed=$zoomed;iconic=$iconic}
   # Recheck ownership before retaining measurements; never retain raw handles/PIDs.
   if(-not [OwnWindowFirstPaint]::IsWindow($h) -or [OwnWindowFirstPaint]::Owner($h) -ne [uint32]$p.Id){Seen 'own_window_changed_during_read';return $null}
   $diag.last_own_geometry=$geometry;$diag.last_own_geometry_at_poll=$diag.polls
   $windowSizeOk=($w -ge 400 -and $height -ge 300 -and $w -le $sw -and $height -le $sh)
   $clientSizeOk=($cw -ge 300 -and $ch -ge 200)
   $smallSizeOk=($w -ge 250 -and $height -ge 100 -and $w -le $sw -and $height -le $sh -and $cw -ge 200 -and $ch -ge 70 -and -not ($windowSizeOk -and $clientSizeOk))
   $normalSizeOk=($windowSizeOk -and $clientSizeOk)
   $workFit=($fr.Left -ge $work.Left -and $fr.Top -ge $work.Top -and $fr.Right -le $work.Right -and $fr.Bottom -le $work.Bottom)
   $frameFit=($fr.Left -ge $wr.Left -and $fr.Top -ge $wr.Top -and $fr.Right -le $wr.Right -and $fr.Bottom -le $wr.Bottom -and $fr.Right -gt $fr.Left -and $fr.Bottom -gt $fr.Top)
   $clientFit=($cp.X -ge $wr.Left -and $cp.Y -ge $wr.Top -and $cp.X+$cw -le $wr.Right -and $cp.Y+$ch -le $wr.Bottom)
   if(-not $windowSizeOk){Seen 'window_size_outside_bounds'}
   if(-not $clientSizeOk){Seen 'client_size_below_minimum'}
   if(-not $workFit){Seen 'visible_frame_outside_workarea'}
   if(-not $frameFit){Seen 'visible_frame_outside_window_or_empty'}
   if(-not $clientFit){Seen 'client_outside_window'}
   $desktopOk=[OwnWindowFirstPaint]::Interactive()
   $fgStable=([OwnWindowFirstPaint]::GetForegroundWindow() -eq $h -and [OwnWindowFirstPaint]::Owner($h) -eq [uint32]$p.Id)
   if(-not $desktopOk){Seen 'interactive_desktop_lost'}
   if(-not $fgStable){Seen 'foreground_not_same_own_at_end'}
   if(-not ($mainForeground -and $root -and $visible -and -not $iconic -and -not $zoomed -and $dpi -eq 96 -and $children -and $cloaked -eq 0 -and ($normalSizeOk -or ($smallSizeOk -and $clock.ElapsedMilliseconds -ge 10000)) -and $workFit -and $frameFit -and $clientFit -and $desktopOk -and $fgStable)){return $null}
   Seen 'eligible_snapshot'
   return @{handle=$h;size=@($w,$height);geometry=$geometry;small=$smallSizeOk;stamp=($geometry|ConvertTo-Json -Compress)}
  }catch{
   Seen 'snapshot_api_exception'
   return $null
  }
 }
 $stage='first_stable_own_foreground'
 $s=$null;$prev=$null
 while($clock.ElapsedMilliseconds -lt 60000){
  $now=Snapshot
  if($now -and $prev -and $now.handle -eq $prev.handle -and $now.stamp -ceq $prev.stamp){Seen 'stable_eligible_pair';$s=$now;break}
  if($now -and $prev){Seen 'eligible_pair_geometry_or_handle_changed'}
  if($p.HasExited){break}
  $prev=$now;Start-Sleep -Milliseconds 100
 }
 $diag.elapsed_ms=$clock.ElapsedMilliseconds
 SaveReport
 $r.graphics_modules_at_observation=SelectedGraphicsModules
 $r.stderr_known_markers=@{opengl33=$false;angle=$false;egl=$false;initialize=$false}
 foreach($logname in @('first-paint-app.stdout','first-paint-app.stderr')){
   $logpath=Join-Path $fixture $logname
   try{if((Test-Path -LiteralPath $logpath) -and (Get-Item -LiteralPath $logpath).Length -le 1048576){
     $msg=Get-Content -Raw -LiteralPath $logpath
     if($msg){if($msg -match 'OpenGL 3[.]3'){$r.stderr_known_markers.opengl33=$true}
      if($msg -match 'ANGLE'){$r.stderr_known_markers.angle=$true}
      if($msg -match 'EGL'){$r.stderr_known_markers.egl=$true}
      if($msg -match 'Unable to initialize video driver'){$r.stderr_known_markers.initialize=$true}}
   }}catch{}
 }
 SaveReport
 Need ($null -ne $s) 'No stable naturally foreground own nonmaximized window fitting workarea'
 $stage='actual_app_mesa_modules'
 try{$r.mesa_modules_verified=ConfirmMesaModules}catch{$r.mesa_modules_verified=$false}
 if(-not $s.small){Need $r.mesa_modules_verified 'Actual app did not load validated Mesa DLLs'}
 $r.capture_scope=if($s.small){'small_owned_diagnostic_only'}else{'normal_sized_owned_window_review_required'}
 SaveReport
 $stage='own_hwnd_printwindow'
 $r.elapsed_ms_at_observation=$clock.ElapsedMilliseconds;$r.geometry=$s.geometry
 SaveReport
 $bitmap=[Drawing.Bitmap]::new([int]$s.size[0],[int]$s.size[1],[Drawing.Imaging.PixelFormat]::Format24bppRgb)
 $graphics=[Drawing.Graphics]::FromImage($bitmap)
 $graphics.Clear([Drawing.Color]::Black)
 $check=Snapshot
 Need ($check -and $check.handle -eq $s.handle -and $check.stamp -ceq $s.stamp) 'Window changed before capture'
 $dc=$graphics.GetHdc()
 try{$ok=[OwnWindowFirstPaint]::PrintWindow($s.handle,$dc,2)}finally{$graphics.ReleaseHdc($dc);$dc=[IntPtr]::Zero}
 Need $ok 'PrintWindow failed'
 $stage='post_capture_validation'
 $after=Snapshot
 Need ($after -and $after.handle -eq $s.handle -and $after.stamp -ceq $s.stamp -and (Hash $app) -ceq $r.target_sha -and ($s.small -or (ConfirmMesaModules))) 'Window changed during capture'
 # Sample client area only; reject uniform/blank results, not a visual-quality approval.
 $colors=[Collections.Generic.HashSet[int]]::new()
 $cx=[int]($s.geometry.client_origin[0]-$s.geometry.window[0]);$cy=[int]($s.geometry.client_origin[1]-$s.geometry.window[1])
 $cw=[int]$s.geometry.client_size[0];$ch=[int]$s.geometry.client_size[1]
 for($i=0;$i -lt 20;$i++){for($j=0;$j -lt 20;$j++){
   $x=$cx+[int][Math]::Floor(($i+0.5)*$cw/20);$y=$cy+[int][Math]::Floor(($j+0.5)*$ch/20)
   [void]$colors.Add($bitmap.GetPixel($x,$y).ToArgb())
 }}
 Need ($colors.Count -ge 16) 'Blank or low-information capture'
 $stage='save_capture'
 $bitmap.Save($png,[Drawing.Imaging.ImageFormat]::Png)
 $r.status=if($s.small){'MESA_SMALL_OWN_WINDOW_DIAGNOSTIC_CAPTURED'}else{'MESA_OWN_WINDOW_CAPTURED_REVIEW_REQUIRED'};$r.reason='none';$r.window_capture=$true;$r.capture_method='PrintWindow_PW_RENDERFULLCONTENT_own_HWND_only';$r.client_sample_distinct_colors=$colors.Count;$r.png_sha256=Hash $png;$r.png_bytes=(Get-Item -LiteralPath $png).Length
 SaveReport
}catch{
 $r.status='BLOCKED';$r.reason=$stage;$r.window_capture=$false
 if(Test-Path -LiteralPath $png){Remove-Item -LiteralPath $png -Force}
 SaveReport
}finally{
 if($graphics){$graphics.Dispose()}
 if($bitmap){$bitmap.Dispose()}
 if($p){
  try{if(-not $p.HasExited){$p.Kill();$null=$p.WaitForExit(5000)}}catch{}
  $p.Dispose()
 }
}
Write-Output ("TRENVOQ_FIRST_OWN_WINDOW_OBSERVATION "+$r.status)
if($r.status -cne 'MESA_OWN_WINDOW_CAPTURED_REVIEW_REQUIRED'){exit 78}
