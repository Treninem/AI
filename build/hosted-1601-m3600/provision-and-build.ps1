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
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-linked-probe-m3630') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit='294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8'
$sourceTree='229c416193ec160dce72908862f362202f6852e6'
$baseCommit='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647'
Need ((& git -C $Repo merge-base $sourceCommit HEAD).Trim() -ceq $sourceCommit -and (& git -C $Repo merge-base 46ca89e65b7dc77c449360af218004736a93b1bc HEAD).Trim() -ceq "46ca89e65b7dc77c449360af218004736a93b1bc") 'Wrong reviewed product ancestry or claim.'
$priorProductCommit='e64a987a79b918062d62bf9674f3163394c3d4bb'
Need ((& git -C $Repo rev-parse "$sourceCommit^").Trim() -ceq $priorProductCommit) 'Wrong reviewed prior product parent.'
Need ((& git -C $Repo rev-parse "${priorProductCommit}^{tree}").Trim() -ceq 'eb3526057795ace40136cef63eb0936d13e512bc') 'Wrong prior product tree.'
Need ((& git -C $Repo rev-parse "$priorProductCommit^").Trim() -ceq $baseCommit) 'Wrong exact original parent.'
$productDelta=@(& git -C $Repo diff --no-renames --name-only $priorProductCommit $sourceCommit)
$expectedProductDelta=@('.github/workflows/voice-acoustic-ci.yml','docs/PROJECT_MASTER_LOG.md','tests/chat_deadline_status_smoke.gd')
Need ($LASTEXITCODE -eq 0 -and $productDelta.Count -eq $expectedProductDelta.Count -and @(Compare-Object -ReferenceObject ($expectedProductDelta | Sort-Object -CaseSensitive) -DifferenceObject ($productDelta | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected corrected product delta.'
Need ((& git -C $Repo rev-parse "${sourceCommit}^{tree}").Trim() -ceq $sourceTree) 'Wrong exact product tree.'
Need ((& git -C $Repo rev-parse "${baseCommit}^{tree}").Trim() -ceq '0ee76bb83716b96eede6fc4eeead60d05724e806') 'Wrong original 1600 tree.'
$allowed=@('.github/workflows/trenvoq-1601-startup-diag-m3600.yml',
    'docs/PROJECT_MASTER_LOG.md',
    'docs/AURORAFOX_ENGINEERING_MEMORY.md',
    '.github/workflows/trenvoq-1601-renderer-probe-m3610.yml',
    'build/hosted-1601-m3610/fixture.gd',
    'build/hosted-1601-m3610/probe.ps1',
    'build/hosted-1601-m3610/project.godot',
    '.github/workflows/trenvoq-1601-startup-probe-m3620.yml',
    '.github/workflows/trenvoq-1601-linked-probe-m3630.yml',
    'build/hosted-1601-m3630/linked-control.ps1',
    'build/hosted-1601-m3630/project.godot',
    'build/hosted-1601-m3630/fixture.gd',
    'build/hosted-1601-m3630/fixture.tscn',
    'build/hosted-1601-m3600/.gitattributes',
    'build/hosted-1601-m3600/baseline/verify_pe_icon.py',
    'build/hosted-1601-m3600/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1601-m3600/ordinary_brand_icon.cs',
    'build/hosted-1601-m3600/ordinary_bridge_resource.cs',
    'build/hosted-1601-m3600/packages.win-x64.sha256',
    'build/hosted-1601-m3600/provision-and-build.ps1',
    'build/hosted-1601-m3600/verify_fixed_version_1601.py',
    'build/hosted-1601-m3600/verify_pe_icon.py',
    'build/hosted-1601-m3600/direct-startup.ps1')
$changed=@(& git -C $Repo diff --no-renames --name-only $sourceCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and
    @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Workflow branch differs from exact reviewed harness changes.'
$dirty=@(& git -C $Repo status --porcelain --untracked-files=all)
Need ($LASTEXITCODE -eq 0 -and $dirty.Count -eq 0) 'Unclean harness checkout.'
# Check all newly authored PowerShell syntax BEFORE any expensive provision/build.
$fixtureScript=Join-Path $PSScriptRoot 'direct-startup.ps1'
$linkedScript=Join-Path (Split-Path -Parent $PSScriptRoot) 'hosted-1601-m3630/linked-control.ps1'
foreach($checked in @($PSCommandPath,$fixtureScript,$linkedScript,(Join-Path $PSScriptRoot 'build_windows_hosted_unsigned_candidate.ps1'))) {
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($checked,[ref]$tokens,[ref]$errors)
    Need ($errors.Count -eq 0) ('PowerShell syntax failure: '+$checked)
}
Write-Host 'M3630_HARNESS_AST_OK_NO_SIGNER'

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
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3630_INPUT_ROOT=$scratch"
$source=Join-Path $scratch 'source'
& git -c core.autocrlf=false -C $Repo worktree add --detach $source $sourceCommit
Need ($LASTEXITCODE -eq 0) 'Could not materialize reviewed source.'
& (Join-Path $source 'tests/version_sync_test.ps1')
$numeric=(Get-Content -LiteralPath (Join-Path $source 'project/version.json') -Raw|ConvertFrom-Json).numeric
Need ($numeric -ceq '1.6.0.1') 'Unexpected canonical candidate version.'
$policyRelative='native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'
$basePolicyPin='2c448cc66a77416de3cb3d676f9328080309e8e9'
$policyPin='919682ced8f9c231bdf6aabb45a4df1a159e0c09'
Need ((& git -C $Repo rev-parse "${baseCommit}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${sourceCommit}:$policyRelative").Trim() -ceq $policyPin) 'Unexpected literal 1.6.0.1 startup-admission blob; refuse build.'
$policyPath=Join-Path $source $policyRelative
Need ((Sha $policyPath) -ceq '7d57ac4af6ef2f65b20a8aac58626a75ee3de03a8ab944e7760be442e8cc9138') 'Native startup admission policy changed; refuse build.'
Write-Host 'TRENVOQ_1601_NATIVE_POLICY_LITERAL_VERSION_REVIEWED_COMPILE_ONLY'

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
$result=@(& $builder -Repo $source -ProductCommit $sourceCommit -GodotSource $godot -EditorZip $editor -Python $py -Dotnet $dotnet -DotnetSha256 (Sha $dotnet) -PackageFeed $feed -PackageInventory $ledger -PackageInventorySha256 $ledgerPin)
$reports=@($result | Where-Object { $_ -is [Collections.IDictionary] -and $_.Contains('candidate_root') })
Need ($reports.Count -eq 1) 'No single unsigned candidate directory.'
$built=$reports[0]['candidate_root']
$exe=Join-Path $built 'AuroraFox.exe'
$proof=Join-Path $built 'provenance.json'
$details=Get-Content -Raw -LiteralPath $proof | ConvertFrom-Json
Need ($details.source_commit -ceq $sourceCommit -and $details.source_tree -ceq $sourceTree -and $details.maintenance_revision -ceq '1.6.0.1' -and $details.weights_bundled -eq $false -and
    $details.signed -eq $false -and $details.product_started -eq $false -and (Sha $exe) -ceq $details.executable_sha256) 'Incorrect unsigned artifact.'
Write-Host ('TRENVOQ_1601_UNSIGNED_QUALIFICATION_SHA256='+$details.executable_sha256)
Write-Host ('TRENVOQ_1601_UNSIGNED_QUALIFICATION_BYTES='+$details.executable_bytes)
Write-Host ('TRENVOQ_1601_UNSIGNED_QUALIFICATION_SOURCE='+$details.source_commit)
Write-Host ('TRENVOQ_1601_UNSIGNED_QUALIFICATION_TREE='+$details.source_tree)
# Direct diagnostics only, no predecessor package, signing or component swap.
$artifactRoot=[IO.Path]::GetFullPath($built)
Add-Content -LiteralPath $env:GITHUB_ENV -Value @("TQ_M3630_BUILD_ROOT=$artifactRoot","TQ_M3630_INPUT_ROOT=$scratch")
& $linkedScript -BuildRoot (Split-Path -Parent $artifactRoot) -ExpectedRaw $details.unmodified_template_sha256 -ExpectedBranded $details.template_sha256 -ExpectedEditor $details.editor_sha256 -ExpectedText $details.linked_pe_text_sha256 -Python $py
& $fixtureScript -Exe $exe -ExpectedSha256 $details.executable_sha256 -Source $source
Need ((Sha $exe) -ceq $details.executable_sha256) 'Build artifact was modified.'
Write-Host 'M3630_DIRECT_DIAGNOSTIC_FINISHED_NO_SIGNING_NO_UPDATE_NO_RELEASE'
