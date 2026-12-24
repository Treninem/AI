param([Parameter(Mandatory)][ValidateSet('full','maintenance')][string]$Kind)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Pin([string]$p,[string]$h,[long]$bytes){Need ((Test-Path -LiteralPath $p -PathType Leaf) -and (Get-Item -LiteralPath $p).Length -eq $bytes -and (Sha $p) -ceq $h) ('Exact input mismatch: '+$p)}
Need ($env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:RUNNER_OS -ceq 'Windows' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-package-qualification-r3') 'Exact disposable workflow required'
Set-Location -LiteralPath $env:GITHUB_WORKSPACE
Need ((git rev-parse HEAD).Trim() -ceq $env:GITHUB_SHA) 'Checkout mismatch'
Need ((git rev-parse 'HEAD^1').Trim() -ceq '62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647' -and (git rev-parse 'HEAD^1^{tree}').Trim() -ceq '0ee76bb83716b96eede6fc4eeead60d05724e806') 'Parent source mismatch'
Need ((git rev-list --parents -n 1 HEAD).Trim().Split(' ').Count -eq 2) 'Not single-parent source'
$expectedPaths=@('.github/workflows/trenvoq-1600-package-only.yml','build/full1600/full.iss','build/maintenance1600/maintenance.iss','build/package1600/package.ps1')
$changed=@(git diff-tree --no-commit-id --name-status -r HEAD)
Need ($changed.Count -eq $expectedPaths.Count -and @($changed|Where-Object {(-not $_.StartsWith("A`t")) -or $_.Substring(2) -cnotin $expectedPaths}).Count -eq 0) 'Unexpected source delta'
Pin 'build/full1600/full.iss' '20a2b445de688950eb7acbfd8e493078b8fd636d44091f28dc3dea2e4849a6df' 10707
Pin 'build/maintenance1600/maintenance.iss' '2a80162907af08f2f7870e6fe581d55fd02af692379191ff0d42c89de946de2b' 5418
Pin 'tests/windows_bounded_process.ps1' '59f89ef97ccef8c45c58ff90e841fe0b8f2f78a0093b5c9c0334967399c3e59a' 3769
Need ((Sha 'assets/ui/trenvoq_windows.ico') -ceq 'f92f780cdd66ea8ab1aab9e48d5000eb9bdc966c960c7448665d0f7bcf197cc1') 'Brand icon mismatch'
. ./tests/windows_bounded_process.ps1
$targetSha='b36ffb566ca84abdd8e47cdf019657debb8b94a0d00668c77d98a91dacdaa3a2'
$baseSha='1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8'
$work=Join-Path $env:RUNNER_TEMP ('trenvoq-package1600-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
Need (-not [string]::IsNullOrWhiteSpace($env:GH_TOKEN)) 'Read-only Actions token unavailable'
function FetchArtifact([long]$id,[string]$dest,[string]$sha,[long]$bytes){
 $uri="https://api.github.com/repos/Treninem/AI/actions/artifacts/$id/zip"
 Invoke-WebRequest -Uri $uri -Headers @{Authorization="Bearer $env:GH_TOKEN";Accept='application/vnd.github+json';'X-GitHub-Api-Version'='2022-11-28'} -MaximumRedirection 5 -TimeoutSec 1200 -OutFile $dest
 Pin $dest $sha $bytes
}
function ExpandExact([string]$zip,[string]$dest,[hashtable]$entries){
 [void][IO.Directory]::CreateDirectory($dest)
 $z=[IO.Compression.ZipFile]::OpenRead($zip)
 try {
  Need ($z.Entries.Count -eq $entries.Count) 'Archive member count mismatch'
  foreach($name in $entries.Keys){
   $matches=@($z.Entries|Where-Object {$_.FullName -ceq $name})
   Need ($matches.Count -eq 1) ('Archive duplicate/missing member: '+$name)
   $e=$matches[0]
   $expected=[long]$entries[$name]
   Need (($expected -gt 0 -and $e.Length -eq $expected) -or ($expected -eq 0 -and $e.Length -gt 0 -and $e.Length -le 512)) ('Archive member size mismatch: '+$name)
   $stream=$e.Open()
   $target=[IO.File]::Open((Join-Path $dest $name),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
   try {$stream.CopyTo($target)}finally{$target.Dispose();$stream.Dispose()}
  }
 }finally{$z.Dispose()}
}
function Version([string]$p){$v=[Diagnostics.FileVersionInfo]::GetVersionInfo($p);'{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart}
$rawZip=Join-Path $work 'candidate.zip'
FetchArtifact 17761509982 $rawZip '0f8d463bd16563e30b6f37fd42e8c47fb459492abd9848ab4bff8e7f5172dde7' 48526787
$rawDir=Join-Path $work 'candidate'
ExpandExact $rawZip $rawDir @{'AuroraFox.exe'=107855664;'provenance.json'=4296}
$raw=Join-Path $rawDir 'AuroraFox.exe'
$proof=Join-Path $rawDir 'provenance.json'
Pin $raw $targetSha 107855664
Pin $proof 'b99f02cbc5f735871e5f02880c146f09110f167adb360eaaa2efadb46cd06a99' 4296
$p=Get-Content -Raw -LiteralPath $proof|ConvertFrom-Json
Need ($p.schema -ceq 'trenvoq.windows.unsigned.hosted-review.v1' -and $p.source_commit -ceq '62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647' -and $p.source_tree -ceq '0ee76bb83716b96eede6fc4eeead60d05724e806' -and $p.maintenance_revision -ceq '1.6.0.0' -and $p.win32_file_version -ceq '1.6.0.0' -and $p.windows_custom_features -ceq 'trenvoq_component_candidate' -and $p.executable_sha256 -ceq $targetSha -and $p.executable_bytes -eq 107855664 -and $p.brand_icon_resource -ceq 'exact_seven_images' -and $p.brand_icon_sha256 -ceq 'f92f780cdd66ea8ab1aab9e48d5000eb9bdc966c960c7448665d0f7bcf197cc1' -and $p.product_started -is [bool] -and -not $p.product_started -and $p.signed -is [bool] -and -not $p.signed -and $p.weights_bundled -is [bool] -and -not $p.weights_bundled -and (Version $raw) -ceq '1.6.0.0') 'Candidate proof mismatch'
Remove-Item -LiteralPath $rawZip
if($Kind -eq 'full'){
 $baseZip=Join-Path $work 'base1515.zip'
 FetchArtifact 17635829436 $baseZip '7e39d8a8d8c81e099eafb7763b79dd36f738f53949794ebdc32be1ed7d2ff8c1' 2755492069
 $baseDir=Join-Path $work 'base1515'
 $baseName='TRENVOQ-1.5.1.5-Windows-Full-Setup.exe'
 ExpandExact $baseZip $baseDir @{'TRENVOQ-1.5.1.5-Windows-Full-Setup.exe'=2755491591;'TRENVOQ-1.5.1.5-Windows-Full-Setup.exe.sha256'=0}
 $base=Join-Path $baseDir $baseName
 Pin $base '981e6dba6e23cc0ec61e69c48477b770d45e17ad445e1e7d5fb8c85fefe4e852' 2755491591
 Remove-Item -LiteralPath $baseZip
}
Remove-Item Env:GH_TOKEN -ErrorAction Stop
Remove-Item Env:GITHUB_TOKEN -ErrorAction SilentlyContinue
Need (-not(Test-Path Env:GH_TOKEN) -and -not(Test-Path Env:GITHUB_TOKEN)) 'GitHub token was not cleared before installer execution'
$innoInstaller=Join-Path $work 'innosetup-6.7.1.exe'
Invoke-WebRequest -Uri 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_1/innosetup-6.7.1.exe' -MaximumRedirection 5 -TimeoutSec 300 -OutFile $innoInstaller
Need ((Sha $innoInstaller) -ceq '4d11e8050b6185e0d49bd9e8cc661a7a59f44959a621d31d11033124c4e8a7b0') 'Compiler installer SHA mismatch'
$sig=Get-AuthenticodeSignature -LiteralPath $innoInstaller
Need ($sig.Status -eq [System.Management.Automation.SignatureStatus]::Valid -and $sig.SignerCertificate -ne $null -and $sig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -ceq 'Pyrsys B.V.') 'Compiler installer Authenticode/publisher mismatch'
$compilerRoot=Join-Path $work 'inno'
Need (-not(Test-Path -LiteralPath $compilerRoot)) 'Compiler target is not fresh'
$rc=Invoke-AuroraBoundedProcess -FilePath $innoInstaller -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS','/PORTABLE=1',('/DIR="'+$compilerRoot+'"')) -Phase 'verified-inno-6.7.1' -TimeoutSeconds 300
Need ($rc -eq 0) 'Compiler setup failed'
# Official 6.7.1 installer, two clean Windows runs: both binaries intentionally report PE 0.0.0.0.
# Bind exact signed binary identities rather than trusting that unusable version resource.
Need ((Test-Path -LiteralPath $compilerRoot -PathType Container) -and -not ((Get-Item -LiteralPath $compilerRoot).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Compiler target missing or redirected'
$iscc=Join-Path $compilerRoot 'ISCC.exe'
$iscmp=Join-Path $compilerRoot 'ISCmplr.dll'
Pin $iscc 'eb6f4410c8db367a5f74127e8025ad2ccacc0afabbe783959d237df3050f97fb' 1455248
Pin $iscmp '1a6ff68241e7f3b18543bb875283788913abbdd7b9d7403ac094598d044def7a' 1524880
foreach($compilerFile in @($iscc,$iscmp)){
 Need (-not ((Get-Item -LiteralPath $compilerFile).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Compiler binary redirected'
 $fileSig=Get-AuthenticodeSignature -LiteralPath $compilerFile
 Need ($fileSig.Status -eq [System.Management.Automation.SignatureStatus]::Valid -and $fileSig.SignerCertificate -ne $null -and $fileSig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -ceq 'Pyrsys B.V.') 'Compiler binary Authenticode/publisher mismatch'
}
Write-Host "PINNED_INNO_6.7.1 compiler_sha=$(Sha $iscc) dll_sha=$(Sha $iscmp)"
if($Kind -eq 'full'){
 $local=[Environment]::GetFolderPath('LocalApplicationData')
 $dest=Join-Path $local 'Programs/AuroraFox'
 $alternate=Join-Path $local 'Programs/TRENVOQ AI'
 $profile=Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Godot/app_userdata/AuroraFox'
 $managed=Join-Path $local 'TRENVOQ.ManagedUpdate'
 $key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
 Need (-not(Test-Path -LiteralPath $dest) -and -not(Test-Path -LiteralPath $alternate) -and -not(Test-Path -LiteralPath $profile) -and -not(Test-Path -LiteralPath $managed) -and -not(Test-Path -LiteralPath $key)) 'Not clean prior package stage'
 $rc=Invoke-AuroraBoundedProcess -FilePath $base -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS') -Phase 'exact-full-1515-stage-only' -TimeoutSeconds 1200
 Need ($rc -eq 0 -and (Test-Path -LiteralPath $dest -PathType Container) -and -not(Test-Path -LiteralPath $profile) -and -not(Test-Path -LiteralPath $alternate)) 'Prior full stage failed or unexpectedly started product'
 Need ((Get-ItemProperty -LiteralPath $key).InstallLocation.TrimEnd('\') -ceq $dest) 'Prior install registration mismatch'
 $app=Join-Path $dest 'AuroraFox.exe'
 Pin $app $baseSha 107845744
 Need ((Version $app) -ceq '1.5.1.5') 'Base PE version mismatch'
 $model=Join-Path $dest 'core_runtime/engine/aurorafox-core.gguf'
 $engine=Join-Path $dest 'core_runtime/engine/llama-server.exe'
 Pin $model 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5' 1282439264
 Pin $engine '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2' 10240
 $allowed=@('AuroraFox.exe','core_runtime','runtime','models','voice','computer','file_intelligence','api','update','unins000.exe','unins000.dat','unins000.msg')
 Need (@(Get-ChildItem -LiteralPath $dest -Force|Where-Object {$_.Name -cnotin $allowed}).Count -eq 0) 'Unexpected stage member'
 Need (-not ((Get-Item -LiteralPath $dest).Attributes -band [IO.FileAttributes]::ReparsePoint) -and @(Get-ChildItem -LiteralPath $dest -Recurse -Force|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint}).Count -eq 0) 'Reparse stage member'
 foreach($rel in @('runtime/windows/uv/uv.exe','computer/python/python.exe','file_intelligence/python/python.exe','file_intelligence/ocr_runtime/tesseract.exe','update/windows_updater.ps1','update/release_public.pub')){Need (Test-Path -LiteralPath (Join-Path $dest $rel) -PathType Leaf) ('Missing prior payload: '+$rel)}
 Need ((Sha (Join-Path $dest 'update/release_public.pub')) -cin @('32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36','84808e1a36c162a1bdd562e7fa666b3bd8ef372dda4187a39684f67677908fa5')) 'Public key mismatch'
 Remove-Item -LiteralPath $base
 Copy-Item -LiteralPath $raw -Destination $app -Force
 Pin $app $targetSha 107855664
 Need ((Version $app) -ceq '1.6.0.0') 'Staged PE version mismatch'
 $script=(Resolve-Path -LiteralPath 'build/full1600/full.iss').Path
 $setup=Join-Path (Split-Path -Parent $script) 'out/TRENVOQ-1.6.0.0-Windows-Full-Setup.exe'
 Need (-not(Test-Path -LiteralPath (Split-Path -Parent $setup))) 'Output directory not fresh'
 & $iscc ("/DPayloadRoot="+$dest) ("/DCandidateHash="+$targetSha) $script
 Need ($LASTEXITCODE -eq 0) 'Full ISCC failed'
 Pin $model 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5' 1282439264
 Pin $engine '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2' 10240
}else{
 $script=(Resolve-Path -LiteralPath 'build/maintenance1600/maintenance.iss').Path
 $payload=Join-Path (Split-Path -Parent $script) 'payload'
 $setup=Join-Path (Split-Path -Parent $script) 'out/TRENVOQ-1.6.0.0-Windows-Maintenance.exe'
 Need (-not(Test-Path -LiteralPath $payload) -and -not(Test-Path -LiteralPath (Split-Path -Parent $setup))) 'Stage/output not fresh'
 [void][IO.Directory]::CreateDirectory($payload)
 Copy-Item -LiteralPath $raw -Destination (Join-Path $payload 'AuroraFox.exe')
 Pin (Join-Path $payload 'AuroraFox.exe') $targetSha 107855664
 & $iscc ("/DNewHash="+$targetSha) $script
 Need ($LASTEXITCODE -eq 0) 'Maintenance ISCC failed'
}
Need ((Test-Path -LiteralPath $setup -PathType Leaf) -and (Get-Item -LiteralPath $setup).Length -gt 0) 'No exact setup output'
$h=Sha $setup
Set-Content -LiteralPath ($setup+'.sha256') -Value "$h  $([IO.Path]::GetFileName($setup))" -Encoding ascii
Need (@(Get-ChildItem -LiteralPath (Split-Path -Parent $setup) -Force).Count -eq 2) 'Unexpected package output'
Write-Host "PACKAGE_ONLY kind=$Kind sha256=$h bytes=$((Get-Item -LiteralPath $setup).Length) qualification=false"
