$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Exists([string]$p){Test-Path -LiteralPath $p}
Need ($IsWindows -and [Environment]::Is64BitProcess -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-mesa-icd-ab' -and -not $env:GH_TOKEN -and -not $env:UPDATE_KEY_B64) 'Only the approved disposable hosted Windows VM'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
Need (([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Administrator prerequisite unavailable'
$path=Join-Path $env:TQ_MESA_SOURCE_ROOT 'build/hosted-1600/mesa-icd-ab'
$proof=$env:TQ_MESA_PROOF
Need ($proof -and (Test-Path -LiteralPath $proof -PathType Container)) 'Missing R5 work proof dir'
$work=Split-Path -Parent $proof
Need ((Split-Path -Parent $work) -ieq $env:RUNNER_TEMP -and (Split-Path -Leaf $proof) -ceq 'proof' -and (Split-Path -Leaf $work) -match '^tq-mesa-[0-9a-f]{32}$') 'Only owned runner directory'
$report=[ordered]@{schema='trenvoq.windows.mesa-icd-ab.v1';status='NOT_COMPLETED';reason='preflight';workflow_commit=$env:GITHUB_SHA;product_candidate='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647';scope='approved_disposable_icd_ab_test';candidate_installed=$false;actual_gui=$false;published=$false;injection=$false;mesa_exact=$false;system_graphics_changes_applied=$false;registry_changes_applied=$false;cleanup_verified=$false;phases=[ordered]@{A=@();B=@();C=@()};restoration=$null}
function Save{$report|ConvertTo-Json -Depth 16 -Compress|Set-Content -LiteralPath (Join-Path $proof 'icd-ab-proof.json') -Encoding utf8NoBOM}
Save
$native=$null;$wow=$null;$ownedParent=$false;$ownedKey=$false;$ownedTemp=$false;$ownedTarget=$false;$copiedComplete=$false
$haveSnapshot=$false;$aComplete=$false;$bComplete=$false;$baselineReady=$false;$changed=$false
$testError=$null;$cleanupErrors=[Collections.Generic.List[string]]::new()
$active=[Collections.Generic.List[Diagnostics.Process]]::new()
$parentPath='SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers'
$keyPath=$parentPath+'\MSOGL'
$regValues=[ordered]@{DLL='mesadrv.dll';DriverVersion=[int]1;Flags=[int]1;Version=[int]2}
$regKinds=[ordered]@{DLL=[Microsoft.Win32.RegistryValueKind]::String;DriverVersion=[Microsoft.Win32.RegistryValueKind]::DWord;Flags=[Microsoft.Win32.RegistryValueKind]::DWord;Version=[Microsoft.Win32.RegistryValueKind]::DWord}
$system=[Environment]::SystemDirectory
Need ($system -ieq (Join-Path $env:windir 'System32')) 'Native System32 required'
$msgl=Join-Path $system 'opengl32.dll'
$target=Join-Path $system 'mesadrv.dll'
$temp=Join-Path $system ('trenvoq-mesa-icd-'+[Guid]::NewGuid().ToString('N')+'.tmp')
$wowTarget=Join-Path $env:windir 'SysWOW64\mesadrv.dll'
$icdSha='3085cb1029cb3b55ef7236c79e631503875c1eb9fc6b1c76b35a7b7fa7df7c8e'
$icdBytes=23604018
$probeDir=Join-Path $work 'system-icd-probe'
$exe=Join-Path $probeDir 'system-icd-probe.exe'
function Test-Key($base,[string]$name){
 $k=$base.OpenSubKey($name,$false)
 if($null -eq $k){return $false}
 $k.Dispose();return $true
}
function Snapshot($base,[string]$name){
 $k=$base.OpenSubKey($name,$false)
 if($null -eq $k){return '{"exists":false}'}
 try{
  $values=@()
  foreach($n in @($k.GetValueNames()|Sort-Object -CaseSensitive)){
   $values+=@([ordered]@{name=$n;kind=[string]$k.GetValueKind($n);value=$k.GetValue($n,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)})
  }
  return ([ordered]@{exists=$true;values=$values;subkeys=@($k.GetSubKeyNames()|Sort-Object -CaseSensitive)}|ConvertTo-Json -Depth 8 -Compress)
 }finally{$k.Dispose()}
}
function TextHash([string]$s){[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($s))).ToLowerInvariant()}
function Check-Registry($k,[bool]$exact){
 Need ($null -ne $k -and $k.GetSubKeyNames().Count -eq 0) 'Unexpected MSOGL subtree'
 $names=@($k.GetValueNames())
 if($exact){Need ($names.Count -eq 4) 'Expected exact four MSOGL values'}
 foreach($name in $names){
   Need (@($regValues.Keys) -ccontains $name) ('Unexpected MSOGL value '+$name)
   Need ($k.GetValueKind($name) -eq $regKinds[$name] -and $k.GetValue($name) -ceq $regValues[$name]) ('Unexpected MSOGL content '+$name)
 }
}
function Check-File([string]$p,[long]$bytes,[string]$sha){
 Need (Test-Path -LiteralPath $p -PathType Leaf) ('Missing file '+(Split-Path -Leaf $p))
 $i=Get-Item -LiteralPath $p
 Need (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and $i.Length -eq $bytes -and (Hash $p) -ceq $sha) ('File pin mismatch '+$i.Name)
}
function Check-AppPins{
 foreach($d in $privateDeps){Check-File (Join-Path $probeDir $d.name) $d.bytes $d.sha256}
 Need (-not (Exists (Join-Path $probeDir 'opengl32.dll')) -and -not (Exists (Join-Path $probeDir 'libgallium_wgl.dll')) -and -not (Exists (Join-Path $probeDir 'mesadrv.dll'))) 'App-local GL wrapper or driver forbidden'
}
function Run-Phase([string]$phase){
 Check-AppPins
 foreach($mode in @('gdi_once','gdi_twice')){
  foreach($bits in @(24,32)){
   $report.reason=$phase+'_'+$mode+'_'+$bits;Save
   $out=Join-Path $probeDir ($report.reason+'.stdout.json')
   $err=Join-Path $probeDir ($report.reason+'.stderr.txt')
   $proc=Start-Process -FilePath $exe -ArgumentList @($mode,[string]$bits) -WorkingDirectory $probeDir -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
   $active.Add($proc)
   $row=[ordered]@{mode=$mode;requested_color_bits=$bits;owned_pid=$proc.Id;exit_code=$null;result=$null;observation='started'}
   $report.phases[$phase]+= @($row);Save
   Need ($proc.WaitForExit(30000)) 'Owned ICD probe timed out'
   $row.exit_code=$proc.ExitCode
   Need ($proc.ExitCode -eq 0 -and (Get-Item -LiteralPath $out).Length -le 16384) 'Owned ICD probe failed to report'
   $v=Get-Content -Raw -LiteralPath $out|ConvertFrom-Json
   $row.result=$v;$row.observation='reported';Save
   $alpha=if($bits -eq 24){0}else{8}
   Need ($v.schema -ceq 'trenvoq.wgl-icd-ab.probe.v1' -and $v.mode -ceq $mode -and $v.requested_color_bits -eq $bits -and $v.requested_alpha_bits -eq $alpha -and $v.requested_depth_bits -eq 24 -and $v.forward_compatible_requested -eq $true -and $v.status -cin @('core_ready','blocked')) 'Probe output identity'
   Need ($v.loaded_opengl_origin -cin @('absent','system32') -and $v.preloaded_opengl_origin -ceq 'absent' -and $v.gallium_origin -ceq 'absent') 'Refused unexpected OpenGL module origin'
   Need ($v.module_snapshots.Count -gt 0 -and $v.module_snapshots.Count -le 20 -and $v.pixel_results.Count -le 2) 'Probe output shape'
   foreach($s in $v.module_snapshots){
    Need ($s.opengl32 -cin @('absent','system32') -and $s.libgallium_wgl -ceq 'absent' -and $s.mesadrv -cin @('absent','system32')) 'Unexpected mapped GL module'
    if($phase -cne 'B'){Need ($s.mesadrv -ceq 'absent') 'Baseline unexpectedly mapped mesadrv'}
   }
   $ds=@($v.dependency_origins.PSObject.Properties)
   Need ($ds.Count -eq 14) 'Expected fourteen private dependency observations'
   foreach($d in $privateDeps){
    $x=@($ds|Where-Object {$_.Name -ceq $d.name})
    Need ($x.Count -eq 1 -and $x[0].Value -cin @('absent','app_local')) ('Unexpected private dependency origin '+$d.name)
    if($phase -cne 'B'){Need ($x[0].Value -ceq 'absent') ('Baseline unexpectedly mapped '+$d.name)}
   }
   if($phase -cne 'B'){Need ($v.mesadrv_origin -ceq 'absent') 'Baseline ICD collision'}
   if($v.status -ceq 'core_ready'){
    Need ($v.stage -ceq 'none' -and $v.core_current -eq $true -and ($v.major -gt 3 -or ($v.major -eq 3 -and $v.minor -ge 3)) -and ($v.profile_mask -band 1) -and ($v.context_flags -band 1)) 'Reported core context refused'
    if($phase -ceq 'B'){
     Need ($v.loaded_opengl_origin -ceq 'system32' -and $v.mesadrv_origin -ceq 'system32' -and $v.renderer -ceq 'llvmpipe (LLVM 23.1.8, 256 bits)' -and $v.version -ceq '4.6 (Core Profile) Mesa 26.3.3' -and @($ds|Where-Object {$_.Value -cne 'app_local'}).Count -eq 0) 'B core did not use exact Mesa ICD/closure'
    }
   }else{Need ($v.stage -cne 'none') 'Blocked stage missing'}
   Write-Host ('ICD_AB '+$phase+' '+$mode+' '+$bits+' status='+$v.status+' stage='+$v.stage+' opengl='+$v.loaded_opengl_origin+' mesadrv='+$v.mesadrv_origin+' renderer='+$v.renderer+' boot='+$v.boot_renderer)
  }
 }
 Need ($report.phases[$phase].Count -eq 4) 'Expected four independent probes per phase'
 Check-AppPins
}
function Stop-Owned{
 foreach($p in $active){
  try{if(-not $p.HasExited){$p.Kill();Need ($p.WaitForExit(5000)) 'Owned process still active'}}catch{$cleanupErrors.Add('owned_process_stop_failed')}
 }
}
function Cleanup{
 Stop-Owned
 if($cleanupErrors.Count -eq 0){
  if($ownedKey){
   try{
    $p=$native.OpenSubKey($parentPath,$true);Need ($null -ne $p) 'Owned parent missing'
    try{
     $k=$p.OpenSubKey('MSOGL',$false)
     try{Check-Registry $k $false}finally{if($null -ne $k){$k.Dispose()}}
     $p.DeleteSubKey('MSOGL',$false)
     $script:ownedKey=$false
    }finally{$p.Dispose()}
   }catch{$cleanupErrors.Add('owned_key_cleanup_refused')}
  }
  if($ownedParent -and -not $ownedKey){
   try{
    $p=$native.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion',$true);Need ($null -ne $p) 'CurrentVersion missing'
    try{
     $k=$p.OpenSubKey('OpenGLDrivers',$false)
     try{Need ($null -ne $k -and $k.GetValueNames().Count -eq 0 -and $k.GetSubKeyNames().Count -eq 0) 'Created parent no longer empty'}finally{if($null -ne $k){$k.Dispose()}}
     $p.DeleteSubKey('OpenGLDrivers',$false);$script:ownedParent=$false
    }finally{$p.Dispose()}
   }catch{$cleanupErrors.Add('owned_parent_cleanup_refused')}
  }
  if($ownedTarget -and -not $ownedKey){
   try{Check-File $target $icdBytes $icdSha;Remove-Item -LiteralPath $target -ErrorAction Stop;Need (-not (Exists $target)) 'Owned target still present';$script:ownedTarget=$false}catch{$cleanupErrors.Add('owned_target_cleanup_refused')}
  }
  if($ownedTemp){
   try{
    Need (Test-Path -LiteralPath $temp -PathType Leaf) 'Owned temporary file missing'
    Need (((Get-Item -LiteralPath $temp).Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'Owned temp reparse collision'
    if($copiedComplete){Check-File $temp $icdBytes $icdSha}
    Remove-Item -LiteralPath $temp -ErrorAction Stop;Need (-not (Exists $temp)) 'Owned temporary file still present';$script:ownedTemp=$false
   }catch{$cleanupErrors.Add('owned_temp_cleanup_refused')}
  }
 }
}
try{
 Need ((Hash (Join-Path $path 'r5-pins.json')) -ceq '09667e04cae5ab0c03e008cd852538a8d7255c31d366838ce11da9f9792a5ef0') 'Exact R5 pin bytes required'
 $old=Get-Content -Raw -LiteralPath (Join-Path $path 'r5-pins.json')|ConvertFrom-Json
 $cur=Get-Content -Raw -LiteralPath (Join-Path $proof 'result.json')|ConvertFrom-Json
 Need ($old.status -ceq 'WGL_SOFTWARE_CORE_PROBE_PASS' -and $cur.status -ceq $old.status -and $cur.package -ceq $old.package -and $cur.package_version -ceq $old.package_version -and $cur.archive_sha256 -ceq $old.archive_sha256 -and $cur.package_signature_verified -eq $true -and $cur.probe.local_mesa_modules -eq $true -and $cur.probe.renderer -ceq $old.probe.renderer -and $cur.probe.version -ceq $old.probe.version -and $old.dlls.Count -eq 16 -and $cur.dlls.Count -eq 16) 'Fresh signed R5 control mismatch'
 foreach($d in $old.dlls){
   $m=@($cur.dlls|Where-Object {$_.name -ceq $d.name})
   Need ($m.Count -eq 1 -and $m[0].owner -ceq $d.owner -and $m[0].sha256 -ceq $d.sha256 -and $m[0].bytes -eq $d.bytes) ('Fresh receipt mismatch '+$d.name)
   Check-File (Join-Path $work $d.name) $d.bytes $d.sha256
 }
 $privateDeps=@($old.dlls|Where-Object {$_.name -cne 'opengl32.dll' -and $_.name -cne 'libgallium_wgl.dll'})
 Need ($privateDeps.Count -eq 14) 'Exact fourteen app-local dependencies'
 $icdSource=Join-Path $work 'libgallium_wgl.dll';Check-File $icdSource $icdBytes $icdSha
 $report.mesa_exact=$true
 $report['icd_sha256']=$icdSha;$report['icd_bytes']=$icdBytes;$report['dependencies']=@($privateDeps);Save
 $native=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
 $wow=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry32)
 Need (-not (Test-Key $native $keyPath) -and -not (Test-Key $wow $keyPath)) 'Existing MSOGL: refuse all changes'
 Need (-not (Exists $target) -and -not (Exists $wowTarget) -and -not (Exists $temp)) 'Existing mesadrv or temp: refuse all changes'
 foreach($d in $privateDeps){Need (-not (Exists (Join-Path $system $d.name))) ('System DLL collision: '+$d.name)}
 Need (Test-Key $native 'SOFTWARE\Microsoft\Windows NT\CurrentVersion') 'Native registry parent missing'
 Need (Test-Path -LiteralPath $msgl -PathType Leaf) 'Microsoft opengl32.dll missing'
 $msglItem=Get-Item -LiteralPath $msgl;Need (($msglItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'Microsoft opengl32 reparse path refused'
 $msglSha=Hash $msgl;$msglBytes=$msglItem.Length
 $sig=Get-AuthenticodeSignature -LiteralPath $msgl
 Need ($sig.Status -eq [System.Management.Automation.SignatureStatus]::Valid -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match 'Microsoft') 'Microsoft host signature not verified'
 $before=Snapshot $native $parentPath;$beforeWow=Snapshot $wow $parentPath
 $parentWasPresent=Test-Key $native $parentPath
 $haveSnapshot=$true
 $report['microsoft_opengl32_sha256']=$msglSha;$report['microsoft_opengl32_bytes']=$msglBytes
 $report['native_parent_snapshot_before']=TextHash $before;$report['wow_parent_snapshot_before']=TextHash $beforeWow
 $report['native_msogl_preexisting']=$false;$report['wow_msogl_preexisting']=$false;$report['system_mesadrv_preexisting']=$false;Save
 Need (-not (Exists $probeDir)) 'Only new probe directory'
 [void][IO.Directory]::CreateDirectory($probeDir)
 foreach($d in $privateDeps){[IO.File]::Copy((Join-Path $work $d.name),(Join-Path $probeDir $d.name),$false)}
 Check-AppPins
 $report.reason='msvc_build';Save
 $vswhere=Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft Visual Studio\Installer\vswhere.exe'
 Need (Test-Path -LiteralPath $vswhere -PathType Leaf) 'No MSVC'
 $vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
 Need ($LASTEXITCODE -eq 0 -and $vs) 'MSVC path unavailable'
 Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
 Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
 $cl=(Get-Command cl.exe -ErrorAction Stop).Source;$dumpbin=(Get-Command dumpbin.exe -ErrorAction Stop).Source
 $source=Join-Path $path 'icd.cpp';Need ((Hash $source) -ceq '2fa56cf5bff1dca92572c1b66e6ee996e98f0cb4a4076f477254690b4e99f677') 'ICD source hash'
 $obj=Join-Path $probeDir 'icd.obj'
 & $cl /nologo /EHsc /O2 /W4 /wd4191 /MT "/Fe:$exe" "/Fo:$obj" $source /link user32.lib gdi32.lib
 Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) 'ICD build failed'
 $dep=@(& $dumpbin /nologo /dependents $exe)
 Need ($LASTEXITCODE -eq 0 -and ($dep -join [Environment]::NewLine) -match '(?im)^\s*GDI32\.dll\s*$' -and ($dep -join [Environment]::NewLine) -notmatch '(?im)^\s*(opengl32|mesadrv|libgallium_wgl)\.dll\s*$') 'ICD probe must not statically import GL'
 $report['exe_sha256']=(Hash $exe)
 Need (-not $env:MESA_GL_VERSION_OVERRIDE -and -not $env:MESA_GLSL_VERSION_OVERRIDE) 'Unexpected GL version override'
 $env:GALLIUM_DRIVER='llvmpipe';$env:LIBGL_ALWAYS_SOFTWARE='true'
 Run-Phase A;$aComplete=$true
 $baselineReady=@($report.phases.A|Where-Object {$_.result.status -ceq 'core_ready'}).Count -gt 0
 if(-not $baselineReady){
   Need ((Snapshot $native $parentPath) -ceq $before -and (Snapshot $wow $parentPath) -ceq $beforeWow -and -not (Test-Key $native $keyPath) -and -not (Test-Key $wow $keyPath) -and -not (Exists $target) -and -not (Exists $temp) -and -not (Exists $wowTarget)) 'State changed during baseline; refuse modification'
   Check-File $msgl $msglBytes $msglSha
   # Only this exclusive API can create a new key: it refuses OPENED_EXISTING_KEY
   # and never writes an existing key. It is not used until explicit preflight passes.
   Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;
public static class TqExclusiveNativeRegistry {
 [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)]
 static extern int RegCreateKeyExW(IntPtr key,string sub,uint reserved,string cls,uint options,int sam,IntPtr security,out SafeRegistryHandle result,out uint disposition);
 public static RegistryKey CreateNew(string sub) {
  SafeRegistryHandle h; uint disposition;
  int rc=RegCreateKeyExW(new IntPtr(unchecked((int)0x80000002)),sub,0,null,0,0x2011f,IntPtr.Zero,out h,out disposition);
  if(rc!=0){if(h!=null)h.Dispose();throw new Win32Exception(rc);}
  if(disposition!=1){h.Dispose();throw new InvalidOperationException("Existing registry key: refusing write");}
  return RegistryKey.FromHandle(h,RegistryView.Registry64);
 }
}
'@
   $report.reason='exclusive_system_file';Save
   $in=[IO.File]::OpenRead($icdSource)
   try{
    $out=[IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    $ownedTemp=$true;$changed=$true;$report.system_graphics_changes_applied=$true;Save
    try{$in.CopyTo($out)}finally{$out.Dispose()}
   }finally{$in.Dispose()}
   Check-File $temp $icdBytes $icdSha;$copiedComplete=$true
   Need (-not (Exists $target)) 'System mesadrv collision before move'
   [IO.File]::Move($temp,$target);$ownedTemp=$false;$ownedTarget=$true
   Check-File $target $icdBytes $icdSha
   $report.reason='exclusive_registry';Save
   if(-not $parentWasPresent){
     $k=[TqExclusiveNativeRegistry]::CreateNew($parentPath);$ownedParent=$true;$report.registry_changes_applied=$true
     $k.Dispose();Save
   }
   Need (Test-Key $native $parentPath) 'Native registry parent disappeared'
   Need (-not (Test-Key $native $keyPath) -and -not (Test-Key $wow $keyPath)) 'MSOGL collision before exclusive create'
   $k=[TqExclusiveNativeRegistry]::CreateNew($keyPath);$ownedKey=$true;$report.registry_changes_applied=$true;Save
   try{
    foreach($name in $regValues.Keys){$k.SetValue($name,$regValues[$name],$regKinds[$name])}
    $k.Flush();Check-Registry $k $true
   }finally{$k.Dispose()}
   Need (-not (Test-Key $wow $keyPath)) 'WOW64 registry changed unexpectedly'
   Check-File $msgl $msglBytes $msglSha
   Run-Phase B;$bComplete=$true
   Check-File $target $icdBytes $icdSha
   $k=$native.OpenSubKey($keyPath,$false);try{Check-Registry $k $true}finally{if($null -ne $k){$k.Dispose()}}
 }
}catch{
 $testError=$_.Exception.Message
 $report['error']=$testError;Save
}finally{
 Cleanup
 if($haveSnapshot){
  try{
   Check-File $msgl $msglBytes $msglSha
   $after=Snapshot $native $parentPath;$afterWow=Snapshot $wow $parentPath
   $report.restoration=[ordered]@{microsoft_hash_unchanged=$true;native_msogl_absent=(-not (Test-Key $native $keyPath));wow_msogl_absent=(-not (Test-Key $wow $keyPath));mesadrv_absent=(-not (Exists $target));wow_mesadrv_absent=(-not (Exists $wowTarget));temporary_file_absent=(-not (Exists $temp));native_parent_snapshot_equal=($after -ceq $before);wow_parent_snapshot_equal=($afterWow -ceq $beforeWow);native_parent_snapshot_after=(TextHash $after);wow_parent_snapshot_after=(TextHash $afterWow)}
   foreach($d in $privateDeps){Need (-not (Exists (Join-Path $system $d.name))) 'Unexpected private system DLL after cleanup'}
   $report.cleanup_verified=($cleanupErrors.Count -eq 0 -and $report.restoration.native_msogl_absent -and $report.restoration.wow_msogl_absent -and $report.restoration.mesadrv_absent -and $report.restoration.wow_mesadrv_absent -and $report.restoration.temporary_file_absent -and $report.restoration.native_parent_snapshot_equal -and $report.restoration.wow_parent_snapshot_equal)
  }catch{$cleanupErrors.Add('restoration_verification_failed');$report.cleanup_verified=$false}
 }else{
  $report['no_system_changes_before_snapshot']=(-not $changed -and -not $ownedKey -and -not $ownedParent -and -not $ownedTarget -and -not $ownedTemp)
 }
 $report['cleanup_errors']=@($cleanupErrors.ToArray());Save
}
if($report.cleanup_verified -and $aComplete -and $changed){
 try{
  Run-Phase C
  $same=$true
  for($i=0;$i -lt 4;$i++){
   $a=$report.phases.A[$i].result;$c=$report.phases.C[$i].result
   if($a.status -cne $c.status -or $a.stage -cne $c.stage -or $a.renderer -cne $c.renderer -or $a.boot_renderer -cne $c.boot_renderer -or $a.version -cne $c.version -or $a.boot_version -cne $c.boot_version -or $a.loaded_opengl_origin -cne $c.loaded_opengl_origin){$same=$false}
  }
  $report['baseline_after_matches']=$same
  Check-File $msgl $msglBytes $msglSha
  Need ((Snapshot $native $parentPath) -ceq $before -and (Snapshot $wow $parentPath) -ceq $beforeWow -and -not (Test-Key $native $keyPath) -and -not (Test-Key $wow $keyPath) -and -not (Exists $target) -and -not (Exists $temp) -and -not (Exists $wowTarget)) 'State after C differs'
  $report.restoration['after_c_verified']=$true
 }catch{$report['baseline_after_error']=$_.Exception.Message;$report['baseline_after_matches']=$false;$report.cleanup_verified=$false;Stop-Owned}
}
if($null -ne $native){$native.Dispose()};if($null -ne $wow){$wow.Dispose()}
if($testError -or ($haveSnapshot -and -not $report.cleanup_verified)){
 $report.status='ICD_AB_BLOCKED_OR_RESTORATION_UNVERIFIED';Save
 throw ('ICD A/B blocked: '+$report.reason)
}
if($baselineReady){
 $report.status='BASELINE_ALREADY_CORE_NO_ICD_CHANGE';$report.reason='none';Save
}elseif($bComplete -and $report.cleanup_verified -and $report.baseline_after_matches){
 $pass=@($report.phases.B|Where-Object {$_.mode -ceq 'gdi_twice' -and $_.result.status -ceq 'core_ready'}).Count
 $report.status=if($pass -eq 2){'ICD_DOUBLE_GDI_PASS_RESTORED_NOT_PRODUCT_VALIDATION'}else{'ICD_DOUBLE_GDI_NOT_PROVEN_RESTORED'}
 $report.reason='none';Save
}else{$report.status='ICD_AB_INCOMPLETE';Save;throw 'Incomplete A/B/A restoration proof'}
Write-Output ('TRENVOQ_ICD_AB '+$report.status+' candidate_installed=false published=false cleanup_verified='+$report.cleanup_verified)
