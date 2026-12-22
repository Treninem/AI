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
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1512-hosted-unsigned') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit=$head
$baseCommit='fd3d872496a5f4ca8d0e8ffd7e3f03e6e8622315'
& git -C $Repo merge-base --is-ancestor $baseCommit HEAD
Need ($LASTEXITCODE -eq 0) 'Missing reviewed source ancestor.'
$allowed=@('.github/workflows/trenvoq-1512-windows-hosted-unsigned.yml',
    'assets/ui/trenvoq_kit/sidebar_update_download.svg',
    'build/hosted-1512/.gitattributes',
    'build/hosted-1512/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1512/ordinary_bridge_resource.cs',
    'build/hosted-1512/packages.win-x64.sha256',
    'build/hosted-1512/provision-and-build.ps1',
    'build/maintenance1512/maintenance.iss',
    'export_presets.cfg',
    'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h',
    'project.godot',
    'project/version.json',
    'scripts/trenvoq_desktop_layout.gd',
    'tests/ordinary_prior_startup_policy_smoke.cpp',
    'tests/sidebar_update_icon_smoke.gd',
    'update/manifest.template.json')
$changed=@(& git -C $Repo diff --no-renames --name-only $baseCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and
    @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Workflow branch differs from the reviewed version/UI/startup/build footprint.'
$expectedBlobs=[ordered]@{
  'assets/ui/trenvoq_kit/sidebar_update_download.svg'='3f9d4a0dbc1b82f48d4ae022379c4cfce5fa5cf0'
  'build/hosted-1512/.gitattributes'='c5e65396703a7c4eb6b28f8ee9e2a48e2ae19d81'
  'build/hosted-1512/build_windows_hosted_unsigned_candidate.ps1'='cd3fdae5efddcd63dd4688164fad6b22170d8558'
  'build/hosted-1512/ordinary_bridge_resource.cs'='bda92398a9ecb6273fd889c2b7c858b8d0a27897'
  'build/hosted-1512/packages.win-x64.sha256'='3c3060642b6119efe48f55ee85b7482d6b2ff8fb'
  'build/maintenance1512/maintenance.iss'='bcbd19993f5523b9b4c84c2e4e01763186e63db6'
  'export_presets.cfg'='c7f4cefd0af6289bd62ca71b6d17c9b32a79f67f'
  'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'='3f5707ff9c84d3a53787e9db871d43c3d355fa81'
  'project.godot'='a01b912679467d862af4b9a1942b650b679ee8d7'
  'project/version.json'='bc230ffc1052d326cb571bea11945710b8dbbab8'
  'scripts/trenvoq_desktop_layout.gd'='8ea1dee7c84fcae5bf2f10e1be9c018219834f4b'
  'tests/ordinary_prior_startup_policy_smoke.cpp'='cc2e5dc38f97c16fe4cf997598c95807e6e2c088'
  'tests/sidebar_update_icon_smoke.gd'='e70c716ef9b6e89d5f2cfec27a466a343211e2a8'
  'update/manifest.template.json'='21256b666e67c477c5a38efefeb3301f45b6392c'
}
foreach ($file in $expectedBlobs.Keys) {
    $blob=(& git -C $Repo rev-parse ('HEAD:'+$file)).Trim()
    Need ($LASTEXITCODE -eq 0 -and $blob -ceq $expectedBlobs[$file]) ('Unexpected reviewed source blob: '+$file)
}
$scratch=Join-Path $env:RUNNER_TEMP ('tq-hosted-inputs-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$source=Join-Path $scratch 'source'
& git -C $Repo worktree add --detach $source $sourceCommit
Need ($LASTEXITCODE -eq 0) 'Could not materialize reviewed source.'
& (Join-Path $source 'tests/version_sync_test.ps1')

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
