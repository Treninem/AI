$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and [Environment]::Is64BitProcess -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-wgl-gdi-order-probe' -and -not $env:GH_TOKEN -and -not $env:UPDATE_KEY_B64) 'Only isolated hosted probe'
$base='C:\msys64'
$bash=Join-Path $base 'usr\bin\bash.exe'
Need (Test-Path -LiteralPath $bash -PathType Leaf) 'Expected preinstalled MSYS2 not found'
$pkg='mingw-w64-ucrt-x86_64-mesa'
$want='26.3.3-1'
$arc=Join-Path $base ('var\cache\pacman\pkg\'+$pkg+'-'+$want+'-any.pkg.tar.zst')
$sha='7499acea27b94137fa23c21b3671a57e2ea9450810a804f80c3046cac27242d5'
$work=Join-Path $env:RUNNER_TEMP ('tq-mesa-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$proof=Join-Path $work 'proof';[void][IO.Directory]::CreateDirectory($proof)
"TQ_MESA_PROOF=$proof" >> $env:GITHUB_ENV
$receipt=[ordered]@{schema='trenvoq.windows.mesa.preflight.v1';status='BLOCKED';reason='not_completed';workflow_commit=$env:GITHUB_SHA;candidate_installed=$false;actual_gui=$false;package=$pkg;package_version=$want;archive_sha256=$sha;package_signature_verified=$false;dlls=@();probe=$null}
function Save{$receipt|ConvertTo-Json -Depth 8 -Compress|Set-Content -LiteralPath (Join-Path $proof 'result.json') -Encoding utf8NoBOM}
Save
try{
 $receipt.reason='package_signature_configuration';Save
 $env:LC_ALL='C'
 # Complete the hosted image's first-start initialization before reading security policy.
 & $bash -lc 'true'
 Need ($LASTEXITCODE -eq 0) 'MSYS2 login initialization failed'
 $old=@(& $bash -lc '/usr/bin/pacman-conf SigLevel')
 Write-Output ('Image signature policy: '+($old -join ' '))
 # Use only an isolated config with official MSYS2 origin and mandatory trusted signatures.
 # Do not edit the installed default config or relax trust.
 $cfgname='trenvoq-mesa-probe-'+[Guid]::NewGuid().ToString('N')+'.conf'
 $cfg=Join-Path $base ('tmp\'+$cfgname)
 Need (Test-Path -LiteralPath (Join-Path $base 'tmp') -PathType Container) 'MSYS2 temporary directory missing'
 $cfgUnix='/tmp/'+$cfgname
 $config=@'
[options]
Architecture = auto
SigLevel = Required
LocalFileSigLevel = Required
RemoteFileSigLevel = Required
[ucrt64]
SigLevel = Required
Server = https://repo.msys2.org/mingw/ucrt64
'@
 [IO.File]::WriteAllText($cfg,($config.Replace([string][char]13,[string]::Empty)),[Text.UTF8Encoding]::new($false))
 $sigLevel=@(& $bash -lc "/usr/bin/pacman-conf --config $cfgUnix SigLevel")
 Need ($LASTEXITCODE -eq 0) 'Explicit global signature read failed'
 $repoSig=@(& $bash -lc "/usr/bin/pacman-conf --config $cfgUnix --repo ucrt64 SigLevel")
 Need ($LASTEXITCODE -eq 0) 'Explicit UCRT64 signature read failed'
 foreach($policy in @(($sigLevel -join ' '),($repoSig -join ' '))){
   Write-Output ('Explicit signature policy: '+$policy)
   Need ($policy -match '(?i)\b(?:Required|PackageRequired)\b' -and $policy -notmatch '(?i)TrustAll|Never|PackageOptional') 'Package signature configuration refused'
 }
 $pac="/usr/bin/pacman --config $cfgUnix"
 # MSYS2 is installed in this disposable runner. No system graphics driver, registry or PATH changes.
 $receipt.reason='package_sync';Save
 & $bash -lc "$pac -Sy --noconfirm"
 Need ($LASTEXITCODE -eq 0) 'MSYS2 package database sync failed'
 $info=@(& $bash -lc "$pac -Si $pkg")
 Need ($LASTEXITCODE -eq 0 -and ($info -join "`n") -match '(?m)^Version\s*:\s*26\.3\.3-1\s*$') 'Exact Mesa package version changed'
 $receipt.reason='package_download';Save
 & $bash -lc "$pac -Sw --noconfirm $pkg"
 Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $arc -PathType Leaf)) 'Exact package download failed'
 Need ((Hash $arc) -ceq $sha) 'Mesa package checksum differs from pinned published value'
 $receipt.reason='package_install';Save
 & $bash -lc "$pac -S --noconfirm --needed $pkg"
 Need ($LASTEXITCODE -eq 0 -and (Hash $arc) -ceq $sha) 'Signed package transaction failed'
 $installed=@(& $bash -lc "$pac -Qi $pkg")
 $installQueryExit=$LASTEXITCODE
 $installed | Where-Object { $_ -match '^(Name|Version|Validated By)[ \t]*:' } | ForEach-Object { Write-Output $_ }
 Need ($installQueryExit -eq 0 -and ($installed -join "`n") -match '(?m)^Version\s*:\s*26\.3\.3-1\s*$' -and ($installed -join "`n") -match '(?m)^Validated By[ \t]*:[ \t]*(?:(?:MD5 Sum|SHA-256 Sum)[ \t]+)*Signature(?:[ \t]+(?:MD5 Sum|SHA-256 Sum))*[ \t]*$') 'Installed package validation refused'
 $receipt.package_signature_verified=$true;Save
 $receipt.reason='native_build_tools';Save
 $vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
 Need (Test-Path -LiteralPath $vswhere -PathType Leaf) 'No MSVC'
 $vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
 Need ($LASTEXITCODE -eq 0 -and $vs) 'MSVC path unavailable'
 Import-Module (Join-Path $vs 'Common7\Tools\Microsoft.VisualStudio.DevShell.dll')
 Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
 $cl=(Get-Command cl.exe -ErrorAction Stop).Source
 $dumpbin=(Get-Command dumpbin.exe -ErrorAction Stop).Source
 $source=Join-Path $env:TQ_MESA_SOURCE_ROOT 'build/hosted-1600/wgl-gdi-order/probe.cpp'
 Need ((Hash $source) -ceq '29843b68ad009a9c72074ca4b510fcebcb1311e7d954aa957189470513e027e1') 'Probe source hash'
 $exe=Join-Path $work 'probe.exe';$obj=Join-Path $work 'probe.obj'
 & $cl /nologo /EHsc /O2 /W4 /wd4191 /MT "/Fe:$exe" "/Fo:$obj" $source /link user32.lib gdi32.lib
 Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) 'Probe build failed'
 $receipt.reason='verified_dependency_closure';Save
 $bin=Join-Path $base 'ucrt64\bin';$system=[Environment]::SystemDirectory
 $queue=[Collections.Generic.Queue[string]]::new()
 $queue.Enqueue('opengl32.dll');$queue.Enqueue('libgallium_wgl.dll')
 $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 $verified=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
 $inventory=[Collections.Generic.List[object]]::new()
 while($queue.Count){
   $name=$queue.Dequeue()
   Need ($name -match '^[A-Za-z0-9._+\-]+\.dll$') 'Dependency name refused'
   if(-not $seen.Add($name)){continue}
   Need ($seen.Count -le 96) 'Dependency bound exceeded'
   $file=Join-Path $bin $name
   Need (Test-Path -LiteralPath $file -PathType Leaf) ('Missing dependency '+$name)
   Need (-not ((Get-Item -LiteralPath $file).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Reparse-point dependency refused'
   $owner=@(& $bash -lc "$pac -Qoq '/ucrt64/bin/$name'")
   Need ($LASTEXITCODE -eq 0 -and $owner.Count -eq 1 -and $owner[0] -match '^mingw-w64-ucrt-x86_64-[a-zA-Z0-9_.+\-]+$') ('Unowned dependency '+$name)
   $opkg=$owner[0].Trim()
   if($verified.Add($opkg)){
     $pi=@(& $bash -lc "$pac -Qi '$opkg'")
     $piExit=$LASTEXITCODE
     $pi | Where-Object { $_ -match '^(Name|Version|Validated By)[ \t]*:' } | ForEach-Object { Write-Output $_ }
     Need ($piExit -eq 0 -and ($pi -join "`n") -match '(?m)^Validated By[ \t]*:[ \t]*(?:(?:MD5 Sum|SHA-256 Sum)[ \t]+)*Signature(?:[ \t]+(?:MD5 Sum|SHA-256 Sum))*[ \t]*$') ('Unsigned installed package '+$opkg)
     $ck=@(& $bash -lc "$pac -Qkk '$opkg'")
     Need ($LASTEXITCODE -eq 0 -and ($ck -join "`n") -match '0 altered files') ('Package integrity check failed '+$opkg)
   }
   $dst=Join-Path $work $name
   Copy-Item -LiteralPath $file -Destination $dst
   Need ((Hash $file) -ceq (Hash $dst)) 'DLL bytes changed'
   $inventory.Add([ordered]@{name=$name;owner=$opkg;sha256=(Hash $dst);bytes=(Get-Item -LiteralPath $dst).Length})
   $dep=@(& $dumpbin /nologo /dependents $dst);Need ($LASTEXITCODE -eq 0) ('PE dependency scan failed '+$name)
   foreach($line in $dep){
     if($line -match '^\s*([A-Za-z0-9._+\-]+\.dll)\s*$'){
       $d=$Matches[1]
       if($d -match '^(api-ms-win-|ext-ms-win-)'){continue}
       if($d -ieq 'opengl32.dll' -or $d -ieq 'libgallium_wgl.dll'){$queue.Enqueue($d);continue}
       if(Test-Path -LiteralPath (Join-Path $system $d) -PathType Leaf){continue}
       Need (Test-Path -LiteralPath (Join-Path $bin $d) -PathType Leaf) ('Unresolved private DLL '+$d)
       $queue.Enqueue($d)
     }
   }
 }
 $receipt.dlls=@($inventory.ToArray());Save
 $receipt.reason='standalone_wgl_core_33';Save
 $env:GALLIUM_DRIVER='llvmpipe';$env:LIBGL_ALWAYS_SOFTWARE='true'
 # Do not fake the GL version or deploy system DLLs. Only owned probe executable is launched.
 $p=Start-Process -FilePath $exe -WorkingDirectory $work -PassThru -RedirectStandardOutput (Join-Path $work 'stdout.txt') -RedirectStandardError (Join-Path $work 'stderr.txt')
 if(-not $p.WaitForExit(20000)){try{$p.Kill()}catch{};throw 'WGL probe timeout'}
 $raw=Get-Content -Raw -LiteralPath (Join-Path $work 'stdout.txt')
 if($p.ExitCode -ne 0){Write-Output (Get-Content -Raw -LiteralPath (Join-Path $work 'stderr.txt'));throw 'WGL probe blocked'}
 $value=$raw|ConvertFrom-Json
 Need ($value.schema -ceq 'trenvoq.mesa.wgl.probe.v1' -and $value.local_mesa_modules -eq $true -and $value.core_profile -eq $true -and $value.renderer -match 'llvmpipe' -and ($value.major -gt 3 -or ($value.major -eq 3 -and $value.minor -ge 3))) 'Probe output refused'
 $receipt.probe=$value;$receipt.reason='none';$receipt.status='WGL_SOFTWARE_CORE_PROBE_PASS';Save
 Write-Output 'TRENVOQ_MESA_WGL_SOFTWARE_CORE_PROBE_PASS'
}catch{
 Save
 Write-Output ('TRENVOQ_MESA_WGL_BLOCKED '+$receipt.reason)
 throw
}
