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
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1600-hosted-unsigned') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit=$head
$baseCommit='a4b180325ca82b3d4d18bcf3dd6344ebd750c913'
Need ((& git -C $Repo rev-parse "$baseCommit^{tree}").Trim() -ceq '40521110a789c07429dd21d6f924109c67fcb245') 'Wrong exact 1515 base tree.'
$reviewedParent='718d955a65ec9351c5fa63d1d6ed074797c58267'
Need ((& git -C $Repo rev-parse HEAD^).Trim() -ceq $reviewedParent) 'Wrong reviewed parent.'
Need ((& git -C $Repo rev-parse "$reviewedParent^{tree}").Trim() -ceq '2af6c3e8a5d895265caf456dbdf721ea229d98cf') 'Wrong reviewed parent tree.'
$retryAllowed=@('.github/workflows/trenvoq-1600-windows-hosted-unsigned.yml','build/hosted-1600/provision-and-build.ps1','native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h')
$retryChanged=@(& git -C $Repo diff --no-renames --name-only $reviewedParent HEAD)
Need ($LASTEXITCODE -eq 0 -and $retryChanged.Count -eq $retryAllowed.Count -and @(Compare-Object -ReferenceObject ($retryAllowed | Sort-Object -CaseSensitive) -DifferenceObject ($retryChanged | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected retry delta.'
$allowed=@('.github/workflows/trenvoq-1600-windows-hosted-unsigned.yml',
    'CHANGELOG.md',
    'api/settings_overlay.gd',
    'assets/ui/trenvoq_kit/icon_folder_closed_clean.svg',
    'build/hosted-1600/.gitattributes',
    'build/hosted-1600/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1600/ordinary_brand_icon.cs',
    'build/hosted-1600/ordinary_bridge_resource.cs',
    'build/hosted-1600/packages.win-x64.sha256',
    'build/hosted-1600/provision-and-build.ps1',
    'build/hosted-1600/verify_pe_icon.py',
    'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h',
    'evolution.log',
    'export_presets.cfg',
    'project.godot',
    'project/version.json',
    'scripts/desktop_visual_theme.gd',
    'scripts/main_compat.gd',
    'scripts/settings_overlay.gd',
    'scripts/trenvoq_desktop_layout.gd',
    'scripts/trenvoq_window_chrome_preview.gd',
    'update/manifest.template.json',
    'voice/setup_wizard.gd')
$changed=@(& git -C $Repo diff --no-renames --name-only $baseCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and
    @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Workflow branch differs from reviewed maintenance footprint.'
$scratch=Join-Path $env:RUNNER_TEMP ('tq-hosted-inputs-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$source=Join-Path $scratch 'source'
& git -c core.autocrlf=false -C $Repo worktree add --detach $source $sourceCommit
Need ($LASTEXITCODE -eq 0) 'Could not materialize reviewed source.'
& (Join-Path $source 'tests/version_sync_test.ps1')
$numeric=(Get-Content -LiteralPath (Join-Path $source 'project/version.json') -Raw|ConvertFrom-Json).numeric
Need ($numeric -ceq '1.6.0.0') 'Unexpected canonical candidate version.'
$policyRelative='native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'
$basePolicyPin='c4c0c9affa2e8cd93a2ca65435391397acf7e5c2'
$policyPin='2c448cc66a77416de3cb3d676f9328080309e8e9'
Need ((& git -C $Repo rev-parse "${baseCommit}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${reviewedParent}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${sourceCommit}:$policyRelative").Trim() -ceq $policyPin) 'Unexpected literal 1.6 startup-admission blob; refuse build.'
$policyPath=Join-Path $source $policyRelative
Need ((Sha $policyPath) -ceq '54f60c42313b268faa7e06ccbcf73cd3877d6bb3927a7580b5c4be504785e3a5') 'Native startup admission policy changed; refuse build.'
Write-Host 'TRENVOQ_1600_NATIVE_POLICY_LITERAL_VERSION_REVIEWED_COMPILE_ONLY'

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
$result=@(& $builder -Repo $source -GodotSource $godot -EditorZip $editor -Python $py -Dotnet $dotnet -DotnetSha256 (Sha $dotnet) -PackageFeed $feed -PackageInventory $ledger -PackageInventorySha256 $ledgerPin)
$reports=@($result | Where-Object { $_ -is [Collections.IDictionary] -and $_.Contains('candidate_root') })
Need ($reports.Count -eq 1) 'No single unsigned candidate directory.'
$built=$reports[0]['candidate_root']
$exe=Join-Path $built 'AuroraFox.exe'
$proof=Join-Path $built 'provenance.json'
$details=Get-Content -Raw -LiteralPath $proof | ConvertFrom-Json
Need ($details.source_commit -ceq $sourceCommit -and $details.weights_bundled -eq $false -and
    $details.signed -eq $false -and $details.product_started -eq $false -and (Sha $exe) -ceq $details.executable_sha256) 'Incorrect unsigned artifact.'
$out=Join-Path $scratch 'unsigned-exe-only'
[void][IO.Directory]::CreateDirectory($out)
[IO.File]::Copy($exe,(Join-Path $out 'AuroraFox.exe'),$false)
[IO.File]::Copy($proof,(Join-Path $out 'provenance.json'),$false)
"artifact_dir=$out" >> $env:GITHUB_OUTPUT

"candidate_sha256=$($details.executable_sha256)" >> $env:GITHUB_OUTPUT
