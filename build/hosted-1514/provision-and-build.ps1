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
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1514-hosted-unsigned') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit=$head
$baseCommit='b90093b4a0d9baf1948f8118933c06842e2ff5ea'
& git -C $Repo merge-base --is-ancestor $baseCommit HEAD
Need ($LASTEXITCODE -eq 0) 'Missing reviewed source ancestor.'
$allowed=@('.github/workflows/trenvoq-1514-windows-hosted-unsigned.yml',
    'api/settings_overlay.gd',
    'build/hosted-1514/.gitattributes',
    'build/hosted-1514/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1514/ordinary_bridge_resource.cs',
    'build/hosted-1514/packages.win-x64.sha256',
    'build/hosted-1514/provision-and-build.ps1',
    'docs/maintenance/TRENVOQ_1.5.1.4_UI_AUDIT.md',
    'export_presets.cfg',
    'project.godot',
    'project/version.json',
    'scripts/chat_store.gd',
    'scripts/main.gd',
    'scripts/main_compat.gd',
    'scripts/settings_overlay.gd',
    'scripts/trenvoq_desktop_layout.gd',
    'scripts/trenvoq_desktop_menu.gd',
    'tests/desktop_message_actions_smoke.gd',
    'tests/owner_1514_second_pass_probe.gd',
    'tests/owner_1514_third_pass_probe.gd',
    'tests/owner_1514_ui_regression.gd',
    'tests/owner_1514_visual_capture.gd',
    'update/manifest.template.json',
    'update/update_overlay.gd')
$changed=@(& git -C $Repo diff --no-renames --name-only $baseCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and
    @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Workflow branch differs from the reviewed version/UI/startup/build footprint.'
$expectedBlobs=[ordered]@{
  'api/settings_overlay.gd'='880095ba378d35d940e0df819e5c81e820c23574'
  'build/hosted-1514/.gitattributes'='c5e65396703a7c4eb6b28f8ee9e2a48e2ae19d81'
  'build/hosted-1514/build_windows_hosted_unsigned_candidate.ps1'='98c6c4b9866973bcd2a281e61649eac16ce1e344'
  'build/hosted-1514/ordinary_bridge_resource.cs'='db0f6504bab93bcd403f41db044961a89879a648'
  'build/hosted-1514/packages.win-x64.sha256'='3c3060642b6119efe48f55ee85b7482d6b2ff8fb'
  'docs/maintenance/TRENVOQ_1.5.1.4_UI_AUDIT.md'='e02919866861776b0785a4bae58a54742c047cc0'
  'export_presets.cfg'='ed7d88ba788f3886559b24289be964ab2a709f3c'
  'project.godot'='4ced935e643a162e679cac2514bcf524f625084e'
  'project/version.json'='6ab8a2289b99d72aed1ab2a0abb3b44b0ef60462'
  'scripts/chat_store.gd'='7ad9b628602f16a08c29202abea057327931c528'
  'scripts/main.gd'='c92efedbaf6888e1c1afc33b9c639cfb963f745e'
  'scripts/main_compat.gd'='87ecaff853960e0e288f7344c3fe33fb918b625b'
  'scripts/settings_overlay.gd'='86b7096f23e49830f5b9e92b95dd7b516838fefe'
  'scripts/trenvoq_desktop_layout.gd'='886da0ea83b13d6ff40c53a19d12e7e4a759c17c'
  'scripts/trenvoq_desktop_menu.gd'='1da60ed82be0d284731123eb227c55312eec84f3'
  'tests/desktop_message_actions_smoke.gd'='07db479f998ba9109625329b63f23631563b94c8'
  'tests/owner_1514_second_pass_probe.gd'='650ac8da8935913c055b96a317f3bc1a9cb56cbc'
  'tests/owner_1514_third_pass_probe.gd'='4e48ea93c33f0f43adc59f15c1d0c39a9036a19d'
  'tests/owner_1514_ui_regression.gd'='d341b4eb59d1018c23a665ac6a594b7e54785079'
  'tests/owner_1514_visual_capture.gd'='3fd7ccd36a47b8740a1084793126f910d8bb940b'
  'update/manifest.template.json'='d2839b44008bcb59adf5885c5a56d2af7f73698b'
  'update/update_overlay.gd'='b6d77bd97c8252125ad8cb04f05cf9362428966b'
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
