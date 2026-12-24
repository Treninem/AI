$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and [Environment]::Is64BitProcess -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-windows2022-native-gl-probe' -and -not $env:GH_TOKEN -and -not $env:UPDATE_KEY_B64) 'Only hosted Windows2022 standalone probe'
Need ([Environment]::OSVersion.Version.Build -eq 20348) 'Actual Server2022 build required'
$path=Join-Path $env:TQ_WGL_SOURCE_ROOT 'build/hosted-1600/windows2022-native-gl'
$work=Join-Path $env:RUNNER_TEMP ('tq-win2022-gl-'+[Guid]::NewGuid().ToString('N'))
Need (-not(Test-Path -LiteralPath $work)) 'Only new runner temp'
[void][IO.Directory]::CreateDirectory($work)
"TW22_PROOF_ROOT=$work" >> $env:GITHUB_ENV
$report=[ordered]@{schema='trenvoq.windows2022.native-wgl-baseline.v1';status='INCOMPLETE';reason='preflight';workflow_commit=$env:GITHUB_SHA;product_candidate='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647';os_build=[Environment]::OSVersion.Version.Build;candidate_installed=$false;actual_gui=$false;system_graphics_changed=$false;registry_changed=$false;mesa_used=$false;no_install=$true;matrix=@()}
function Save{$report|ConvertTo-Json -Depth 14 -Compress|Set-Content -LiteralPath (Join-Path $work 'native-baseline.json') -Encoding utf8NoBOM}
Save
$system=[Environment]::SystemDirectory
$msgl=Join-Path $system 'opengl32.dll'
$keyPath='SOFTWARE\Microsoft\Windows NT\CurrentVersion\OpenGLDrivers\MSOGL'
function Msogl-Absent{
 foreach($view in @([Microsoft.Win32.RegistryView]::Registry64,[Microsoft.Win32.RegistryView]::Registry32)){
  $base=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,$view)
  try{
   $k=$base.OpenSubKey($keyPath,$false)
   if($null -ne $k){$k.Dispose();return $false}
  }finally{$base.Dispose()}
 }
 return $true
}
$active=[Collections.Generic.List[Diagnostics.Process]]::new()
$preflight=$false
try{
 Need ($system -ieq (Join-Path $env:windir 'System32')) 'Native System32 required'
 Need ((Msogl-Absent) -and -not(Test-Path -LiteralPath (Join-Path $system 'mesadrv.dll')) -and -not(Test-Path -LiteralPath (Join-Path $env:windir 'SysWOW64\mesadrv.dll'))) 'Existing Mesa fallback: refuse native baseline'
 Need (Test-Path -LiteralPath $msgl -PathType Leaf) 'Microsoft opengl32 missing'
 $item=Get-Item -LiteralPath $msgl
 Need (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'Microsoft opengl32 reparse path refused'
 $sha=Hash $msgl;$size=$item.Length
 $sig=Get-AuthenticodeSignature -LiteralPath $msgl
 Need ($sig.Status -eq [System.Management.Automation.SignatureStatus]::Valid -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match 'Microsoft') 'Microsoft host signature unverified'
 $report['microsoft_opengl32_sha256']=$sha;$report['microsoft_opengl32_bytes']=$size
 try{$report['video_adapters']=@(Get-CimInstance Win32_VideoController -ErrorAction Stop|Select-Object Name,AdapterCompatibility,DriverVersion,Status)}catch{$report['video_adapters_unavailable']=$true}
 $preflight=$true;$report.reason='msvc_build';Save
 $vswhere=Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft Visual Studio\Installer\vswhere.exe'
 Need (Test-Path -LiteralPath $vswhere -PathType Leaf) 'No preinstalled MSVC'
 $vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
 Need ($LASTEXITCODE -eq 0 -and $vs) 'MSVC path unavailable'
 Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
 Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
 $cl=(Get-Command cl.exe -ErrorAction Stop).Source;$dumpbin=(Get-Command dumpbin.exe -ErrorAction Stop).Source
 $source=Join-Path $path 'probe.cpp'
 Need ((Hash $source) -ceq '2fa56cf5bff1dca92572c1b66e6ee996e98f0cb4a4076f477254690b4e99f677') 'Exact previously validated GDI probe source'
 $exe=Join-Path $work 'probe.exe';$obj=Join-Path $work 'probe.obj'
 & $cl /nologo /EHsc /O2 /W4 /wd4191 /MT "/Fe:$exe" "/Fo:$obj" $source /link user32.lib gdi32.lib
 Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) 'Probe build failed'
 $dep=@(& $dumpbin /nologo /dependents $exe)
 Need ($LASTEXITCODE -eq 0 -and ($dep -join [Environment]::NewLine) -match '(?im)^\s*GDI32\.dll\s*$' -and ($dep -join [Environment]::NewLine) -notmatch '(?im)^\s*(opengl32|mesadrv|libgallium_wgl)\.dll\s*$') 'Probe must not statically import GL'
 Need (@(Get-ChildItem -LiteralPath $work -Filter '*.dll').Count -eq 0) 'No app-local DLL allowed'
 Need (-not $env:MESA_GL_VERSION_OVERRIDE -and -not $env:MESA_GLSL_VERSION_OVERRIDE -and -not $env:GALLIUM_DRIVER -and -not $env:LIBGL_ALWAYS_SOFTWARE) 'Unexpected Mesa environment override'
 $report['exe_sha256']=(Hash $exe)
 foreach($mode in @('gdi_once','gdi_twice')){
  foreach($bits in @(24,32)){
   $report.reason=$mode+'_'+$bits;Save
   $out=Join-Path $work ($report.reason+'.stdout.json');$err=Join-Path $work ($report.reason+'.stderr.txt')
   $p=Start-Process -FilePath $exe -ArgumentList @($mode,[string]$bits) -WorkingDirectory $work -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
   $active.Add($p)
   Need ($p.WaitForExit(30000)) 'Owned baseline probe timeout'
   Need ($p.ExitCode -eq 0 -and (Get-Item -LiteralPath $out).Length -le 16384) 'Owned baseline probe failed to report'
   $v=Get-Content -Raw -LiteralPath $out|ConvertFrom-Json
   $alpha=if($bits -eq 24){0}else{8}
   Need ($v.schema -ceq 'trenvoq.wgl-icd-ab.probe.v1' -and $v.mode -ceq $mode -and $v.requested_color_bits -eq $bits -and $v.requested_alpha_bits -eq $alpha -and $v.requested_depth_bits -eq 24 -and $v.forward_compatible_requested -eq $true -and $v.status -cin @('core_ready','blocked')) 'Probe output identity'
   Need ($v.loaded_opengl_origin -cin @('absent','system32') -and $v.preloaded_opengl_origin -ceq 'absent' -and $v.gallium_origin -ceq 'absent' -and $v.mesadrv_origin -ceq 'absent') 'Unexpected GL module origin'
   Need ($v.module_snapshots.Count -gt 0 -and $v.module_snapshots.Count -le 20 -and $v.pixel_results.Count -le 2) 'Probe output shape'
   foreach($s in $v.module_snapshots){Need ($s.opengl32 -cin @('absent','system32') -and $s.libgallium_wgl -ceq 'absent' -and $s.mesadrv -ceq 'absent') 'Unexpected mapped GL module'}
   $ds=@($v.dependency_origins.PSObject.Properties)
   Need ($ds.Count -eq 14 -and @($ds|Where-Object {$_.Value -cne 'absent'}).Count -eq 0) 'Unexpected Mesa closure'
   if($v.status -ceq 'core_ready'){
    Need ($v.stage -ceq 'none' -and $v.loaded_opengl_origin -ceq 'system32' -and $v.core_current -eq $true -and ($v.major -gt 3 -or ($v.major -eq 3 -and $v.minor -ge 3)) -and ($v.profile_mask -band 1) -and ($v.context_flags -band 1)) 'Reported native core refused'
   }else{Need ($v.stage -cne 'none') 'Blocked stage missing'}
   $report.matrix+=@([ordered]@{mode=$mode;requested_color_bits=$bits;owned_pid=$p.Id;result=$v});Save
   Write-Output ('WIN2022_WGL '+$mode+' color='+$bits+' status='+$v.status+' stage='+$v.stage+' renderer='+$v.renderer+' boot='+$v.boot_renderer+' version='+$v.version)
  }
 }
 Need ($report.matrix.Count -eq 4) 'Expected four independent probes'
 $num=@($report.matrix|Where-Object {$_.mode -ceq 'gdi_twice' -and $_.result.status -ceq 'core_ready'}).Count
 $report.status=if($num -eq 2){'NATIVE_DOUBLE_GDI_CORE_READY_NOT_PRODUCT'}else{'NATIVE_DOUBLE_GDI_CORE_NOT_AVAILABLE'}
 $report.reason='none';Save
}catch{
 $report['error']=$_.Exception.Message;Save;throw
}finally{
 foreach($p in $active){if(-not $p.HasExited){try{$p.Kill();$null=$p.WaitForExit(5000)}catch{}}}
 if($preflight){
  $report['native_state_unchanged']=((Hash $msgl) -ceq $sha -and (Get-Item -LiteralPath $msgl).Length -eq $size -and (Msogl-Absent) -and -not(Test-Path -LiteralPath (Join-Path $system 'mesadrv.dll')) -and -not(Test-Path -LiteralPath (Join-Path $env:windir 'SysWOW64\mesadrv.dll')))
 }
 Save
}
Need ($report.native_state_unchanged -eq $true) 'Native baseline state not verified'
Write-Output ('TRENVOQ_WINDOWS2022_NATIVE_WGL '+$report.status+' candidate_installed=false system_unchanged=true')
