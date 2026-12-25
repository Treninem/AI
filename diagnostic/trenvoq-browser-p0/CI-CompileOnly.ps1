# Disposable standard github-hosted Windows runner only. Never starts the produced executable.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$false
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-browser-p0-compile-only-20261225' -or $env:GITHUB_EVENT_NAME -cne 'push') { throw 'Unexpected environment; no build/download.' }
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
$work=Join-Path $runnerTemp ('trenvoq-browser-p0-'+[guid]::NewGuid().ToString('N'))
if ($work -notmatch '^[A-Za-z]:[\\A-Za-z0-9 _.-]+$' -or (Test-Path -LiteralPath $work)) {throw 'Unsafe or existing temp'}
if ((Get-PSDrive -Name $runnerTemp.Substring(0,1)).Free -lt 256MB) {throw 'Insufficient temp capacity'}
New-Item -ItemType Directory -Path $work | Out-Null
try {
  $vswhere=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
  Assert-MicrosoftSignature $vswhere
  $vsRoots=@(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
  if ($LASTEXITCODE -ne 0 -or $vsRoots.Count -ne 1) {throw 'MSVC locator unavailable'}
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
    if ($parts.Count -eq 2 -and $allowed -contains $parts[0]) { $found[$parts[0]]=$parts[1] }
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
  Write-Output "P0_TOOLCHAIN signature=Valid version=$($found.VCToolsVersion) WindowsSDK=$($found.WindowsSDKVersion) cl_SHA256=$clHash link_SHA256=$linkHash image=$env:ImageVersion"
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
  Write-Output "P0_SDK_PASS size=$size SHA512=$sha selected_entries=3"
  # Fresh output paths; source/header hashes verified in outer preflight, then source copied here.
  foreach ($name in @('browser_p0.cpp','fixture_data.hpp')) {Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $work $name)}
  $source=Join-Path $work 'browser_p0.cpp';$obj=Join-Path $work 'browser_p0.obj';$exe=Join-Path $work 'browser_p0.exe'
  $argsCl=@('/nologo','/std:c++17','/EHsc','/MT','/W4','/WX','/utf-8','/DUNICODE','/D_UNICODE','/D_WIN32_WINNT=0x0A00','/DWINVER=0x0A00','/external:W0',('/external:I'+$sdk),'/c',('/Fo'+$obj),$source)
  $compileLog=Join-Path $work 'compile.log'
  & $cl @argsCl *> $compileLog
  $exit=$LASTEXITCODE
  Get-Content -LiteralPath $compileLog -TotalCount 200 | Write-Output
  if ($exit -ne 0 -or !(Test-Path -LiteralPath $obj -PathType Leaf)) {throw "Native /W4 /WX compile failed exit=$exit"}
  $loader=Join-Path $sdk 'WebView2LoaderStatic.lib'
  $argsLink=@('/NOLOGO','/MACHINE:X64','/SUBSYSTEM:WINDOWS','/WX','/DYNAMICBASE','/NXCOMPAT','/INCREMENTAL:NO',('/OUT:'+$exe),$obj,$loader,'user32.lib','gdi32.lib','ole32.lib','oleaut32.lib','shell32.lib','shlwapi.lib','iphlpapi.lib','advapi32.lib','version.lib','delayimp.lib')
  $linkLog=Join-Path $work 'link.log'
  & $link @argsLink *> $linkLog
  $exit=$LASTEXITCODE
  Get-Content -LiteralPath $linkLog -TotalCount 200 | Write-Output
  if ($exit -ne 0 -or !(Test-Path -LiteralPath $exe -PathType Leaf)) {throw "Native /WX link failed exit=$exit"}
  Write-Output "P0_COMPILE_LINK_PASS sourceSHA256=$((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash) objectSHA256=$((Get-FileHash -LiteralPath $obj -Algorithm SHA256).Hash) executableSHA256=$((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash) native_runtime_launched=false"
} finally {
  # Only this newly created isolated temp directory; no artifacts or executable retained.
  if (Test-Path -LiteralPath $work -PathType Container) {Remove-Item -LiteralPath $work -Recurse -Force}
}
