# Source-only compile/link DLL, never load or run. Exact diagnostic raw-blob stage.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or $env:GITHUB_EVENT_NAME -cne 'push' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-browser-p3-compile-only-r2-20261225') { throw 'Unexpected environment; no build.' }
function Assert-PlainPath([string]$Path) {
  $item=Get-Item -LiteralPath $Path -Force
  if ($item -is [IO.FileInfo]) { if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Reparse file'}; $item=$item.Directory }
  while ($null -ne $item) {
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Reparse ancestor'}
    $item=$item.Parent
  }
}
function Assert-MicrosoftSignature([string]$Path) {
  Assert-PlainPath $Path
  $sig=Get-AuthenticodeSignature -LiteralPath $Path
  if ($sig.Status -ne 'Valid' -or $null -eq $sig.SignerCertificate -or $sig.SignerCertificate.Subject -notmatch '(?i)(?:^|,\s*)(?:CN|O)=Microsoft Corporation(?:,|$)') {throw 'MSVC locator/compiler signature not verified'}
}
$runnerTemp=[IO.Path]::GetFullPath($env:RUNNER_TEMP)
Assert-PlainPath $runnerTemp
$work=Join-Path $runnerTemp ('trenvoq-browser-p3-build-'+[guid]::NewGuid().ToString('N'))
if ($work -notmatch '^[A-Za-z]:[\\A-Za-z0-9 _.-]+$' -or (Test-Path -LiteralPath $work)) {throw 'Unsafe or existing temp'}
$drives=@(Get-PSDrive -Name $runnerTemp.Substring(0,1) -PSProvider FileSystem -ErrorAction Stop)
if ($drives.Count -ne 1 -or $null -eq $drives[0].Free -or $drives[0].Free -lt 256MB) {throw 'Insufficient temp capacity or ambiguous drive'}
New-Item -ItemType Directory -Path $work | Out-Null
try {
  $vswhere=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
  Assert-MicrosoftSignature $vswhere
  $vsRoots=@(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
  if ($LASTEXITCODE -ne 0 -or $vsRoots.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$vsRoots[0])) {throw 'MSVC locator unavailable'}
  $vsRoot=[IO.Path]::GetFullPath($vsRoots[0].Trim())
  if ($vsRoot -notmatch '^[A-Za-z]:[\\A-Za-z0-9 _.-]+$') {throw 'Unsafe MSVC path'}
  $vsCmd=Join-Path $vsRoot 'Common7/Tools/VsDevCmd.bat'
  Assert-PlainPath $vsCmd
  $batch=Join-Path $work 'get-build-env.cmd'
  @('@echo off',('call "'+$vsCmd+'" -no_logo -arch=x64 -host_arch=x64 -vcvars_ver=14.44.35207 >nul'),'if errorlevel 1 exit /b 2','set') | Set-Content -LiteralPath $batch -Encoding ascii
  $cmd=Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
  $envLines=@(& $cmd /d /q /c $batch)
  if ($LASTEXITCODE -ne 0) {throw 'VS developer environment failed'}
  $allowed=@('PATH','INCLUDE','LIB','LIBPATH','VCToolsInstallDir','VCToolsVersion','WindowsSDKVersion','WindowsSdkDir','VSCMD_ARG_HOST_ARCH','VSCMD_ARG_TGT_ARCH')
  $found=@{}
  foreach ($line in $envLines) {
    $parts=$line -split '=',2
    if ($parts.Count -eq 2 -and $allowed -contains $parts[0]) {
      if ($found.ContainsKey($parts[0])) {throw "Duplicate VS variable: $($parts[0])"}
      $found[$parts[0]]=$parts[1]
    }
  }
  foreach ($key in $allowed) { if (!$found.ContainsKey($key) -or [string]::IsNullOrWhiteSpace($found[$key])) {throw "Missing VS variable: $key"}; Set-Item -LiteralPath ('Env:'+$key) -Value $found[$key] }
  if ($found.VCToolsVersion.Trim() -cne '14.44.35207' -or $found.VSCMD_ARG_HOST_ARCH -cne 'x64' -or $found.VSCMD_ARG_TGT_ARCH -cne 'x64') {throw 'Wrong exact MSVC version or architecture'}
  if ($found.WindowsSDKVersion -notmatch '^10\.0\.[0-9]+\.0\\?$') {throw 'Unrecognised Windows SDK version'}
  $expectedVc=Join-Path $vsRoot 'VC/Tools/MSVC/14.44.35207'
  if ([IO.Path]::GetFullPath($found.VCToolsInstallDir).TrimEnd('\') -ine [IO.Path]::GetFullPath($expectedVc).TrimEnd('\')) {throw 'Unexpected MSVC installation directory'}
  $cl=Join-Path $expectedVc 'bin/Hostx64/x64/cl.exe';$link=Join-Path $expectedVc 'bin/Hostx64/x64/link.exe'
  Assert-MicrosoftSignature $cl; Assert-MicrosoftSignature $link
  $clHash=(Get-FileHash -LiteralPath $cl -Algorithm SHA256).Hash
  $linkHash=(Get-FileHash -LiteralPath $link -Algorithm SHA256).Hash
  # These hashes are measured on this official runner, not independently known before this run.
  Write-Output "P3_TOOLCHAIN signature=Valid version=$($found.VCToolsVersion) WindowsSDK=$($found.WindowsSDKVersion) cl_SHA256=$clHash link_SHA256=$linkHash image=$env:ImageVersion"
  # Pinned source and genuine generated Godot interface, copy literal paths only.
  $pins=[ordered]@{
    'bridge.cpp'='444ade5cc6a2cda6239582cd4d84e590e3e2b0e7a8d6ae50b0768c713f96e777'
    'embedded_host.cpp'='3dccee31aae17e81a0ed4454dcd50fa0e1d0f7a376c721f3b5fca170748ca744'
    'embedded_host.hpp'='cca234655e2c0bc7b4b9132b80b79395760383dc1c3a2cb82a49d0cb182c73e3'
    'fixture_data.hpp'='91250a176c0e4237493e962a52171b01823a8c4592c25a9dad873c6ae3afa09e'
    'sdk-dump/gdextension_interface.h'='640b48188708ba0016f8d7ace9e0e1d3279a41fa1226c59ff3193b15538bd254'
  }
  foreach($name in $pins.Keys){
    $path=Join-Path $PSScriptRoot $name
    Assert-PlainPath $path
    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $pins[$name]) {throw "Source pin mismatch $name"}
    $dest=Join-Path $work ([IO.Path]::GetFileName($name))
    Copy-Item -LiteralPath $path -Destination $dest
    if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ine $pins[$name]) {throw "Copied source pin mismatch $name"}
  }
  # Exactly one explicit package request, direct pinned host, no redirects, no NuGet restore.
  $url='https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.4402.50/microsoft.web.webview2.1.0.4402.50.nupkg'
  $sha='e36e2b9865345be9bbe06dc733ab3e32f3c365af2119d22c53ceef4605439332a0ebbab91e9dadeeabb37445d6aa1d4a9287d41e4720c078f6759b6cd5f0d1d1'
  $size=9837338
  $pkg=Join-Path $work 'sdk.nupkg'
  $handler=[Net.Http.HttpClientHandler]::new()
  $handler.AllowAutoRedirect=$false
  $handler.UseCookies=$false
  $handler.UseDefaultCredentials=$false
  $http=[Net.Http.HttpClient]::new($handler)
  $http.Timeout=[TimeSpan]::FromSeconds(60)
  $cts=[Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds(90))
  try {
    $r=$http.GetAsync($url,[Net.Http.HttpCompletionOption]::ResponseHeadersRead,$cts.Token).GetAwaiter().GetResult()
    try {
      if ([int]$r.StatusCode -ne 200 -or $r.RequestMessage.RequestUri.AbsoluteUri -cne $url -or $r.Content.Headers.ContentLength -ne $size -or $r.Content.Headers.ContentEncoding.Count -ne 0) {throw 'Unexpected SDK response'}
      $inStream=$r.Content.ReadAsStreamAsync($cts.Token).GetAwaiter().GetResult()
      try {
        $outStream=[IO.File]::Open($pkg,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {
          $buf=[byte[]]::new(65536);$total=0
          do {
            $count=$inStream.ReadAsync($buf,0,$buf.Length,$cts.Token).GetAwaiter().GetResult()
            $total+=$count
            if ($total -gt $size) {throw 'SDK download overflow'}
            $outStream.Write($buf,0,$count)
          } while ($count -gt 0)
          if ($total -ne $size) {throw 'SDK transfer truncated'}
        } finally {$outStream.Dispose()}
      } finally {$inStream.Dispose()}
    } finally {$r.Dispose()}
  } finally {$cts.Dispose();$http.Dispose();$handler.Dispose()}
  if ((Get-Item -LiteralPath $pkg).Length -ne $size -or (Get-FileHash -LiteralPath $pkg -Algorithm SHA512).Hash -ine $sha) {throw 'SDK byte pin mismatch'}
  # Never Expand-Archive or run files from the package. Preflight every central-directory name
  # then copy only three literal members to fixed fresh local target names with explicit bounds.
  $wanted=[ordered]@{
    'build/native/include/WebView2.h'=2951377
    'build/native/include/WebView2EnvironmentOptions.h'=19500
    'build/native/x64/WebView2LoaderStatic.lib'=11473394
  }
  $sdk=Join-Path $work 'sdk';New-Item -ItemType Directory -Path $sdk | Out-Null
  $zip=[IO.Compression.ZipFile]::OpenRead($pkg)
  try {
    if ($zip.Entries.Count -lt 3 -or $zip.Entries.Count -gt 512) {throw 'ZIP entry count refused'}
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $chosen=@{}
    foreach ($entry in $zip.Entries) {
      $name=$entry.FullName
      if ([string]::IsNullOrWhiteSpace($name) -or $name.Length -gt 240 -or $name -match '[\\:\x00-\x1f\x7f]' -or $name.StartsWith('/') -or $name -match '^[A-Za-z]:') {throw 'Unsafe ZIP member'}
      $normal=$name.TrimEnd('/')
      if (!$seen.Add($normal)) {throw 'Duplicate/case-colliding ZIP member'}
      foreach ($segment in $normal.Split('/')) {
        if (!$segment -or $segment -in @('.','..') -or $segment -match '[ .]$|[<>"|?*]|^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {throw 'Unsafe ZIP path segment'}
      }
      $type=($entry.ExternalAttributes -shr 16) -band 0xf000
      if ($type -notin @(0,0x8000,0x4000) -or ($entry.ExternalAttributes -band 0x400)) {throw 'ZIP link/reparse/special entry rejected'}
      if ($wanted.Keys -ccontains $name) {
        if ($entry.Length -ne $wanted[$name] -or $entry.CompressedLength -le 0 -or $type -eq 0x4000) {throw 'Selected member size/type mismatch'}
        $chosen[$name]=$entry
      }
    }
    if ($chosen.Count -ne $wanted.Count) {throw 'Missing exact selected member'}
    foreach ($name in $wanted.Keys) {
      $entry=$chosen[$name];$target=Join-Path $sdk ([IO.Path]::GetFileName($name))
      $s=$entry.Open()
      try {
        $f=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {
          $buf=[byte[]]::new(65536);$total=0
          do { $count=$s.Read($buf,0,$buf.Length);$total+=$count;if ($total -gt $wanted[$name]) {throw 'ZIP decompression overflow'};$f.Write($buf,0,$count) } while ($count -gt 0)
          if ($total -ne $wanted[$name]) {throw 'ZIP decompression truncated'}
        } finally {$f.Dispose()}
      } finally {$s.Dispose()}
    }
  } finally {$zip.Dispose()}
  Write-Output "P3_SDK_PASS size=$size SHA512=$sha selected_entries=3"
  $objects=@()
  foreach($unit in @('bridge','embedded_host')){
    $source=Join-Path $work ($unit+'.cpp');$obj=Join-Path $work ($unit+'.obj')
    $argsCl=@('/nologo','/std:c++17','/EHsc','/MT','/W4','/WX','/utf-8','/DUNICODE','/D_UNICODE','/D_WIN32_WINNT=0x0A00','/DWINVER=0x0A00','/external:W0',('/external:I'+$sdk),('/I'+$work),'/c',('/Fo'+$obj),$source)
    $log=Join-Path $work ($unit+'.compile.log')
    & $cl @argsCl *> $log
    $exit=$LASTEXITCODE
    Get-Content -LiteralPath $log -TotalCount 200 | Write-Output
    if($exit -ne 0 -or !(Test-Path -LiteralPath $obj -PathType Leaf)){throw "P3 strict compilation failed: $unit exit=$exit"}
    $objects+=@($obj)
  }
  $dll=Join-Path $work 'trenvoq_p3.dll'
  $loader=Join-Path $sdk 'WebView2LoaderStatic.lib'
  $argsLink=@('/NOLOGO','/MACHINE:X64','/DLL','/WX','/DYNAMICBASE','/NXCOMPAT','/INCREMENTAL:NO',('/OUT:'+$dll))+$objects+@($loader,'user32.lib','gdi32.lib','ole32.lib','oleaut32.lib','shell32.lib','shlwapi.lib','iphlpapi.lib','advapi32.lib','version.lib','delayimp.lib')
  $log=Join-Path $work 'link.log'
  & $link @argsLink *> $log
  $exit=$LASTEXITCODE
  Get-Content -LiteralPath $log -TotalCount 200 | Write-Output
  if($exit -ne 0 -or !(Test-Path -LiteralPath $dll -PathType Leaf)){throw "P3 strict link failed $exit"}
  Write-Output "P3_DLL_COMPILE_LINK_PASS SHA256=$((Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash) loaded=false browser_launched=false"
} finally {
  # Only this newly created isolated temp directory; no artifacts or executable retained.
  if (Test-Path -LiteralPath $work -PathType Container) {Remove-Item -LiteralPath $work -Recurse -Force}
}
