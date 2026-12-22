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
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1513-hosted-unsigned') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit=$head
$baseCommit='0ac4a2dfbad091c3357abe7515a7dc7429b5c437'
& git -C $Repo merge-base --is-ancestor $baseCommit HEAD
Need ($LASTEXITCODE -eq 0) 'Missing reviewed source ancestor.'
$allowed=@('.github/workflows/trenvoq-1513-windows-hosted-unsigned.yml',
    'build/hosted-1513/.gitattributes',
    'build/hosted-1513/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1513/ordinary_bridge_resource.cs',
    'build/hosted-1513/packages.win-x64.sha256',
    'build/hosted-1513/provision-and-build.ps1',
    'export_presets.cfg',
    'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h',
    'project.godot',
    'project/version.json',
    'scripts/trenvoq_desktop_layout.gd',
    'scripts/trenvoq_window_chrome_preview.gd',
    'tests/desktop_caption_startup_smoke.gd',
    'tests/ordinary_prior_startup_policy_smoke.cpp',
    'tests/windows_component_apply_job_smoke.ps1',
    'tests/windows_component_previous_smoke.gd',
    'tests/windows_component_retry_guard_smoke.ps1',
    'tests/windows_latest_manual_fallback_smoke.gd',
    'update/manifest.template.json',
    'update/update_manager.gd',
    'update/windows_component_apply_job.ps1',
    'update/windows_component_previous.gd',
    'update/windows_component_replace.ps1')
$changed=@(& git -C $Repo diff --no-renames --name-only $baseCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and
    @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Workflow branch differs from the reviewed version/UI/startup/build footprint.'
$expectedBlobs=[ordered]@{
  'build/hosted-1513/.gitattributes'='c5e65396703a7c4eb6b28f8ee9e2a48e2ae19d81'
  'build/hosted-1513/build_windows_hosted_unsigned_candidate.ps1'='65e24fd894880ca402bb5021c8965262e37a24dd'
  'build/hosted-1513/ordinary_bridge_resource.cs'='6faee05ed0a3e1be00c92cf2c532913b60bdb57a'
  'build/hosted-1513/packages.win-x64.sha256'='3c3060642b6119efe48f55ee85b7482d6b2ff8fb'
  'export_presets.cfg'='0eed1b57766e168c09f610dc097abb7908dc5466'
  'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'='24f7c73516528e44c65f789738dd28546bcfad6f'
  'project.godot'='a7a0532805d6c93766244dd4e2c2f87a47944c56'
  'project/version.json'='678c8e130ff5801cb743bae24499cb200575b073'
  'scripts/trenvoq_desktop_layout.gd'='98f2fedc0236b03cd5233c621c7e124dd9b837f2'
  'scripts/trenvoq_window_chrome_preview.gd'='76000b7c21bbd12604ecae80e79cba004686f1a9'
  'tests/desktop_caption_startup_smoke.gd'='b646c61595ac81c986db893368a8d35918fb16cc'
  'tests/ordinary_prior_startup_policy_smoke.cpp'='3a33aa511f3fddff44d978a62e4f2dd5f7b2e980'
  'tests/windows_component_apply_job_smoke.ps1'='69da25153042cbf41b46408c6a5abc86fc392a30'
  'tests/windows_component_previous_smoke.gd'='6148d66c95dc038a187139754e154396fff523b8'
  'tests/windows_component_retry_guard_smoke.ps1'='7cfe134cd18d27cda2f4ff17a13934df23250720'
  'tests/windows_latest_manual_fallback_smoke.gd'='78a1481e82549ff2ec3b5d649757949c50a75fb9'
  'update/manifest.template.json'='fc9f9504a8b967d84c1fc1241f09a99c3d613dab'
  'update/update_manager.gd'='ed063a7087b881dc637216e99fdc6b6dc0e524f9'
  'update/windows_component_apply_job.ps1'='0a7dc26e598f3ca71e036c81d3e386a76173cc0c'
  'update/windows_component_previous.gd'='276c16e28ddea11e2d7bbb7bb46bd3e0b1fdabd2'
  'update/windows_component_replace.ps1'='41d71cc34d419af6441d6c767207f285c476e723'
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
