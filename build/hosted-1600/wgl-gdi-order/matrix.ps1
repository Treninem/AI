$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and [Environment]::Is64BitProcess -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-wgl-gdi-order-probe' -and -not $env:GH_TOKEN -and -not $env:UPDATE_KEY_B64) 'Only hosted isolated probe'
$path=Join-Path $env:TQ_MESA_SOURCE_ROOT 'build/hosted-1600/wgl-gdi-order'
$proof=$env:TQ_MESA_PROOF
Need ($proof -and (Test-Path -LiteralPath $proof -PathType Container)) 'Missing R5 work proof dir'
$work=Split-Path -Parent $proof
Need ((Split-Path -Parent $work) -ieq $env:RUNNER_TEMP -and (Split-Path -Leaf $proof) -ceq 'proof' -and (Split-Path -Leaf $work) -match '^tq-mesa-[0-9a-f]{32}$') 'Only owned runner directory'
$report=[ordered]@{schema='trenvoq.windows.wgl-order.matrix.v1';status='MATRIX_NOT_COMPLETED';reason='preflight';workflow_commit=$env:GITHUB_SHA;product_candidate='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647';godot_ref='4.7.1-stable';godot_gl_manager_blob='3323be114336743a75bccce16bee8353a8bd1947';godot_display_server_blob='f416e502bfb316a814ae4a1a299a045a12834652';startup_window_style='WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN|WS_CLIPSIBLINGS';startup_window_ex_style='WS_EX_WINDOWEDGE|WS_EX_APPWINDOW|WS_EX_ACCEPTFILES';hidden_window=$true;candidate_installed=$false;actual_gui=$false;registry_changed=$false;system_graphics_changed=$false;injection=$false;mesa_exact=$false;matrix=@()}
function Save{$report|ConvertTo-Json -Depth 12 -Compress|Set-Content -LiteralPath (Join-Path $proof 'matrix.json') -Encoding utf8NoBOM}
Save
try{
 Need ((Hash (Join-Path $path 'r5-pins.json')) -ceq '09667e04cae5ab0c03e008cd852538a8d7255c31d366838ce11da9f9792a5ef0') 'Exact R5 pin bytes required'
 $old=Get-Content -Raw -LiteralPath (Join-Path $path 'r5-pins.json')|ConvertFrom-Json
 $cur=Get-Content -Raw -LiteralPath (Join-Path $proof 'result.json')|ConvertFrom-Json
 Need ($old.status -ceq 'WGL_SOFTWARE_CORE_PROBE_PASS' -and $cur.status -ceq $old.status -and $cur.package -ceq $old.package -and $cur.package_version -ceq $old.package_version -and $cur.archive_sha256 -ceq $old.archive_sha256 -and $cur.package_signature_verified -eq $true -and $cur.probe.local_mesa_modules -eq $true -and $cur.probe.renderer -ceq $old.probe.renderer -and $cur.probe.version -ceq $old.probe.version) 'Fresh signed R5 control mismatch'
 Need ($old.dlls.Count -eq 16 -and $cur.dlls.Count -eq 16) 'Exact R5 closure cardinality'
 foreach($d in $old.dlls){
   $m=@($cur.dlls|Where-Object {$_.name -ceq $d.name})
   Need ($m.Count -eq 1 -and $m[0].owner -ceq $d.owner -and $m[0].sha256 -ceq $d.sha256 -and $m[0].bytes -eq $d.bytes) ('Fresh receipt mismatch '+$d.name)
   $p=Join-Path $work $d.name
   Need (Test-Path -LiteralPath $p -PathType Leaf) ('Missing DLL '+$d.name)
   $i=Get-Item -LiteralPath $p
   Need (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and $i.Length -eq $d.bytes -and (Hash $p) -ceq $d.sha256) ('DLL pin mismatch '+$d.name)
 }
 $report.mesa_exact=$true;$report.reason='msvc_build';Save
 $vswhere=Join-Path ([Environment]::GetEnvironmentVariable('ProgramFiles(x86)')) 'Microsoft Visual Studio\Installer\vswhere.exe'
 Need (Test-Path -LiteralPath $vswhere -PathType Leaf) 'No MSVC'
 $vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
 Need ($LASTEXITCODE -eq 0 -and $vs) 'MSVC path unavailable'
 Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
 Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
 $cl=(Get-Command cl.exe -ErrorAction Stop).Source
 $dumpbin=(Get-Command dumpbin.exe -ErrorAction Stop).Source
 $source=Join-Path $path 'order.cpp'
 Need ((Hash $source) -ceq '1f35a7babf08a7e0542ced24ce51c1c61e7f461b19993cf5fd7df075f0a17e7a') 'Matrix source hash'
 $exe=Join-Path $work 'order.exe';$obj=Join-Path $work 'order.obj'
 Need (-not (Test-Path -LiteralPath $exe) -and -not (Test-Path -LiteralPath $obj)) 'Probe output already exists'
 & $cl /nologo /EHsc /O2 /W4 /wd4191 /MT "/Fe:$exe" "/Fo:$obj" $source /link user32.lib gdi32.lib
 Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) 'Matrix build failed'
 $dep=@(& $dumpbin /nologo /dependents $exe)
 Need ($LASTEXITCODE -eq 0 -and ($dep -join [Environment]::NewLine) -match '(?im)^\s*GDI32\.dll\s*$' -and ($dep -join [Environment]::NewLine) -notmatch '(?im)^\s*opengl32\.dll\s*$') 'Matrix must not statically import opengl32'
 $report['exe_sha256']=(Hash $exe)
 Need (-not $env:MESA_GL_VERSION_OVERRIDE -and -not $env:MESA_GLSL_VERSION_OVERRIDE) 'Unexpected GL version override'
 $env:GALLIUM_DRIVER='llvmpipe';$env:LIBGL_ALWAYS_SOFTWARE='true'
 $origins=@('absent','app_local','system32','other','unresolved')
 $incomplete=$false
 foreach($mode in @('mesa_once','mesa_twice','gdi_once','gdi_twice','gdi_preload_once','gdi_preload_twice')){
  foreach($bits in @(24,32)){
   $report.reason=$mode+'_'+$bits;Save
   $out=Join-Path $work ($report.reason+'.stdout.json')
   $err=Join-Path $work ($report.reason+'.stderr.txt')
   $proc=Start-Process -FilePath $exe -ArgumentList @($mode,[string]$bits) -WorkingDirectory $work -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
   $row=[ordered]@{mode=$mode;requested_color_bits=$bits;owned_pid=$proc.Id;exit_code=$null;result=$null;observation='pending'}
   if(-not $proc.WaitForExit(30000)){
     try{$proc.Kill();$null=$proc.WaitForExit(5000)}catch{}
     $row.observation='process_timeout';$incomplete=$true
   }else{
     $row.exit_code=$proc.ExitCode
     if($proc.ExitCode -ne 0){
       $row.observation='process_exit_nonzero';$incomplete=$true
     }else{
       try{
         Need ((Get-Item -LiteralPath $out).Length -le 16384) 'Matrix stdout bound'
         $v=Get-Content -Raw -LiteralPath $out|ConvertFrom-Json
         $alpha=if($bits -eq 24){0}else{8}
         Need ($v.schema -ceq 'trenvoq.wgl-order.probe.v1' -and $v.mode -ceq $mode -and $v.requested_color_bits -eq $bits -and $v.requested_alpha_bits -eq $alpha -and $v.requested_depth_bits -eq 24 -and $v.forward_compatible_requested -eq $true -and $v.status -cin @('core_ready','blocked')) 'Matrix output identity'
         Need ($v.loaded_opengl_origin -cin $origins -and $v.preloaded_opengl_origin -cin $origins -and $v.gallium_origin -cin $origins -and $v.module_snapshots.Count -gt 0 -and $v.module_snapshots.Count -le 20 -and $v.pixel_results.Count -le 2) 'Matrix output shape'
         foreach($s in $v.module_snapshots){Need ($s.opengl32 -cin $origins -and $s.libgallium_wgl -cin $origins) 'Matrix module origin'}
         if($v.status -ceq 'core_ready'){
           Need ($v.stage -ceq 'none' -and $v.core_current -eq $true -and ($v.major -gt 3 -or ($v.major -eq 3 -and $v.minor -ge 3)) -and ($v.profile_mask -band 1) -and ($v.context_flags -band 1)) 'Reported core context refused'
         }else{Need ($v.stage -cne 'none') 'Blocked stage missing'}
         $row.result=$v;$row.observation='reported'
       }catch{$row.observation='invalid_report';$incomplete=$true;Write-Output ('Invalid owned probe result '+$report.reason+': '+$_.Exception.Message)}
     }
   }
   $report.matrix+=@($row);Save
   Write-Output ('WGL_ORDER_RESULT '+$mode+' color='+$bits+' observation='+$row.observation+' context='+$row.result.status+' stage='+$row.result.stage+' opengl='+$row.result.loaded_opengl_origin+' gallium='+$row.result.gallium_origin)
  }
 }
 Need ($report.matrix.Count -eq 12) 'Expected twelve distinct separate process probes'
 if($incomplete){$report.status='MATRIX_INCOMPLETE';$report.reason='unreported_process';Save;throw 'One or more owned probes did not report'}
 $report.status='MATRIX_OBSERVED_NOT_PRODUCT_VALIDATION';$report.reason='none';Save
 Write-Output 'TRENVOQ_WGL_ORDER_MATRIX_OBSERVED roles=12 product_not_launched=true graphics_registry_untouched=true'
}catch{Save;throw}
