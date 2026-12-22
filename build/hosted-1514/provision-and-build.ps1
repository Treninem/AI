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
    'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h',
    'tests/ordinary_prior_startup_policy_smoke.cpp',
    'export_presets.cfg',
    'project.godot',
    'project/version.json',
    'scripts/chat_store.gd',
    'scripts/computer_client.gd',
    'scripts/computer_request_guard.gd',
    'scripts/main.gd',
    'scripts/main_compat.gd',
    'scripts/settings_overlay.gd',
    'scripts/trenvoq_desktop_layout.gd',
    'scripts/trenvoq_desktop_menu.gd',
    'tests/autonomy_panel_real_input.gd',
    'tests/chat_deadline_status_smoke.gd',
    'tests/desktop_branding_smoke.gd',
    'tests/desktop_message_actions_smoke.gd',
    'tests/desktop_responsive_window_smoke.gd',
    'tests/desktop_violet_smoke.gd',
    'tests/feedback_owner_correction_smoke.gd',
    'tests/owner_1514_broad_edge_probe.gd',
    'tests/owner_1514_eighth_pass_probe.gd',
    'tests/owner_1514_eleventh_pass_probe.gd',
    'tests/owner_1514_fifth_pass_probe.gd',
    'tests/owner_1514_fourth_pass_probe.gd',
    'tests/owner_1514_minimum_window_probe.gd',
    'tests/owner_1514_ninth_pass_probe.gd',
    'tests/owner_1514_request_lifecycle_probe.gd',
    'tests/owner_1514_resilience_probe.gd',
    'tests/owner_1514_second_pass_probe.gd',
    'tests/owner_1514_seventh_pass_probe.gd',
    'tests/owner_1514_sixth_pass_probe.gd',
    'tests/owner_1514_storage_concurrency_probe.gd',
    'tests/owner_1514_tenth_pass_probe.gd',
    'tests/owner_1514_third_broad_probe.gd',
    'tests/owner_1514_third_pass_probe.gd',
    'tests/owner_1514_ui_regression.gd',
    'tests/owner_1514_visual_capture.gd',
    'tests/owner_1514_visual_review_probe.gd',
    'tests/owner_1514_status_scope_probe.gd',
    'tests/trenvoq_chat_edge_scrollbar_smoke.gd',
    'tests/trenvoq_message_text_selection_smoke.gd',
    'tests/trenvoq_native_layout_validation_smoke.gd',
    'update/manifest.template.json',
    'update/update_manager.gd',
    'update/update_overlay.gd',
    'work/work_manager.gd')
$changed=@(& git -C $Repo diff --no-renames --name-only $baseCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and
    @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Workflow branch differs from the reviewed version/UI/startup/build footprint.'
$expectedBlobs=[ordered]@{
  'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'='8b4240f3684763703f4d6426eb4da5f1f1a2dd9d'
  'tests/ordinary_prior_startup_policy_smoke.cpp'='64ade008ffd9607d48499231c09fc821ad073289'
  'api/settings_overlay.gd'='880095ba378d35d940e0df819e5c81e820c23574'
  'build/hosted-1514/.gitattributes'='c5e65396703a7c4eb6b28f8ee9e2a48e2ae19d81'
  'build/hosted-1514/build_windows_hosted_unsigned_candidate.ps1'='e6608599915a8e335512c44ff9cb8e8b5f962082'
  'build/hosted-1514/ordinary_bridge_resource.cs'='db0f6504bab93bcd403f41db044961a89879a648'
  'build/hosted-1514/packages.win-x64.sha256'='3c3060642b6119efe48f55ee85b7482d6b2ff8fb'
  'docs/maintenance/TRENVOQ_1.5.1.4_UI_AUDIT.md'='9fbae9d3ef13b19b487465f7ea6d1c9df1731458'
  'export_presets.cfg'='ed7d88ba788f3886559b24289be964ab2a709f3c'
  'project.godot'='4ced935e643a162e679cac2514bcf524f625084e'
  'project/version.json'='6ab8a2289b99d72aed1ab2a0abb3b44b0ef60462'
  'scripts/chat_store.gd'='d9a7277a6a879530e9f6301ffed0dc177e826b0d'
  'scripts/computer_client.gd'='8fa1f38e52ee3ec6831c8bc2fcb4dca1e0968fe1'
  'scripts/computer_request_guard.gd'='6e1be7fae85a97db6214d6285ecc0f4c69f7a80b'
  'scripts/main.gd'='ff15c88a6611d3f47414b0eba321b80ce37a3622'
  'scripts/main_compat.gd'='2a240de0756c0047bdd089c932651cb7176fcfe3'
  'scripts/settings_overlay.gd'='0d91afc155122da2366058ea855c9df760035ecc'
  'scripts/trenvoq_desktop_layout.gd'='cd481d0ca022dce49294a68acb9f985a3a657f67'
  'scripts/trenvoq_desktop_menu.gd'='590b3e2a77d8d6331efa99b9263e286c9157d2e2'
  'tests/autonomy_panel_real_input.gd'='00e0181e17913c2dab24baec441379ea8d8eb1ac'
  'tests/chat_deadline_status_smoke.gd'='1b0f5295de2c3b350097f9e601460c31b45cdf45'
  'tests/desktop_branding_smoke.gd'='bbf47b1051b9b3e613416e439770f1b163326aaa'
  'tests/desktop_message_actions_smoke.gd'='07db479f998ba9109625329b63f23631563b94c8'
  'tests/desktop_responsive_window_smoke.gd'='c9e60448a16fb2d1bc6df7a898f24def284ea9bb'
  'tests/desktop_violet_smoke.gd'='4564a5b586c2f492d15ee2707553bef9b390b076'
  'tests/feedback_owner_correction_smoke.gd'='60da631f63c6a95eb5f75c0c21e2a1e73319e362'
  'tests/owner_1514_broad_edge_probe.gd'='b5299ef8e3124e31c4c622271329e9c8c2643654'
  'tests/owner_1514_eighth_pass_probe.gd'='d15e041373c485dba769f63d5571a165e07b4899'
  'tests/owner_1514_eleventh_pass_probe.gd'='09aa059765dac2373ef2a90f3f485a1b8602caf7'
  'tests/owner_1514_fifth_pass_probe.gd'='61c045fa787bc0eac04e2358db4811f77093b246'
  'tests/owner_1514_fourth_pass_probe.gd'='bc5c2416c754cca969312660773f9a298cff8fec'
  'tests/owner_1514_minimum_window_probe.gd'='c309ea4b71675d947bf227d2f1493aecae00c9ae'
  'tests/owner_1514_ninth_pass_probe.gd'='5c4994f3726354a6d1a9ea66916075cb92cf68a1'
  'tests/owner_1514_request_lifecycle_probe.gd'='75b011a2ea174e3f06a1a0cb61cbe83b36b48e38'
  'tests/owner_1514_resilience_probe.gd'='0bf835623127d8cb99ba1e6ce35600a39ee2047b'
  'tests/owner_1514_second_pass_probe.gd'='7b61fd0a98245ee0f1a755368ba9b3734c9bc9c2'
  'tests/owner_1514_seventh_pass_probe.gd'='cfb1376c1e4cd7b8c68a883892ec49218ad2f08b'
  'tests/owner_1514_sixth_pass_probe.gd'='44feadda03a3fe33d26ce26343bbca5fc7bfc0f9'
  'tests/owner_1514_storage_concurrency_probe.gd'='827c0953e6c1a081ac66b33c4e3443e01c66718e'
  'tests/owner_1514_tenth_pass_probe.gd'='b463fd99248dc90193100350499e6eeae1d8fadb'
  'tests/owner_1514_third_broad_probe.gd'='375b14c82c773eb566b57459e2e2f268e09e18a0'
  'tests/owner_1514_third_pass_probe.gd'='d3ef3b2d22b42796673305d103cae44698fe27c8'
  'tests/owner_1514_ui_regression.gd'='7e81a42b1d7b936d0aa03d2fc797d919e07e9889'
  'tests/owner_1514_visual_capture.gd'='3b1488325be817fe14bf0ed59247ef898195f248'
  'tests/owner_1514_status_scope_probe.gd'='16662137516a5b7a8031f3f4e2aa008532818a2f'
  'tests/owner_1514_visual_review_probe.gd'='b668b4f1d21f29ac826f8c0f7be72e9ae8cbe551'
  'tests/trenvoq_chat_edge_scrollbar_smoke.gd'='1bebe6ad7a19e09bd546b2fc81e8d6f4d2cd0dcf'
  'tests/trenvoq_message_text_selection_smoke.gd'='9b77d0e19e665b9e603822a94f19b4141425565e'
  'tests/trenvoq_native_layout_validation_smoke.gd'='c032692f25cf65be5c2a39770d2b138acf8af7ef'
  'update/manifest.template.json'='d2839b44008bcb59adf5885c5a56d2af7f73698b'
  'update/update_manager.gd'='20c851c5430a385215d3621908ea35e5d446950a'
  'update/update_overlay.gd'='5111063534ebdc1fc167e52d3f1a38424bbceb31'
  'work/work_manager.gd'='d6d173c1df84d341b7d4276548178a048eb371b5'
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
$numeric=(Get-Content -LiteralPath (Join-Path $source 'project/version.json') -Raw|ConvertFrom-Json).numeric
Need ($numeric -ceq '1.5.1.4') 'Unexpected canonical current release version.'
$policy=[IO.File]::ReadAllText((Join-Path $source 'native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'))
$expectedAdmission='if(version=="'+$numeric+'"&&presence_only&&!supplied_owner)return VersionScope::clean_legacy_1514;'
Need ($policy.Contains($expectedAdmission)) 'Native version startup admission missing; refuse native compilation.'
Write-Host 'TRENVOQ_CANONICAL_NATIVE_ADMISSION_PREFLIGHT_OK'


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
