# No download, no restore, no execution. Run only on an authorized disposable Windows x64 build host.
[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$PreprovisionedNupkg,
  [Parameter(Mandatory=$true)][string]$OutDirectory,
  [Parameter(Mandatory=$true)][string]$ExpectedClSha256,
  [Parameter(Mandatory=$true)][string]$ExpectedLinkSha256,
  [Parameter(Mandatory=$true)][string]$ExpectedVcToolsVersion,
  [Parameter(Mandatory=$true)][string]$ExpectedWindowsSdkVersion,
  [switch]$LinkExecutable
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($env:OS -ne 'Windows_NT' -or $env:VSCMD_ARG_TGT_ARCH -ne 'x64') { throw 'Require Windows and preprovisioned x64 MSVC developer environment.' }
if ([string]::IsNullOrWhiteSpace($env:VCToolsVersion) -or $env:VCToolsVersion.Trim() -ne $ExpectedVcToolsVersion.Trim()) { throw 'MSVC version pin mismatch.' }
if ([string]::IsNullOrWhiteSpace($env:WindowsSDKVersion) -or $env:WindowsSDKVersion.TrimEnd('\') -ne $ExpectedWindowsSdkVersion.TrimEnd('\')) { throw 'Windows SDK version pin mismatch.' }
if ($ExpectedClSha256 -notmatch '^[0-9a-fA-F]{64}$' -or $ExpectedLinkSha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'Malformed toolchain pin.' }
$cl=(Get-Command cl.exe -CommandType Application -ErrorAction Stop).Source
$link=(Get-Command link.exe -CommandType Application -ErrorAction Stop).Source
if ((Get-FileHash -LiteralPath $cl -Algorithm SHA256).Hash -ine $ExpectedClSha256) { throw 'cl.exe hash mismatch.' }
if ((Get-FileHash -LiteralPath $link -Algorithm SHA256).Hash -ine $ExpectedLinkSha256) { throw 'link.exe hash mismatch.' }
if (!(Test-Path -LiteralPath $PreprovisionedNupkg -PathType Leaf)) { throw 'Missing SDK package. Do not fetch it automatically.' }
$pin=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'vendor\sdk-pin.json') -Raw | ConvertFrom-Json
$sdk=(Get-Item -LiteralPath $PreprovisionedNupkg)
if ($sdk.FullName -notmatch '^[A-Za-z]:\\' -or ($sdk.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { throw 'SDK package must be a preprovisioned local regular file.' }
if ($sdk.Length -ne $pin.package_size_bytes -or (Get-FileHash -LiteralPath $sdk.FullName -Algorithm SHA512).Hash -ine $pin.package_sha512_hex) { throw 'Exact NuGet source package size/hash mismatch.' }
# Verify all pinned source files before building; manifest contains fixed relative paths.
$sourceRoot=(Get-Item -LiteralPath $PSScriptRoot).FullName.TrimEnd('\')+'\'
foreach ($line in Get-Content -LiteralPath (Join-Path $PSScriptRoot 'SOURCE-SHA256SUMS')) {
  $match=[regex]::Match($line,'^([0-9a-f]{64})  ([a-zA-Z0-9_.\-/]+)$')
  if (!$match.Success) { throw 'Invalid source manifest.' }
  $expected=$match.Groups[1].Value;$rel=$match.Groups[2].Value
  $file=[System.IO.Path]::GetFullPath((Join-Path $sourceRoot $rel))
  if (!$file.StartsWith($sourceRoot,[System.StringComparison]::OrdinalIgnoreCase) -or (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ine $expected) { throw "Source pin mismatch: $rel" }
}
$out=[System.IO.Path]::GetFullPath($OutDirectory)
if ($out -notmatch '^[A-Za-z]:\\') { throw 'Require a local build output path.' }
if (Test-Path -LiteralPath $out) { throw 'Require a fresh nonexisting build output directory; no existing files will be overwritten.' }
if ($out.StartsWith($sourceRoot,[System.StringComparison]::OrdinalIgnoreCase)) { throw 'Output must be outside source directory.' }
New-Item -ItemType Directory -Path $out | Out-Null
$localZip=Join-Path $out 'sdk-package.zip';$sdkDir=Join-Path $out 'sdk'
Copy-Item -LiteralPath $sdk.FullName -Destination $localZip
if ((Get-FileHash -LiteralPath $localZip -Algorithm SHA512).Hash -ine $pin.package_sha512_hex) { throw 'Copied package changed.' }
Expand-Archive -LiteralPath $localZip -DestinationPath $sdkDir
$header=Join-Path $sdkDir 'build\native\include';$loader=Join-Path $sdkDir 'build\native\x64\WebView2LoaderStatic.lib'
foreach ($entry in $pin.native_entries) {
  $f=Join-Path $sdkDir $entry.fullName
  if (!(Test-Path -LiteralPath $f -PathType Leaf) -or (Get-Item -LiteralPath $f).Length -ne $entry.length) { throw "Pinned package member missing/size mismatch: $($entry.fullName)" }
}
# External Microsoft headers get their own warning policy, local host is /W4 /WX.
$source=Join-Path $PSScriptRoot 'browser_p0.cpp';$obj=Join-Path $out 'browser_p0.obj';$exe=Join-Path $out 'browser_p0.exe'
$argsCl=@('/nologo','/std:c++17','/EHsc','/MT','/W4','/WX','/utf-8','/DUNICODE','/D_UNICODE','/D_WIN32_WINNT=0x0A00','/DWINVER=0x0A00','/external:W0',('/external:I'+$header),'/c',('/Fo'+$obj),$source)
& $cl @argsCl 2>&1 | Tee-Object -FilePath (Join-Path $out 'compile.log')
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $obj -PathType Leaf)) { throw 'Native compile failed; stop, report actual compiler output.' }
if ($LinkExecutable) {
  $argsLink=@('/NOLOGO','/MACHINE:X64','/SUBSYSTEM:WINDOWS','/WX','/DYNAMICBASE','/NXCOMPAT',('/OUT:'+$exe),$obj,$loader,'user32.lib','gdi32.lib','ole32.lib','oleaut32.lib','shell32.lib','shlwapi.lib','iphlpapi.lib','advapi32.lib','version.lib','delayimp.lib')
  & $link @argsLink 2>&1 | Tee-Object -FilePath (Join-Path $out 'link.log')
  if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Native link failed; stop, report actual linker output.' }
}
$exeSha=$null
if ($LinkExecutable) { $exeSha=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash }
$receipt=[ordered]@{
  phase='compile-only; no runtime launched';source_sha256=(Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
  sdk_sha512=(Get-FileHash -LiteralPath $sdk.FullName -Algorithm SHA512).Hash
  cl_sha256=(Get-FileHash -LiteralPath $cl -Algorithm SHA256).Hash;link_sha256=(Get-FileHash -LiteralPath $link -Algorithm SHA256).Hash
  vc_tools_version=$env:VCToolsVersion;windows_sdk_version=$env:WindowsSDKVersion
  object_sha256=(Get-FileHash -LiteralPath $obj -Algorithm SHA256).Hash;linked=$LinkExecutable.IsPresent
  executable_sha256=$exeSha
}
$receipt | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $out 'compile-only-receipt.json') -Encoding UTF8
Write-Host 'Compile-only complete. Do not run executable without separate native offline-VM qualification approval.'
