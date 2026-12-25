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
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-r3-compile-only') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit=$head
$baseCommit='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647'
Need ((& git -C $Repo rev-parse "$baseCommit^{tree}").Trim() -ceq '0ee76bb83716b96eede6fc4eeead60d05724e806') 'Wrong exact 1600 base tree.'
$reviewedParent='e7f852f168140748bb656bce6de65ef83a0b8d03'
Need ($reviewedParent -cmatch '^([a-f0-9]{40})$') 'Review binding missing; refuse build.'
$failedCompile='1032be6635028f64eaef53bb1359a195a933032a'
# The previous fast-forward changed code, but the original workflow filters pushes by its own path.
$reviewedRetry='74f2bb134282cd41419015886b36da176fdd4d98'
Need ((& git -C $Repo rev-parse "$reviewedRetry^{tree}").Trim() -ceq 'a886db6b7960fa133a3e764ac5cdecbcf152aa62') 'Wrong reviewed retry tree.'
Need ((& git -C $Repo rev-list --parents -n 1 $reviewedRetry).Trim() -ceq "$reviewedRetry $failedCompile") 'Wrong reviewed retry ancestry.'
$failedSecondCompile='8e7b92cbc23037b4ec319562e806583ecfb38ba5'
Need ((& git -C $Repo rev-parse "$failedSecondCompile^{tree}").Trim() -ceq '1a3b87bd6d9d8757576c06227625b1f068ace95e') 'Wrong exact second failed compile tree.'
Need ((& git -C $Repo rev-parse "$failedSecondCompile^").Trim() -ceq $reviewedRetry) 'Wrong exact retry trigger parent.'
Need ((& git -C $Repo rev-list --parents -n 1 $failedSecondCompile).Trim() -ceq "$failedSecondCompile $reviewedRetry") 'Expected one exact trigger parent.'
$triggerAllowed=@('.github/workflows/trenvoq-1600-windows-hosted-unsigned.yml','build/hosted-1600/provision-and-build.ps1')
$triggerChanged=@(& git -C $Repo diff --no-renames --name-only $reviewedRetry $failedSecondCompile)
Need ($LASTEXITCODE -eq 0 -and $triggerChanged.Count -eq $triggerAllowed.Count -and @(Compare-Object -ReferenceObject ($triggerAllowed | Sort-Object -CaseSensitive) -DifferenceObject ($triggerChanged | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected compile trigger delta.'
Need ((& git -C $Repo rev-list --parents -n 1 $failedCompile).Trim() -ceq "$failedCompile $reviewedParent") 'Wrong reviewed first-compile parent.'
Need ((& git -C $Repo rev-parse "$failedCompile^{tree}").Trim() -ceq '08951047b19e510a2cf098d6eba629c30bcf2b19') 'Wrong exact failed compile tree.'
Need ((& git -C $Repo rev-list --parents -n 1 $reviewedParent).Trim() -ceq "$reviewedParent $baseCommit") 'Expected single exact baseline parent.'
Need ((& git -C $Repo rev-parse "$reviewedParent^{tree}").Trim() -ceq 'ac31cf0951842f9dcec74d858f35cb5a835bc5dc') 'Wrong reviewed R3 source tree.'
$retryAllowed=@('.github/workflows/trenvoq-1600-windows-hosted-unsigned.yml',
    '.github/workflows/voice-acoustic-ci.yml',
    'build/hosted-1600/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1600/provision-and-build.ps1')
$retryChanged=@(& git -C $Repo diff --no-renames --name-only $reviewedParent $failedCompile)
Need ($LASTEXITCODE -eq 0 -and $retryChanged.Count -eq $retryAllowed.Count -and @(Compare-Object -ReferenceObject ($retryAllowed | Sort-Object -CaseSensitive) -DifferenceObject ($retryChanged | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected compile guard delta.'
$sourceAllowed=@('api/settings_overlay.gd',
    'docs/AURORAFOX_ENGINEERING_MEMORY.md',
    'docs/PROJECT_MASTER_LOG.md',
    'evolution_engine/integration/user_control_surface.gd',
    'file_intelligence/file_service.py',
    'file_intelligence/install_files.ps1',
    'file_intelligence/setup_wizard.gd',
    'project.godot',
    'scripts/attachment_manager.gd',
    'scripts/aurora_core_runtime.gd',
    'scripts/computer_overlay.gd',
    'scripts/core_status_coordinator.gd',
    'scripts/file_intelligence_client.gd',
    'scripts/helper_review_draft.gd',
    'scripts/knowledge_base_overlay.gd',
    'scripts/main.gd',
    'scripts/main_compat.gd',
    'scripts/project_access_store.gd',
    'scripts/self_improvement_overlay.gd',
    'scripts/settings_overlay.gd',
    'scripts/settings_resource_labels.gd',
    'scripts/settings_visual_fix.gd',
    'scripts/trenvoq_desktop_layout.gd',
    'scripts/trenvoq_desktop_menu.gd',
    'scripts/trenvoq_module_setup_operation.gd',
    'scripts/trenvoq_module_setup_operation.gd.uid',
    'scripts/trenvoq_persistent_dialog.gd',
    'scripts/trenvoq_window_chrome_preview.gd',
    'scripts/voice_overlay.gd',
    'scripts/voice_overlay_compat.gd',
    'tests/autonomy_panel_real_input.gd',
    'tests/chat_typed_reply_silent_smoke.gd',
    'tests/desktop_caption_startup_smoke.gd',
    'tests/desktop_composer_stop_smoke.gd',
    'tests/desktop_dialog_surface_1601_smoke.gd',
    'tests/desktop_ui_smoke.gd',
    'tests/desktop_violet_smoke.gd',
    'tests/evolution_panel_real_input.gd',
    'tests/file_setup_label_smoke.gd',
    'tests/lazy_file_runtime_smoke.gd',
    'tests/lazy_voice_sidecar_smoke.gd',
    'tests/qa_1601_chat_context_fence.gd',
    'tests/qa_1601_chat_tools_c.gd',
    'tests/settings_1601_evolution_geometry_smoke.gd',
    'tests/settings_1601_improvement_status_smoke.gd',
    'tests/settings_1601_policy_ui_smoke.gd',
    'tests/settings_1601_project_access_smoke.gd',
    'tests/settings_core_readiness_smoke.gd',
    'tests/settings_core_status_r3_fixture.gd',
    'tests/settings_embedded_back_smoke.gd',
    'tests/settings_local_file_check_smoke.gd',
    'tests/settings_ollama_status_smoke.gd',
    'tests/settings_search_smoke.gd',
    'tests/test_xtts_contract.py',
    'tests/tq_settings_1601_inventory.gd',
    'tests/voice_idle_settings_smoke.gd',
    'tests/voice_overlay_consent_smoke.gd',
    'tests/voice_setup_label_smoke.gd',
    'tests/windows_desktop_shortcut_repair_smoke.ps1',
    'update/windows_desktop_shortcut_repair.ps1',
    'voice/install_voice.ps1',
    'voice/python/aurora_voice_server.py',
    'voice/python/processor.py',
    'voice/setup_wizard.gd',
    'voice/speech_queue.gd',
    'voice/voice_bridge.gd',
    'voice/voice_manager.gd',
    'work/work_overlay.gd',
    'work/work_store.gd')
$sourceChanged=@(& git -C $Repo diff --no-renames --name-only $baseCommit $reviewedParent)
Need ($LASTEXITCODE -eq 0 -and $sourceChanged.Count -eq $sourceAllowed.Count -and @(Compare-Object -ReferenceObject ($sourceAllowed | Sort-Object -CaseSensitive) -DifferenceObject ($sourceChanged | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected reviewed R3 source delta.'
# Only the diagnosed lifetime handling, regression assertions, exact-case markers and this binding may change.
$fixAllowed=@('build/hosted-1600/provision-and-build.ps1',
    'scripts/computer_request_guard.gd',
    'tests/owner_1514_request_lifecycle_probe.gd',
    'tests/voice_setup_label_smoke.gd',
    'tests/file_setup_label_smoke.gd')
$fixChanged=@(& git -C $Repo diff --no-renames --name-only $failedCompile $reviewedRetry)
Need ($LASTEXITCODE -eq 0 -and $fixChanged.Count -eq $fixAllowed.Count -and @(Compare-Object -ReferenceObject ($fixAllowed | Sort-Object -CaseSensitive) -DifferenceObject ($fixChanged | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected second compile delta.'
Need ((& git -C $Repo rev-parse "${sourceCommit}:scripts/computer_request_guard.gd").Trim() -ceq '317eeda98900e1df92dea984849c53b878aefd68') 'Wrong reviewed retry blob: scripts/computer_request_guard.gd'
Need ((& git -C $Repo rev-parse "${sourceCommit}:tests/owner_1514_request_lifecycle_probe.gd").Trim() -ceq '0c33522e82cb587dc12c4136fb14fee470f648e5') 'Wrong reviewed retry blob: tests/owner_1514_request_lifecycle_probe.gd'
Need ((& git -C $Repo rev-parse "${sourceCommit}:tests/voice_setup_label_smoke.gd").Trim() -ceq 'ee83c73970121cf994fac4e75dd6381445e3a668') 'Wrong reviewed retry blob: tests/voice_setup_label_smoke.gd'
Need ((& git -C $Repo rev-parse "${sourceCommit}:tests/file_setup_label_smoke.gd").Trim() -ceq '32f68ac0e498b477095ee8a474694b80de2b512f') 'Wrong reviewed retry blob: tests/file_setup_label_smoke.gd'
Need ((& git -C $Repo rev-list --parents -n 1 HEAD).Trim() -ceq "$head $failedSecondCompile") 'Wrong third compile ancestry.'
$thirdAllowed=@('.github/workflows/trenvoq-1600-windows-hosted-unsigned.yml','build/hosted-1600/provision-and-build.ps1','scripts/main.gd','tests/chat_deadline_status_smoke.gd')
$thirdChanged=@(& git -C $Repo diff --no-renames --name-only $failedSecondCompile HEAD)
Need ($LASTEXITCODE -eq 0 -and $thirdChanged.Count -eq $thirdAllowed.Count -and @(Compare-Object -ReferenceObject ($thirdAllowed | Sort-Object -CaseSensitive) -DifferenceObject ($thirdChanged | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected third compile delta.'
Need ((& git -C $Repo rev-parse "${sourceCommit}:scripts/main.gd").Trim() -ceq '82861faff7c85d3971ef32b6e59dc7ade4cd2d0e') 'Wrong reviewed greeting fix.'
Need ((& git -C $Repo rev-parse "${sourceCommit}:tests/chat_deadline_status_smoke.gd").Trim() -ceq '8ad0e085d33137a1c85bb286ec2ee36bddb8b0d7') 'Wrong reviewed greeting regression.'
$allowed=@(($sourceAllowed + $retryAllowed + $fixAllowed + $thirdAllowed) | Sort-Object -CaseSensitive -Unique)
$changed=@(& git -C $Repo diff --no-renames --name-only $baseCommit HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and @(Compare-Object -ReferenceObject ($allowed | Sort-Object -CaseSensitive) -DifferenceObject ($changed | Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected total compile footprint.'
$scratch=Join-Path $env:RUNNER_TEMP ('tq-hosted-inputs-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
$source=Join-Path $scratch 'source'
& git -c core.autocrlf=false -C $Repo worktree add --detach $source $sourceCommit
Need ($LASTEXITCODE -eq 0) 'Could not materialize reviewed source.'
& (Join-Path $source 'tests/version_sync_test.ps1')
$numeric=(Get-Content -LiteralPath (Join-Path $source 'project/version.json') -Raw|ConvertFrom-Json).numeric
Need ($numeric -ceq '1.6.0.0') 'Unexpected canonical candidate version.'
$policyRelative='native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'
$basePolicyPin='2c448cc66a77416de3cb3d676f9328080309e8e9'
$policyPin='2c448cc66a77416de3cb3d676f9328080309e8e9'
Need ((& git -C $Repo rev-parse "${baseCommit}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${reviewedParent}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${sourceCommit}:$policyRelative").Trim() -ceq $policyPin) 'Unexpected literal 1.6 startup-admission blob; refuse build.'
$policyPath=Join-Path $source $policyRelative
Need ((Sha $policyPath) -ceq '54f60c42313b268faa7e06ccbcf73cd3877d6bb3927a7580b5c4be504785e3a5') 'Native startup admission policy changed; refuse build.'
Write-Host 'TRENVOQ_R3_NATIVE_POLICY_LITERAL_VERSION_REVIEWED_COMPILE_ONLY'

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
