[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repo)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$file,[string]$algorithm='SHA256') { (Get-FileHash -LiteralPath $file -Algorithm $algorithm).Hash.ToLowerInvariant() }
function Grab([string]$url,[string]$dest,[string]$hash,[string]$algorithm='SHA256') {
    Write-Host "Fetching pinned input: $url"
    try { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest -TimeoutSec 300 }
    catch { throw "Pinned download failed at ${url}: $($_.Exception.Message)" }
    Need ((Sha $dest $algorithm) -ceq $hash) ('Pinned dependency mismatch: '+[IO.Path]::GetFileName($dest))
}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and
      $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1610-completion-observation-qualification') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit='918842fc6cd1aff191f3bd169b7036d11715e3eb'
$sourceTree='9d88f611aebd729d95efe3fd6b73911a003a732e'
$baseCommit='5b0aefae4ec635cca6d7c5542046199c1a3d4387'
Need ($sourceCommit -cmatch '^[a-f0-9]{40}$' -and $sourceTree -cmatch '^[a-f0-9]{40}$') 'Unfinalized product pins.'
Need ((& git -C $Repo rev-parse HEAD^1).Trim() -ceq $sourceCommit -and @((& git -C $Repo rev-list --parents -n 1 HEAD).Trim().Split(' ')).Count -eq 2) 'Exact single technical child required.'
Need ((& git -C $Repo rev-parse "${sourceCommit}^1").Trim() -ceq $baseCommit -and (& git -C $Repo rev-parse "${sourceCommit}^{tree}").Trim() -ceq $sourceTree -and (& git -C $Repo rev-parse "${baseCommit}^{tree}").Trim() -ceq '4440e9ea6bae3b70c8b28c3bd7d180980ba55656') 'Exact published-base product lineage mismatch.'
$productPaths=@(& git -C $Repo diff-tree --no-commit-id --name-only -r $baseCommit $sourceCommit)
$expectedProduct=@('assets/ui/trenvoq_kit/icon_send.svg','export_presets.cfg','native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h','project.godot','project/version.json','scripts/agent_core.gd','scripts/ai_client.gd','scripts/knowledge_store.gd','scripts/self_improvement_overlay.gd','scripts/trenvoq_desktop_layout.gd','scripts/voice_overlay_compat.gd','tests/desktop_composer_stop_smoke.gd','tests/desktop_responsive_window_smoke.gd','tests/desktop_ui_smoke.gd','tests/desktop_violet_smoke.gd','tests/fixtures/windows_generation_diagnostic_ui.gd.txt','tests/m0320_approved_desktop_contract.gd','tests/m0920_voice_click_holdout.gd','tests/m0920_voice_click_recovery.gd','tests/m0920_voice_click_start_failure.gd','tests/ordinary_prior_startup_policy_smoke.cpp','tests/owner_1514_eighth_pass_probe.gd','tests/owner_1514_minimum_window_probe.gd','tests/owner_1514_seventh_pass_probe.gd','tests/settings_1601_improvement_status_smoke.gd','tests/trenvoq_reference_capture.gd','tests/trenvoq_titlebar_preview_smoke.gd','update/manifest.template.json')
Need ((@($productPaths | Sort-Object -CaseSensitive) -join "`n") -ceq (@($expectedProduct | Sort-Object -CaseSensitive) -join "`n")) 'Unexpected reviewed product delta.'
Need (@(& git -C $Repo ls-tree -r $sourceCommit).Count -eq [int]"7940") 'Product entry count mismatch.'
$pinPath=Join-Path $PSScriptRoot 'qualification-pins.json'
$pinMap=Get-Content -LiteralPath $pinPath -Raw | ConvertFrom-Json -AsHashtable
Need ($pinMap.product -ceq $sourceCommit -and $pinMap.tree -ceq $sourceTree) 'Qualification map product mismatch.'
$paths=@(& git -C $Repo diff-tree --no-commit-id --name-only -r $sourceCommit HEAD)
$allowed=@($pinMap.blobs.Keys)+@('.github/workflows/trenvoq-1610-native-qualification.yml','build/hosted-1601-m3600/qualification-pins.json')
Need ((@($paths | Sort-Object -CaseSensitive) -join "`n") -ceq (@($allowed | Sort-Object -CaseSensitive) -join "`n")) 'Unexpected qualification-only changes.'
foreach($path in $pinMap.blobs.Keys) {
    Need ((& git -C $Repo rev-parse "HEAD:$path").Trim() -ceq $pinMap.blobs[$path]) ('Qualification source pin mismatch: '+$path)
    Need ((& git -C $Repo hash-object --no-filters (Join-Path $Repo $path)).Trim() -ceq $pinMap.blobs[$path]) ('Qualification exact checkout bytes changed: '+$path)
}
Write-Host 'TQ1610_EXACT_PRODUCT_PARENT_TREE_AND_HARNESS_BLOBS_OK'
$dirty=@(& git -C $Repo status --porcelain --untracked-files=all)
Need ($LASTEXITCODE -eq 0 -and $dirty.Count -eq 0) 'Unclean harness checkout.'
# Check all newly authored PowerShell syntax BEFORE any expensive provision/build.
$fixtureScript=Join-Path $PSScriptRoot 'direct-startup.ps1'
foreach($checked in @($PSCommandPath,$fixtureScript,(Join-Path $PSScriptRoot 'build_windows_hosted_unsigned_candidate.ps1'))) {
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($checked,[ref]$tokens,[ref]$errors)
    Need ($errors.Count -eq 0) ('PowerShell syntax failure: '+$checked)
}
# All new PS scripts and signer C# compile before expensive provisioning, without secrets.
foreach($n in @('native-ui-review.ps1','closed-sign.ps1','closed-rollback.ps1','closed-startup-handoff.ps1','installed-handoff.ps1','../hosted-1601-full-m3750/install.ps1')) {
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $n),[ref]$tokens,[ref]$errors)
    Need ($errors.Count -eq 0) ('Closed qualification syntax failure: '+$n)
}
$uiSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'native-ui-review.ps1') -Raw
$uiMatch=[regex]::Match($uiSource,"(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@")
Need $uiMatch.Success 'Native UI review helper source missing.'
Add-Type -AssemblyName System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition $uiMatch.Groups[1].Value
Write-Host 'TQ1602_NATIVE_REVIEW_COMPILE_OK_NO_INPUT_SENT'
$signerSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'closed-sign.ps1') -Raw
$match=[regex]::Match($signerSource,"(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@")
Need $match.Success 'Could not identify bounded signing helper source.'
Add-Type -TypeDefinition $match.Groups[1].Value
$openssl=(Get-Command openssl.exe -ErrorAction SilentlyContinue)
if(!$openssl) {
    $gitBin=Join-Path $env:ProgramFiles 'Git/usr/bin'
    Need (Test-Path -LiteralPath (Join-Path $gitBin 'openssl.exe') -PathType Leaf) 'Windows standard OpenSSL unavailable.'
    $env:PATH=$env:PATH+';'+$gitBin
    Add-Content -LiteralPath $env:GITHUB_PATH -Value $gitBin
}
& openssl version
Need ($LASTEXITCODE -eq 0) 'OpenSSL unavailable.'
& py -3.12 -m unittest discover -s $PSScriptRoot -p 'test_prepare.py'
Need ($LASTEXITCODE -eq 0) 'Closed package preflight failed.'
& py -3.12 (Join-Path $PSScriptRoot 'manifest_preflight.py') (Join-Path $PSScriptRoot 'prior1603')
Need ($LASTEXITCODE -eq 0) 'Prior signature/manifest metadata preflight failed.'
& py -3.12 (Join-Path $PSScriptRoot 'bridge_preflight.py') (Join-Path $PSScriptRoot 'prior1600') (Join-Path $PSScriptRoot 'prior1603')
Need ($LASTEXITCODE -eq 0) 'Sequential bridge preflight failed.'
Write-Host 'TRENVOQ_M3550_HARNESS_PARSE_AND_NO_SECRET_SIGNER_COMPILE_OK'

Write-Host 'M3730_HARNESS_AST_OK_NO_SECRET_IN_BUILD'

# Prove the exact registry creation primitive works before the expensive build.
$reg=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryView]::Registry64)
$probeRoot='Software\TRENVOQ-RegistryProbe-'+[Guid]::NewGuid().ToString('N')
$probeLeaf=$probeRoot+'\MissingParent\Leaf'
$ownsProbe=$false
try {
    Need (!(Test-Path -LiteralPath ('HKCU:\'+$probeRoot))) 'Probe path already exists.'
    $ownsProbe=$true
    $probe=$reg.CreateSubKey($probeLeaf)
    Need ($null -ne $probe) 'Registry ancestor probe failed.'
    try {
        $probe.SetValue('InstallLocation','fixture-only',[Microsoft.Win32.RegistryValueKind]::String)
        Need ([string]$probe.GetValue('InstallLocation') -ceq 'fixture-only') 'Registry probe readback failed.'
    } finally { $probe.Dispose() }
    Need ((Get-ItemPropertyValue -LiteralPath ('HKCU:\'+$probeLeaf) -Name InstallLocation -ErrorAction Stop) -ceq 'fixture-only') 'Registry provider probe readback failed.'
} finally { if($ownsProbe) { $reg.DeleteSubKeyTree($probeRoot,$false) }; $reg.Dispose() }
Need (!(Test-Path -LiteralPath ('HKCU:\'+$probeRoot))) 'Registry probe cleanup failed.'
Write-Host 'TRENVOQ_M3460_REGISTRY_MISSING_ANCESTOR_PROBE_OK'

$scratch=Join-Path $env:RUNNER_TEMP ('tq-hosted-inputs-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3620_INPUT_ROOT=$scratch"
 $angleZip=Join-Path $scratch 'angle.zip'
 Grab 'https://github.com/godotengine/godot-angle-static/releases/download/chromium/7219/godot-angle-static-x86_64-gcc-release.zip' $angleZip 'ebf94e32334b04fa76b3907727c7a69c35adb713cf0a5d194c83c7ad955217bd'
 Need ((Get-Item -LiteralPath $angleZip).Length -eq 4739323) 'Unexpected ANGLE asset bytes.'
 $angleRoot=Join-Path $scratch 'angle'
 Expand-Archive -LiteralPath $angleZip -DestinationPath $angleRoot
 $libs=@{
  'libGLES.windows.x86_64.a'='e840d55299525bb489daa37938f3f4982e9f2e88d2bfda4808a2443d5f412067'
  'libANGLE.windows.x86_64.a'='1d94ce96252a6c9e76e9cccb4491cb942f70226d991e0c68f0be9c137ef13dac'
  'libEGL.windows.x86_64.a'='a0453a1c3fb34664ba927eea3e724f5680abb1ed4c1cadd7c2ad792871720a2b'
 }
 Need (@(Get-ChildItem -LiteralPath $angleRoot -Recurse -File).Count -eq 3) 'Unexpected ANGLE archive members.'
 foreach($lib in $libs.Keys){Need ((Sha (Join-Path $angleRoot $lib)) -ceq $libs[$lib]) 'ANGLE member hash mismatch.'}
 Write-Host 'M3720_ANGLE_STATIC_PIN_OK'
 # Exact official AccessKit package for the pinned Godot MinGW SDK.
 $accessZip=Join-Path $scratch 'accesskit.zip'
 Grab 'https://github.com/godotengine/godot-accesskit-c-static/releases/download/0.21.2/accesskit-c-0.21.2.zip' $accessZip '02a08691b78fc6f8f88f6546e997b9f90b4ecbedf5ca5c621dbab144a4b18964'
 Need ((Get-Item -LiteralPath $accessZip).Length -eq 95929259) 'Unexpected AccessKit archive bytes.'
 $accessRoot=Join-Path $scratch 'accesskit/accesskit-c-0.21.2'
 [void][IO.Directory]::CreateDirectory($accessRoot)
 $accessPins=@{
  'lib/windows/x86_64/mingw/static/libaccesskit.a'='18505b6dfcf907390a306d2a773dc9c66294cf8bc8bd09ebe87e431b8fbf0160'
  'include/accesskit.h'='ad663585317feb694494fe1544d356feb186b74c8169717a067e0a254960270b'
  'LICENSE-MIT'='23f18e03dc49df91622fe2a76176497404e46ced8a715d9d2b67a7446571cca3'
  'LICENSE.chromium'='845022e0c1db1abb41a6ba4cd3c4b674ec290f3359d9d3c78ae558d4c0ed9308'
  'LICENSE-APACHE'='62c7a1e35f56406896d7aa7ca52d0cc0d272ac022b5d2796e7d6905db8a3636a'
 }
 # Extract only exact reviewed members; never trust archive destination paths.
 Add-Type -AssemblyName System.IO.Compression.FileSystem
 $zip=[IO.Compression.ZipFile]::OpenRead($accessZip)
 try {
  foreach($member in $accessPins.Keys){
   $entries=@($zip.Entries | Where-Object FullName -CEQ ('accesskit-c-0.21.2/'+$member))
   Need ($entries.Count -eq 1) 'Missing or duplicate AccessKit SDK member.'
   $dest=Join-Path $accessRoot $member
   [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dest))
   [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0],$dest,$false)
   Need ((Sha $dest) -ceq $accessPins[$member]) 'AccessKit member hash mismatch.'
  }
 } finally {$zip.Dispose()}
 Write-Host 'M3810_ACCESSKIT_STATIC_SDK_PIN_OK'
$source=Join-Path $scratch 'source'
& git -c core.autocrlf=false -C $Repo worktree add --detach $source $sourceCommit
Need ($LASTEXITCODE -eq 0) 'Could not materialize reviewed source.'
& (Join-Path $source 'tests/version_sync_test.ps1')
$numeric=(Get-Content -LiteralPath (Join-Path $source 'project/version.json') -Raw|ConvertFrom-Json).numeric
Need ($numeric -ceq '1.6.1.0') 'Unexpected canonical candidate version.'
$policyRelative='native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'
$basePolicyPin='e9a220ff3cb779e9e854c71a4738d82faf254c84'
$policyPin='df8dbdc74c312d5a526a2ad8d0bd6acae8fe1d27'
Need ((& git -C $Repo rev-parse "${baseCommit}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${sourceCommit}:$policyRelative").Trim() -ceq $policyPin) 'Unexpected literal 1.6.1.0 startup-admission blob; refuse build.'
$policyPath=Join-Path $source $policyRelative
Need ((Sha $policyPath) -ceq 'c910607236bf1933fbdf3c0553df9a1a77ea9ffab0dc4ddb60750f6755cb69e2') 'Native startup admission policy changed; refuse build.'
$cxx='C:\mingw64\bin\g++.exe'
Need ([IO.File]::Exists($cxx)) 'Pinned native policy C++ compiler missing.'
$inc=Join-Path $source 'native/godot_modules/trenvoq_windows_managed_native'
$test=(Join-Path $source 'tests/ordinary_prior_startup_policy_smoke.cpp').Replace('\','/')
foreach($v in @('1.6.0.3','1.6.1.0')){
 $wrapper=Join-Path $scratch ('native-policy-'+$v+'.cpp');$output=Join-Path $scratch ('native-policy-'+$v+'.exe')
 [IO.File]::WriteAllText($wrapper,('#define TRENVOQ_EXPECTED_MAINTENANCE_VERSION "'+$v+'"'+"`n"+'#include "'+$test+'"'+"`n"))
 & $cxx '-std=c++20' '-I' $inc $wrapper '-o' $output
 Need ($LASTEXITCODE -eq 0 -and [IO.File]::Exists($output)) ('Exact native policy compilation refused '+$v)
 & $output
 Need ($LASTEXITCODE -eq 0) ('Exact native policy execution refused '+$v)
}
Write-Host 'TRENVOQ_1610_NATIVE_POLICY_PRESENCE_ONLY_NO_OWNER_AUTHORITY_OK'

$godot=Join-Path $scratch 'godot-source'
$godotPin='a13da4feb8d8aefc283c3763d33a2f170a18d541'
& git init -q $godot
Need ($LASTEXITCODE -eq 0) 'Godot staging failed.'
& git -C $godot fetch --depth=1 --no-tags https://github.com/godotengine/godot.git $godotPin
Need ($LASTEXITCODE -eq 0) 'Pinned Godot fetch failed.'
& git -C $godot checkout --detach $godotPin
Need ($LASTEXITCODE -eq 0) 'Pinned Godot checkout failed.'
$editor=Join-Path $scratch 'godot-editor.zip'
Grab 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_win64.exe.zip' $editor 'c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
$dotnetZip=Join-Path $scratch 'dotnet.zip'
Grab 'https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.405/dotnet-sdk-10.0.405-win-x64.zip' $dotnetZip '0f6f74b00a3a610520f722ae54ef00fdd5039df797eae23f42ed705a0d7d156759ca4aedbf888f5039d60d75e9a547e330e03e3f73a567a06c519fb09237c282' 'SHA512'
$dotnetRoot=Join-Path $scratch 'dotnet'
Expand-Archive -LiteralPath $dotnetZip -DestinationPath $dotnetRoot
$dotnet=Join-Path $dotnetRoot 'dotnet.exe'
$env:DOTNET_ROOT=$dotnetRoot
$env:DOTNET_NOLOGO='1'
$env:DOTNET_CLI_TELEMETRY_OPTOUT='1'
$venv=Join-Path $scratch 'py'
& py -3.12 -m venv $venv
Need ($LASTEXITCODE -eq 0) 'Runner Python 3.12 not installed.'
$py=Join-Path $venv 'Scripts/python.exe'
$wheel=Join-Path $scratch 'scons-4.9.1-py3-none-any.whl'
Grab 'https://files.pythonhosted.org/packages/45/92/50b739021983b131dcacd57aa8b04d31c5acc2e7e0eb4ed4a362f438c6b7/scons-4.9.1-py3-none-any.whl' $wheel 'd2db1a22eb6039e97cbbb0106f18f435af033d0aad190299c9688378e2810a5e'
& $py -I -m pip --disable-pip-version-check install --no-deps --no-index $wheel
Need ($LASTEXITCODE -eq 0) 'Pinned SCons install failed.'
$feed=Join-Path $scratch 'nupkgs'
[void][IO.Directory]::CreateDirectory($feed)
$ledger=Join-Path $PSScriptRoot 'packages.win-x64.sha256'
$ledgerPin='8f28b4762bc89279475aaeffa932a7031f562c63d17d824e866e418985ec1822'
Need ((Sha $ledger) -ceq $ledgerPin) 'Dependency ledger digest mismatch.'
$rows=@(Get-Content -LiteralPath $ledger)
Need ($rows.Count -eq 10) 'Unexpected Windows NativeAOT dependency count.'
foreach ($row in $rows) {
    $m=[regex]::Match($row,'^([a-f0-9]{64})  ([a-z0-9.-]+?)\.([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)\.nupkg$')
    Need $m.Success 'Malformed pinned package line.'
    $id=$m.Groups[2].Value; $version=$m.Groups[3].Value
    $file="$id.$version.nupkg"
    Grab "https://api.nuget.org/v3-flatcontainer/$id/$version/$file" (Join-Path $feed $file) $m.Groups[1].Value
}
$builder=Join-Path $PSScriptRoot 'build_windows_hosted_unsigned_candidate.ps1'
$result=@(& $builder -Repo $source -ProductCommit $sourceCommit -GodotSource $godot -EditorZip $editor -Python $py -Dotnet $dotnet -DotnetSha256 (Sha $dotnet) -PackageFeed $feed -PackageInventory $ledger -PackageInventorySha256 $ledgerPin -AngleRoot $angleRoot -AccessKitRoot $accessRoot)
$reports=@($result | Where-Object { $_ -is [Collections.IDictionary] -and $_.Contains('candidate_root') })
Need ($reports.Count -eq 1) 'No single unsigned candidate directory.'
$built=$reports[0]['candidate_root']
$exe=Join-Path $built 'AuroraFox.exe'
$proof=Join-Path $built 'provenance.json'
$details=Get-Content -Raw -LiteralPath $proof | ConvertFrom-Json
Need ($details.source_commit -ceq $sourceCommit -and $details.source_tree -ceq $sourceTree -and $details.maintenance_revision -ceq '1.6.1.0' -and $details.weights_bundled -eq $false -and
    $details.angle_archive_sha256 -ceq 'ebf94e32334b04fa76b3907727c7a69c35adb713cf0a5d194c83c7ad955217bd' -and $details.angle_link_map_sha256 -cmatch '^[a-f0-9]{64}$' -and $details.accesskit_archive_sha256 -ceq '02a08691b78fc6f8f88f6546e997b9f90b4ecbedf5ca5c621dbab144a4b18964' -and $details.accesskit_link_map_sha256 -ceq $details.angle_link_map_sha256 -and $details.signed -eq $false -and $details.product_started -eq $false -and (Sha $exe) -ceq $details.executable_sha256) 'Incorrect unsigned artifact.'
Write-Host ('TRENVOQ_1610_UNSIGNED_QUALIFICATION_SHA256='+$details.executable_sha256)
Write-Host ('TRENVOQ_1610_UNSIGNED_QUALIFICATION_BYTES='+$details.executable_bytes)
Write-Host ('TRENVOQ_1610_UNSIGNED_QUALIFICATION_SOURCE='+$details.source_commit)
Write-Host ('TRENVOQ_1610_UNSIGNED_QUALIFICATION_TREE='+$details.source_tree)
# Direct diagnostics only, no predecessor package, signing or component swap.
$artifactRoot=[IO.Path]::GetFullPath($built)
Add-Content -LiteralPath $env:GITHUB_ENV -Value @("TQ_M3620_BUILD_ROOT=$artifactRoot","TQ_M3620_INPUT_ROOT=$scratch")
& $fixtureScript -Exe $exe -ExpectedSha256 $details.executable_sha256 -Source $source
Need ((Sha $exe) -ceq $details.executable_sha256) 'Build artifact was modified.'
Write-Host 'M3730_SAME_JOB_DIRECT_GATES_OK_BEFORE_SIGNATURE'

# Same-job exact predecessor input; no engine or model downloads.
$oldZip=Join-Path $scratch 'prior-overlay.zip'
Grab 'https://github.com/Treninem/AI/releases/download/v1.6.0.3/TRENVOQ-AI-Windows-components.zip' $oldZip '4200dcc33553969e4ed480a4b04b73881f014f88b9cbdc8474f4d5f529d8fff4'
$offer=Join-Path $scratch 'closed-offer'
& $py (Join-Path $PSScriptRoot 'prepare.py') $built (Join-Path $PSScriptRoot 'prior1603') $oldZip $offer
Need ($LASTEXITCODE -eq 0) 'Exact prepared offer failed.'
& $py (Join-Path $PSScriptRoot 'bridge_preflight.py') (Join-Path $PSScriptRoot 'prior1600') (Join-Path $PSScriptRoot 'prior1603') --oldzip $oldZip --offer $offer
Need ($LASTEXITCODE -eq 0) 'Exact published 1600 to 1603 to 1610 bridge input failed.'
$manifest=Join-Path $offer 'update.json'
$manifestSha=Sha $manifest
Need ($manifestSha -cmatch '^[a-f0-9]{64}$') 'Offer identity missing.'
$m=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$r=$m.windows_components; $descriptor=$r.descriptor
$oldFile=@($r.base_files | Where-Object path -CEQ 'AuroraFox.exe')
$newFile=@($descriptor.files | Where-Object path -CEQ 'AuroraFox.exe')
Need ($m.version -ceq '1.6.1.0' -and @($m.windows_component_variants).Count -eq 9 -and $descriptor.base_version -ceq '1.6.0.3' -and $descriptor.target_commit -ceq $sourceCommit -and $oldFile.Count -eq 1 -and $newFile.Count -eq 1) 'Exact offer metadata mismatch.'
Need ($newFile[0].sha256 -ceq (Sha $exe) -and $newFile[0].size -eq (Get-Item -LiteralPath $exe).Length -and $oldFile[0].sha256 -ceq (Sha (Join-Path $offer 'prior.exe'))) 'Offer executable identity mismatch.'
$overlay=Join-Path $offer 'TRENVOQ-AI-Windows-components.zip'
Need ((Sha $overlay) -ceq $descriptor.overlay.sha256 -and (Get-Item -LiteralPath $overlay).Length -eq $descriptor.overlay.size -and $r.asset.sha256 -ceq $descriptor.overlay.sha256 -and @($r.asset.parts).Count -eq 1 -and $r.asset.parts[0].sha256 -ceq $descriptor.overlay.sha256) 'Independent offer overlay binding mismatch.'
foreach($item in @($r)+@($m.windows_component_variants)) {
    $from=@($item.base_files | Where-Object path -CNE 'AuroraFox.exe')
    $to=@($item.descriptor.files | Where-Object path -CNE 'AuroraFox.exe')
    Need ($from.Count -eq 2 -and $to.Count -eq 2 -and (ConvertTo-Json -Compress -InputObject $from) -ceq (ConvertTo-Json -Compress -InputObject $to)) 'Engine/model reuse mismatch.'
}
# Only runner-private paths and a digest pass to next step, never secret material.
Add-Content -LiteralPath $env:GITHUB_ENV -Value @("TQ_CLOSED_OFFER=$offer","TQ_EXACT_SOURCE=$source","TQ_UNSIGNED_MANIFEST_SHA=$manifestSha")
Write-Host "TRENVOQ_M3550_UNSIGNED_OFFER_INDEPENDENT_BYTE_CHECK_OK manifest_sha256=$manifestSha NO_SIGNATURE_YET NO_RELEASE NO_ARTIFACT_UPLOAD"
 
