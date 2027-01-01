# Exact GitHub-hosted unsigned Windows EXE; no weights, signing, upload or product launch.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Repo,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{40}$')][string]$ProductCommit,
    [Parameter(Mandatory=$true)][string]$GodotSource,
    [Parameter(Mandatory=$true)][string]$EditorZip,
    [Parameter(Mandatory=$true)][string]$Python,
    [Parameter(Mandatory=$true)][string]$Dotnet,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{64}$')][string]$DotnetSha256,
    [Parameter(Mandatory=$true)][string]$PackageFeed,
    [Parameter(Mandatory=$true)][string]$PackageInventory,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{64}$')][string]$PackageInventorySha256,
    [Parameter(Mandatory=$true)][string]$AngleRoot,
    [Parameter(Mandatory=$true)][string]$AccessKitRoot,
    [ValidateRange(1,12)][int]$Jobs=4
)
$ErrorActionPreference='Stop'
$Exact=$ProductCommit
$ApprovedOrdinaryMethods=@('append_managed_part','begin_managed_cache','close_managed_cache','confirm_ordinary_offer_custody','finish_managed_part','managed_part_offset','managed_update_ready','probe_ordinary_root_no_selector','owned_generation_core_asset_path','owned_generation_startup_state','preview_signed_ordinary_offer','report_owned_generation_main_health','run_owned_candidate_probation','scan_managed_install','verify_release_signature')
$Godot='a13da4feb8d8aefc283c3763d33a2f170a18d541'
$EditorSha='c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
function Need([bool]$ok,[string]$reason) { if (-not $ok) { throw $reason } }
function Sha([string]$p) { return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
function RequireHostedBuild {
    Need ($env:CI -ceq 'true' -and $env:GITHUB_ACTIONS -ceq 'true' -and
          $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and
          $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1602-native-qualification' -and
          $env:GITHUB_EVENT_NAME -ceq 'push') 'Requires exact unsigned hosted Windows build job.'
    foreach ($secretName in @('AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64','AURORA_ANDROID_KEYSTORE_BASE64','GH_TOKEN','GITHUB_TOKEN')) {
        Need (![Environment]::GetEnvironmentVariable($secretName,'Process')) 'Credentials prohibited in hosted compiler process.'
    }
}
function Get-ExactOrdinaryMethods([string]$Source,[string[]]$Expected) {
    $ordinary=[regex]::Matches($Source,'(?ms)^class TrenvoqWindowsManagedNative : public Object \{\r?\n(.*?)^\};\r?\n(?=\r?\nstatic TrenvoqWindowsManagedNative \*managed_native = nullptr;)')
    Need ($ordinary.Count -eq 1) 'Missing unique ordinary native registration class.'
    $actual=@([regex]::Matches($ordinary[0].Groups[1].Value,'ClassDB::bind_method\(\s*D_METHOD\(\s*"([a-z0-9_]+)"') |
        ForEach-Object {$_.Groups[1].Value})
    $sorted=@($actual | Sort-Object -CaseSensitive -Unique)
    $known=@($Expected | Sort-Object -CaseSensitive -Unique)
    Need ($Expected.Count -eq 15 -and $known.Count -eq 15 -and $actual.Count -eq 15 -and
          $sorted.Count -eq 15 -and ($sorted -join ",") -ceq ($known -join ",")) 'Exact ordinary 15-method native source ABI differs.'
    return ,$sorted
}
function Get-FixedOrdinaryVersion([Diagnostics.FileVersionInfo]$Info) {
    return [Version]::new($Info.FileMajorPart,$Info.FileMinorPart,$Info.FileBuildPart,$Info.FilePrivatePart)
}
function Write-CompilerFailure([string]$Stdout,[string]$Stderr) {
    $rows=@(($Stdout+[Environment]::NewLine+$Stderr) -split '\r?\n')
    $primary='(?i)(?:\b(?:fatal\s+)?error\s+(?:C|LNK|D|RC|MSB)[0-9]+\b|(?:^|\s)(?:fatal\s+)?error\s*:|\b(?:AccessDenied|ModuleNotFoundError)\b)'
    $indexes=@(for ($i=0;$i -lt $rows.Count;$i++) {if($rows[$i] -match $primary){$i}})
    $assertions=@(for ($i=0;$i -lt $rows.Count;$i++) {if($rows[$i] -match '^FAIL '){$i}})
    if($assertions.Count -gt 0){$indexes=$assertions}
    if ($indexes.Count -gt 0) {
        $first=[int]$indexes[0]
        $begin=[Math]::Max(0,$first-2)
        $end=[Math]::Min($rows.Count-1,$first+7)
    } else {
        $begin=[Math]::Max(0,$rows.Count-20)
        $end=$rows.Count-1
    }
    Write-Host 'Bounded diagnostic excerpt from the failed test or compiler invocation:'
    for ($i=$begin;$i -le $end;$i++){
        $line=[regex]::Replace($rows[$i],'[\x00-\x1f\x7f-\x9f]',' ')
        if($line -match '(?i)authorization|password|private[_ -]?key|gh[pousr]_|github_pat_|access[_ -]?token'){$line='[credential-like line withheld]'}
        if($line.Length -gt 600){$line=$line.Substring(0,600)+'...'}
        Write-Host ('[compiler] '+$line)
    }
}
function Invoke-Bounded([string]$Exe,[string[]]$Arguments,[string]$Cwd,[string]$Log,[int]$seconds,[string]$Profile='', [int]$ExpectedExit=0) {
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$Exe; $psi.WorkingDirectory=$Cwd; $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    foreach($a in $Arguments){$psi.ArgumentList.Add($a)}
    if($Profile) {
        $null=[IO.Directory]::CreateDirectory($Profile)
        foreach($key in @('APPDATA','LOCALAPPDATA','TEMP','TMP','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_CONFIG_HOME')) {
            $psi.Environment[$key]=$Profile
        }
    }
    $p=[Diagnostics.Process]::Start($psi)
    try{
        $o=$p.StandardOutput.ReadToEndAsync()
        $e=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit($seconds*1000)) { $p.Kill($true); $null=$p.WaitForExit(3000); throw "Timed out: $Log" }
        $stdout=$o.GetAwaiter().GetResult()
        $stderr=$e.GetAwaiter().GetResult()
        [IO.File]::WriteAllText($Log,$stdout+[Environment]::NewLine+$stderr)
        if ($p.ExitCode -ne $ExpectedExit) {
            Write-CompilerFailure $stdout $stderr
        }
        Need ($p.ExitCode -eq $ExpectedExit) "Exit $($p.ExitCode): $Log"
        return @{pid=$p.Id;stdout=$stdout;stderr=$stderr}
    } finally { $p.Dispose() }
}
function Archive-Exact([string]$From,[string]$Sha,[string]$Zip,[string]$To) {
    # Never fetch a missing promisor blob or use a remote. The VM also has
    # pull no Git objects over the network. A complete immutable local checkout is required.
    Need ($env:GIT_NO_LAZY_FETCH -eq '1' -and $env:GIT_TERMINAL_PROMPT -eq '0') 'Local Git guards absent.'
    $head=(& git -C $From rev-parse HEAD).Trim()
    Need ($LASTEXITCODE -eq 0 -and $head -ceq $Sha) "Wrong source HEAD: $From"
    # Do not let a Windows runner change LF source bytes during git archive.
    & git -C $From -c core.autocrlf=false -c core.eol=lf archive --format=zip -o $Zip $Sha
    Need ($LASTEXITCODE -eq 0) "Archive failed: $From"
    Expand-Archive -LiteralPath $Zip -DestinationPath $To
}
function Use-ReleaseTemplate([string]$Preset,[string]$Template) {
    $raw=[IO.File]::ReadAllText($Preset)
    $windows=[regex]::new('(?ms)^\[preset\.0\]\s*\r?\n.*?(?=^\[preset\.1\]|\z)')
    Need ($windows.Matches($raw).Count -eq 1) 'Ambiguous Windows preset.'
    $m=$windows.Match($raw)
    Need (!$Template.Contains('"') -and !$Template.Contains([char]13) -and !$Template.Contains([char]10)) 'Unsafe template path.'
    foreach($setting in @('platform="Windows Desktop"','custom_features=""','binary_format/embed_pck=true','binary_format/architecture="x86_64"','codesign/enable=false')) {
        Need ($m.Value.Contains($setting)) "Unsafe Windows build setting: $setting"
    }
    $slot=[regex]::new('(?m)^custom_template/release=""(?=\r?$)')
    Need ($slot.Matches($m.Value).Count -eq 1) 'Expected sole empty Windows custom release template.'
    $value='custom_template/release="'+$Template.Replace('\','/')+'"'
    $edit=$slot.Replace($m.Value,{param($x)$value},1)
    $featureSlot=[regex]::new('(?m)^custom_features=""(?=\r?$)')
    Need ($featureSlot.Matches($edit).Count -eq 1) "Expected exactly one empty Windows custom feature slot."
    $edit=$featureSlot.Replace($edit,'custom_features="trenvoq_component_candidate"',1)
    foreach($setting in @('application/file_version','application/product_version','application/modify_resources')) {
        Need ($edit -cnotmatch ('(?m)^'+[regex]::Escape($setting)+'=')) "Unexpected preexisting Win32 resource setting: $setting"
    }
    $edit=$edit.TrimEnd()+[Environment]::NewLine+'application/modify_resources=false'+[Environment]::NewLine+[Environment]::NewLine
    [IO.File]::WriteAllText($Preset,$raw.Substring(0,$m.Index)+$edit+$raw.Substring($m.Index+$m.Length),[Text.UTF8Encoding]::new($false))
}

Need ($IsWindows -and $env:OS -eq 'Windows_NT' -and $PSVersionTable.PSVersion.Major -ge 7 -and [Environment]::Is64BitProcess -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64') 'Requires pwsh x64 on disposable Windows.'
RequireHostedBuild
foreach($name in @('SCONSFLAGS','SCONS_LIB_DIR','CL','_CL_','CFLAGS','CXXFLAGS','LDFLAGS','CPPFLAGS','GODOT_SCONS_CACHE','PYTHONPATH','PYTHONHOME')) {
    if ([Environment]::GetEnvironmentVariable($name,'Process')) { throw "Refusing pre-existing build override: $name" }
}
Need (@(Get-ChildItem Env: | Where-Object { $_.Name -match '^(TRENVOQ_|AURORAFOX_INSTALLED_SMOKE_MODE)' }).Count -eq 0) 'Refusing fixture or runtime overrides.'
Need ((Sha $EditorZip) -ceq $EditorSha) 'Wrong offline editor archive.'
$guard=(& $Python -I -c 'import sys,SCons; print(str(sys.version_info.major)+"."+str(sys.version_info.minor)+"/"+SCons.__version__)').Trim()
Need ($LASTEXITCODE -eq 0 -and $guard -ceq '3.12/4.9.1') 'Expected preloaded offline Python 3.12 and SCons 4.9.1.'
Need ($env:RUNNER_TEMP -and [IO.Path]::IsPathFullyQualified($env:RUNNER_TEMP) -and [IO.Directory]::Exists($env:RUNNER_TEMP)) 'Exact disposable runner scratch is required.'
$root=Join-Path $env:RUNNER_TEMP ('tq-release-local-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3720_FULL_BUILD_ROOT=$root"
$engine=Join-Path $root 'engine'
$app=Join-Path $root 'app'
$editorRoot=Join-Path $root 'editor'
$logs=Join-Path $root 'logs'
$drop=Join-Path $root 'unsigned-review'
$null=[IO.Directory]::CreateDirectory($logs)
$null=[IO.Directory]::CreateDirectory($drop)
$noFetch=$env:GIT_NO_LAZY_FETCH; $noPrompt=$env:GIT_TERMINAL_PROMPT
try {
    $env:GIT_NO_LAZY_FETCH='1'; $env:GIT_TERMINAL_PROMPT='0'
    Archive-Exact $Repo $Exact (Join-Path $root 'app.zip') $app
    Archive-Exact $GodotSource $Godot (Join-Path $root 'engine.zip') $engine
} finally {
    $env:GIT_NO_LAZY_FETCH=$noFetch; $env:GIT_TERMINAL_PROMPT=$noPrompt
}
Expand-Archive -LiteralPath $EditorZip -DestinationPath $editorRoot
$editors=@(Get-ChildItem -LiteralPath $editorRoot -Recurse -Filter '*_console.exe')
Need ($editors.Count -eq 1) 'Missing unambiguous pinned Godot console editor.'
$editor=$editors[0].FullName
Need ((& $editor --version) -cmatch '^4\.7\.1\.stable\.official\.a13da4feb$') 'Wrong official editor version.'
$project=Join-Path $app 'project.godot'
$sourceTree=(& git -C $Repo rev-parse "${Exact}^{tree}").Trim()
Need ($LASTEXITCODE -eq 0 -and $sourceTree -cmatch '\A[0-9a-f]{40}\z') 'Wrong exact composite source tree.'
$sourceProjectSha=Sha $project
$config=[IO.File]::ReadAllText($project)
Need ($config -cmatch '(?m)^config/version="1\.6\.0\.2"\r?$' -and
      $config -cmatch '(?m)^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"\r?$' -and
      $config -cmatch '(?m)^renderer/rendering_method="gl_compatibility"\r?$' -and
      $config -cnotmatch 'TrenvoqFixture|StaticProductProviderProbe|EmbeddedDispatcherProbe') 'Wrong or fixture-mutated application config.'
$null=Invoke-Bounded $editor @('--headless','--path',$app,'--editor','--import','--quit') $app (Join-Path $logs 'app-import.log') 900 (Join-Path $root 'editor-profile')
$caption=Invoke-Bounded $editor @('--headless','--path',$app,'--script','tests/desktop_caption_startup_smoke.gd') $app (Join-Path $logs 'caption-startup.log') 120 (Join-Path $root 'caption-profile')
Need ($caption.stdout.Contains('TRENVOQ_CAPTION_STARTUP_SMOKE_OK')) 'Candidate caption startup smoke failed.'
Write-Host 'TRENVOQ_1602_CAPTION_STARTUP_HEADLESS_OK'

$icon=Invoke-Bounded $editor @('--headless','--path',$app,'--script','tests/sidebar_update_icon_smoke.gd') $app (Join-Path $logs 'sidebar-icon.log') 90 (Join-Path $root 'editor-profile')
Need ($icon.stdout.Contains('TRENVOQ_WINDOWS_DOWNLOAD_ICON_BUTTON_OK')) 'Actual sidebar download icon proof missing.'
Write-Host 'TRENVOQ_WINDOWS_DOWNLOAD_ICON_BUTTON_OK'
$progress=Invoke-Bounded $editor @('--headless','--path',$app,'--script','tests/sidebar_update_progress_smoke.gd') $app (Join-Path $logs 'sidebar-progress.log') 90 (Join-Path $root 'editor-profile')
Need ($progress.stdout -match 'TRENVOQ_SIDEBAR_ACTUAL_BYTES_PROGRESS_OK') 'Measured sidebar progress smoke failed.'
Write-Host 'TRENVOQ_SIDEBAR_ACTUAL_BYTES_PROGRESS_OK'
$network=Invoke-Bounded $Python @((Join-Path $app 'tests/run_updater_network_resume_smoke.py'),'--godot',$editor) $app (Join-Path $logs 'sidebar-network-resume.log') 90 (Join-Path $root 'network-profile')
Need ($network.stdout -match 'TRENVOQ_UPDATE_NETWORK_RESUME_OK') 'Accepted byte/resume transport smoke failed.'
Write-Host 'TRENVOQ_UPDATE_NETWORK_RESUME_OK'

$gates=[ordered]@{
  'tests/windows_component_previous_smoke.gd'='WINDOWS_COMPONENT_PREVIOUS_SIGNED_INTENT_OK'
  'tests/windows_component_direct_latest_smoke.gd'='WINDOWS_COMPONENT_DIRECT_LATEST_OK'
  'tests/windows_latest_manual_fallback_smoke.gd'='TRENVOQ_WINDOWS_LATEST_MANUAL_FALLBACK_OK'
  'tests/voice_setup_label_smoke.gd'='TRENVOQ_VOICE_LABELS_OK'
  'tests/file_setup_label_smoke.gd'='TRENVOQ_FILE_LABELS_OK'
  'tests/startup_deferred_project_probe_smoke.gd'='TRENVOQ_STARTUP_PROJECT_OBSERVATIONS_DEFERRED_OK'
  'tests/trenvoq_chat_edge_scrollbar_smoke.gd'='TRENVOQ_CHAT_EDGE_SCROLLBAR_OK'
  'tests/desktop_caption_startup_smoke.gd'='TRENVOQ_CAPTION_STARTUP_SMOKE_OK'
  'tests/owner_1514_ui_regression.gd'='TRENVOQ_1514_OWNER_UI_REGRESSION_OK'
  'tests/owner_1514_second_pass_probe.gd'='TRENVOQ_SECOND_PASS_REGRESSION_OK'
  'tests/owner_1514_third_pass_probe.gd'='TRENVOQ_THIRD_PASS_REGRESSION_OK'
  'tests/owner_1514_fourth_pass_probe.gd'='TRENVOQ_FOURTH_PASS_REGRESSION_OK'
  'tests/owner_1514_fifth_pass_probe.gd'='TRENVOQ_FIFTH_PASS_REGRESSION_OK'
  'tests/owner_1514_sixth_pass_probe.gd'='TRENVOQ_SIXTH_PASS_REGRESSION_OK'
  'tests/owner_1514_seventh_pass_probe.gd'='TRENVOQ_SEVENTH_PASS_REGRESSION_OK'
  'tests/owner_1514_eighth_pass_probe.gd'='TRENVOQ_EIGHTH_PASS_REGRESSION_OK'
  'tests/owner_1514_minimum_window_probe.gd'='TRENVOQ_MINIMUM_WINDOW_STRESS_OK'
  'tests/owner_1514_ninth_pass_probe.gd'='TRENVOQ_NINTH_PASS_REGRESSION_OK'
  'tests/owner_1514_tenth_pass_probe.gd'='TRENVOQ_TENTH_PASS_REGRESSION_OK'
  'tests/owner_1514_eleventh_pass_probe.gd'='TRENVOQ_ELEVENTH_PASS_REGRESSION_OK'
  'tests/owner_1514_broad_edge_probe.gd'='TRENVOQ_BROAD_EDGE_REGRESSION_OK'
  'tests/owner_1514_storage_concurrency_probe.gd'='TRENVOQ_STORAGE_CONCURRENCY_REGRESSION_OK'
  'tests/owner_1514_third_broad_probe.gd'='TRENVOQ_THIRD_BROAD_REGRESSION_OK'
  'tests/owner_1514_resilience_probe.gd'='TRENVOQ_RESILIENCE_REGRESSION_OK'
  'tests/owner_1514_visual_review_probe.gd'='TRENVOQ_VISUAL_REVIEW_REGRESSION_OK'
  'tests/owner_1514_request_lifecycle_probe.gd'='TRENVOQ_REQUEST_LIFECYCLE_OK'
  'tests/owner_1514_status_scope_probe.gd'='TRENVOQ_STATUS_SCOPE_REGRESSION_OK'
  'tests/desktop_branding_smoke.gd'='DESKTOP_BRANDING_SMOKE_OK'
  'tests/desktop_violet_smoke.gd'='TRENVOQ_DESKTOP_VIOLET_SMOKE_OK'
  'tests/desktop_responsive_window_smoke.gd'='TRENVOQ_RESPONSIVE_WINDOW_SMOKE_OK'
  'tests/trenvoq_native_layout_validation_smoke.gd'='TRENVOQ_NATIVE_CLIENT_LAYOUT_PASS'
  'tests/chat_deadline_status_smoke.gd'='CHAT_DEADLINE_STATUS_SMOKE_PASS'
  'tests/feedback_owner_correction_smoke.gd'='TRENVOQ_OWNER_CORRECTION_OK'
  'tests/desktop_composer_stop_smoke.gd'='TRENVOQ_DESKTOP_COMPOSER_STOP_PASS'
  'tests/windows_sidebar_update_smoke.gd'='TRENVOQ_WINDOWS_SIDEBAR_UPDATE_SMOKE_OK'
  'tests/chat_store_noop_save_smoke.gd'='TRENVOQ_CHAT_STORE_NOOP_SAVE_OK'
  'tests/desktop_message_actions_smoke.gd'='TRENVOQ_DESKTOP_MESSAGE_ACTIONS_SMOKE_OK'
  'tests/main_update_idle_gate_smoke.gd'='TRENVOQ_MAIN_UPDATE_GATE_OK'
}
foreach($test in $gates.Keys) {
  $name=[IO.Path]::GetFileNameWithoutExtension($test)
  $gateScript=$test
  if($test -ceq 'tests/owner_1514_second_pass_probe.gd') {
    # Compact history now auto-collapses. Preserve original immutable source;
    # prove its exact hash and run the reviewed external, strengthened fixture.
    Need ((Sha (Join-Path $app $test)) -ceq 'a6a0249d566cdff38336a3480a7f3967f8ac852268e22a8e327c3dd8f7fbe6dd') 'Unexpected original deletion regression fixture.'
    $gateScript=Join-Path $PSScriptRoot 'owner_1514_second_pass_reconciled.gd'
    Need ((Sha $gateScript) -ceq '5ea8d24ea5741025c4f6f1fbc32536885ff5b67824ea3f0185e0233959e1e690') 'Unexpected reconciled deletion regression fixture.'
    Write-Host 'TRENVOQ_DELETE_FIXTURE_VISIBLE_HISTORY_RECONCILED'
  }
  if($test -ceq 'tests/voice_setup_label_smoke.gd') {
    Need ((Sha (Join-Path $app $test)) -ceq 'c538007c23d3b806185223e5d126289de2802ad5f9f873887fd6968eab70c3cc') 'Unexpected original voice setup regression fixture.'
    $gateScript=Join-Path $PSScriptRoot 'voice_setup_label_premium.gd'
    Need ((Sha $gateScript) -ceq '909725d10c04f4004b970086138acbefdd259580b60c1e76605b64ea770ad1a4') 'Unexpected premium voice setup regression fixture.'
  }
  if($test -ceq 'tests/file_setup_label_smoke.gd') {
    Need ((Sha (Join-Path $app $test)) -ceq '75f93de84c54eeae9056189799edf0e30ba07c237002ccca7f33114b841c3b0a') 'Unexpected original file setup regression fixture.'
    $gateScript=Join-Path $PSScriptRoot 'file_setup_label_premium.gd'
    Need ((Sha $gateScript) -ceq '474f20b48e99ee2becfc55b88904cbb158096f951a804a2842241660b3c3b5c5') 'Unexpected premium file setup regression fixture.'
  }
  $gate=Invoke-Bounded $editor @('--headless','--path',$app,'--script',$gateScript) $app (Join-Path $logs ($name+'.log')) 120 (Join-Path $root ($name+'-profile'))
  if (-not $gate.stdout.Contains($gates[$test])) { Write-CompilerFailure $gate.stdout $gate.stderr }
  Need ($gate.stdout.Contains($gates[$test])) ('Startup/component gate failed: '+$name)
  Write-Host $gates[$test]
}
# 1.6.0.2 regression gates on the real Windows editor, isolated synthetic profiles.
# Headless results are not rendered GUI evidence, actual mutation work or native update evidence.
$uiFixtures=@(
  @{test='qa_1602_computer_permission_status';marker='CHECKS=23 FAIL=0';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED'}},
  @{test='update_interval_minutes_smoke';marker='update interval checks: 21/21';env=@{TRENVOQ_INTERVAL_ISOLATED='1'}},
  @{test='mutation_control_smoke';marker='MUTATION_CONTROL_SMOKE_OK';env=@{}},
  @{test='mutation_progress_ui_smoke';marker='MUTATION_PROGRESS_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_MUTATION_SIZE='0'}},
  @{test='mutation_progress_ui_smoke';marker='MUTATION_PROGRESS_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_MUTATION_SIZE='1'}},
  @{test='mutation_progress_ui_smoke';marker='MUTATION_PROGRESS_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_MUTATION_SIZE='2'}},
  @{test='settings_resource_disclosure_smoke';marker='RESOURCE_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_RESOURCE_SIZE='0'}},
  @{test='settings_resource_disclosure_smoke';marker='RESOURCE_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_RESOURCE_SIZE='1'}},
  @{test='settings_resource_disclosure_smoke';marker='RESOURCE_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_RESOURCE_SIZE='2'}},
  @{test='settings_voice_slider_smoke';marker='VOICE_SLIDER_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_VOICE_SIZE='0'}},
  @{test='settings_voice_slider_smoke';marker='VOICE_SLIDER_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_VOICE_SIZE='1'}},
  @{test='settings_voice_slider_smoke';marker='VOICE_SLIDER_RESULT';env=@{TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED';TQ_VOICE_SIZE='2'}},
  @{test='settings_embedded_back_smoke';marker='TRENVOQ_SETTINGS_EMBEDDED_PASS';env=@{}},
  @{test='settings_api_inline_smoke';marker='FAILED=0';env=@{TQ_SETTINGS_HEADLESS_FIXTURE='SYNTHETIC_ISOLATED';TQ_NARROW='0'}},
  @{test='settings_api_inline_smoke';marker='FAILED=0';env=@{TQ_SETTINGS_HEADLESS_FIXTURE='SYNTHETIC_ISOLATED';TQ_NARROW='1'}},
  @{test='settings_knowledge_inline_smoke';marker='SETTINGS_KNOWLEDGE_INLINE';env=@{TQ_SETTINGS_HEADLESS_FIXTURE='SYNTHETIC_ISOLATED'}},
  @{test='desktop_window_corner_smoke';marker='DESKTOP_WINDOW_CORNER_RESULT';env=@{TQ_SETTINGS_HEADLESS_FIXTURE='SYNTHETIC_ISOLATED'}},
  @{test='composer_tools_smoke';marker='COMPOSER_TOOLS_SMOKE_OK';env=@{TQ_SETTINGS_HEADLESS_FIXTURE='SYNTHETIC_ISOLATED'}}
)
$fixtureNumber=0
foreach($fixture in $uiFixtures){
    ++$fixtureNumber
    $name='1602-ui-{0:d2}-{1}' -f $fixtureNumber,$fixture.test
    $script='tests/'+$fixture.test+'.gd'
    Need (Test-Path -LiteralPath (Join-Path $app $script) -PathType Leaf) ('Missing exact fixture: '+$script)
    if($fixture.test -ceq 'qa_1602_computer_permission_status') {Need ((Sha (Join-Path $app $script)) -ceq '7da05d655d29d7edc20a691ac6ab31432255e29385ca86165ea3f8985bbf6b0a') 'Unexpected exact accessible status fixture.'}
    if($fixture.test -ceq 'settings_voice_slider_smoke') {
        Need ((Sha (Join-Path $app $script)) -ceq 'e277c302011d664ac19fd8ebe86d16ae5525484ad8bc0005233107729ac06fd5') 'Unexpected original settings_voice_slider_smoke fixture.'
        $script=Join-Path $PSScriptRoot 'settings_voice_slider_platform_reconciled.gd'
        Need ((Sha $script) -ceq '58a5aae6f2d1a2d66098fd0d9df7f68ff129c6c1f06bb361426996e47074cd81') 'Unexpected reconciled settings_voice_slider_smoke fixture.'
        Write-Host 'TQ1602_REAL_PLATFORM_FIXTURE settings_voice_slider_smoke'
    }
    if($fixture.test -ceq 'settings_embedded_back_smoke') {
        Need ((Sha (Join-Path $app $script)) -ceq 'd66ae4ce1f4276bfd08fc4c3025cc9e151424cc54dff92c70727cbd6993ffd5e') 'Unexpected original settings_embedded_back_smoke fixture.'
        $script=Join-Path $PSScriptRoot 'settings_embedded_back_caption_reconciled.gd'
        Need ((Sha $script) -ceq 'b9e174d550e241b15fcfeeaec5635c58dbae62b4bdf817abf0c65eb6400dd48d') 'Unexpected reconciled settings_embedded_back_smoke fixture.'
        Write-Host 'TQ1602_REAL_CAPTION_FIXTURE settings_embedded_back_smoke'
    }
    if($fixture.test -ceq 'composer_tools_smoke') {
        Need ((Sha (Join-Path $app $script)) -ceq '5374b2c460bc84230ff45cddaaedf13da78378d8fb34fa288766991cea7f9c38') 'Unexpected original composer_tools_smoke fixture.'
        $script=Join-Path $PSScriptRoot 'composer_tools_platform_reconciled.gd'
        Need ((Sha $script) -ceq '808f14a49b5ba92d4559f1e4fa768715460c3247998d7b1e2084303c302ae7ac') 'Unexpected reconciled composer_tools_smoke fixture.'
        Write-Host 'TQ1602_REAL_PLATFORM_FIXTURE composer_tools_smoke'
    }
    if($fixture.test -ceq 'settings_api_inline_smoke') {
        Need ((Sha (Join-Path $app $script)) -ceq '68a4cc4c6fd80220e7f917a1e38513bd53dc299d6900349fbdeedb2ef4b663d6') 'Unexpected original api inline fixture.'
        $script=Join-Path $PSScriptRoot 'settings_api_inline_premium.gd'
        Need ((Sha $script) -ceq '96fb9ec9df6f69c7401039df07d3ec6a11dccf876d99eaff6c7b0aab56a532d8') 'Unexpected premium api inline fixture.'
    }
    if($fixture.test -ceq 'settings_knowledge_inline_smoke') {
        Need ((Sha (Join-Path $app $script)) -ceq 'ac4b83fddf0f4d42e1e7afc045e0076839350b795b9bd59acf46e9ba2977da5b') 'Unexpected original knowledge inline fixture.'
        $script=Join-Path $PSScriptRoot 'settings_knowledge_inline_premium.gd'
        Need ((Sha $script) -ceq '44ec012e7a0b8012202decd7000e8d62cffce7b7b993374c6f456cb2f09f08bb') 'Unexpected premium knowledge inline fixture.'
    }
    $before=@{}
    try {
        foreach($key in $fixture.env.Keys){
            $before[$key]=[Environment]::GetEnvironmentVariable($key,'Process')
            [Environment]::SetEnvironmentVariable($key,[string]$fixture.env[$key],'Process')
        }
        $gate=Invoke-Bounded $editor @('--headless','--path',$app,'--script',$script) $app (Join-Path $logs ($name+'.log')) 120 (Join-Path $root ($name+'-profile'))
        Need ($gate.stdout.Contains($fixture.marker)) ('Synthetic fixture marker missing: '+$name)
        if($fixture.test -ceq 'settings_voice_slider_smoke') {Need ($gate.stdout -match 'VOICE_SLIDER_RESULT[^\r\n]*41/41') 'Voice slider assertion count incomplete.'}
        if($fixture.test -ceq 'settings_embedded_back_smoke') {Need ([regex]::Matches($gate.stdout,'TRENVOQ_SETTINGS_CAPTION_GEOMETRY size=.*caption=true').Count -eq 3) 'Three actual native caption dimensions required.'}
        if($fixture.test -ceq 'composer_tools_smoke') {Need ($gate.stdout -match 'COMPOSER_TOOLS_SMOKE_OK checks=\d+ tool_calls=0') 'Composer tool guard summary absent.'}
        Write-Host ('WINDOWS_HEADLESS_SYNTHETIC_PASS '+$name)
    } finally {
        foreach($key in $before.Keys){[Environment]::SetEnvironmentVariable($key,$before[$key],'Process')}
    }
}
# Independent nested heading navigation on the exact new candidate, no permission toggles.
$headingFixture=Join-Path $PSScriptRoot 'settings_nested_heading_premium.gd'
Need ((Sha $headingFixture) -ceq '0a7d55176890fe88deef8d38edc90ff67a9ff8493abf0384f2016e6e31dd07a4') 'Unexpected heading fixture.'
foreach($dim in @('560x460','1024x720','1280x900')) {
  $oldSize=$env:SIZE; $oldFixture=$env:TQ_STATUS_FIXTURE
  try {
    $env:SIZE=$dim; $env:TQ_STATUS_FIXTURE='SYNTHETIC_ISOLATED'
    $gate=Invoke-Bounded $editor @('--headless','--path',$app,'--script',$headingFixture) $app (Join-Path $logs ('heading-'+$dim+'.log')) 120 (Join-Path $root ('heading-'+$dim+'-profile'))
    Need ($gate.stdout -match 'RESULT 29/29') ('Exact heading checks incomplete: '+$dim)
    Write-Host ('WINDOWS_HEADLESS_NESTED_HEADING_PASS '+$dim)
  } finally { $env:SIZE=$oldSize; $env:TQ_STATUS_FIXTURE=$oldFixture }
}
$moduleBase=Join-Path $app 'native/godot_modules'
$module=Join-Path $moduleBase 'trenvoq_windows_managed_native'
$moduleFiles=@('SCsub','config.py','register_types.cpp','register_types.h','managed_inventory.cpp','managed_inventory.h','release_trust.cpp','release_trust.h')
$moduleHashes=[ordered]@{}
foreach($name in $moduleFiles) { $moduleHashes[$name]=Sha (Join-Path $module $name) }
Need ((& git hash-object --no-filters (Join-Path $module 'register_types.cpp')).Trim() -ceq '3a3385e7e1e19a95da19d916ce2f486d829f4389') 'Native registration differs from independently approved source.'
$sc=[IO.File]::ReadAllText((Join-Path $module 'SCsub'))
Need ($sc -cnotmatch 'CPPDEFINES|FIXTURE|CXXFLAGS' -and $sc -cmatch 'register_types\.cpp.*release_trust\.cpp.*managed_inventory\.cpp') 'Unexpected module compile configuration.'
Need ([IO.File]::ReadAllText((Join-Path $module 'register_types.cpp')) -cmatch 'bool managed_update_ready\(\) const \{ return false; \}') 'Provider readiness changed.'
$approved=Get-ExactOrdinaryMethods ([IO.File]::ReadAllText((Join-Path $module 'register_types.cpp'))) $ApprovedOrdinaryMethods
# This step modifies a fresh copy, before Godot appends the embedded PCK.
# The same numeric reader is used for readback from the final exported image.
Need ((Sha $Dotnet) -ceq $DotnetSha256) 'Wrong offline SDK host SHA256.'
Need ((Sha $PackageInventory) -ceq $PackageInventorySha256) 'Wrong locally pinned package inventory SHA256.'
$helperProject=Join-Path $app 'update/native/dispatcher/trenvoq_ordinary_retained_dispatcher.csproj'
$helperProjectSha=Sha $helperProject
$xml=[IO.File]::ReadAllText($helperProject)
foreach($expected in @('<TargetFramework>net10.0-windows10.0.17763.0</TargetFramework>',
    '<RuntimeIdentifier>win-x64</RuntimeIdentifier>','<PublishAot>true</PublishAot>',
    '<AssemblyName>TrenvoqManagedDispatcher</AssemblyName>',
    '<StartupObject>Trenvoq.Update.Dispatcher.OrdinarySealedDispatcherEntry</StartupObject>')) {
    Need ($xml.Contains($expected,[StringComparison]::Ordinal)) "Missing ordinary helper property: $expected"
}
Need ((& git hash-object --no-filters $helperProject).Trim() -ceq '230ef9e5a88f6f0899fb8dc9b6b04bd84452e634') 'Ordinary helper XML differs from approved exact source.'
$defines=@(([xml]$xml).Project.PropertyGroup.DefineConstants)
Need ($defines.Count -eq 1 -and $defines[0] -ceq '$(DefineConstants);TRENVOQ_NATIVE_ORDINARY_CACHE') 'Only exact ordinary cache compile define is permitted.'
Need ($xml.Contains('<NuGetAudit>true</NuGetAudit>',[StringComparison]::Ordinal)) 'A real NuGet audit is mandatory.'
# Provision the same exact offline restore graph into scratch. Use fresh
# caches and local-only package feeds; the separately authorized official
# read-only vulnerability audit remains on.
$publicFeed=Join-Path $root 'pinned-local-nupkgs';[void][IO.Directory]::CreateDirectory($publicFeed)
$rows=@(Get-Content -LiteralPath $PackageInventory)
Need ($rows.Count -gt 0 -and $rows.Count -le 128) 'Unexpected offline dependency count.'
$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($row in $rows) {
    $m=[regex]::Match($row,'^([a-f0-9]{64})  ([a-z0-9][a-z0-9.\-]{1,140}\.nupkg)$')
    Need ($m.Success -and $seen.Add($m.Groups[2].Value)) 'Invalid/duplicate package feed inventory row.'
    $from=Join-Path $PackageFeed $m.Groups[2].Value
    $to=Join-Path $publicFeed $m.Groups[2].Value
    Need ((Sha $from) -ceq $m.Groups[1].Value) 'Offline dependency package hash mismatch.'
    [IO.File]::Copy($from,$to,$false)
    Need ((Sha $to) -ceq $m.Groups[1].Value) 'Scratch dependency package hash mismatch.'
}
$cfg=Join-Path $root 'NuGet.Config'
$safeFeed=[Security.SecurityElement]::Escape($publicFeed)
[IO.File]::WriteAllText($cfg,'<configuration><packageSources><clear/><add key="pinned" value="'+$safeFeed+'"/></packageSources><auditSources><clear/><add key="nuget-public-audit" value="https://api.nuget.org/v3/index.json"/></auditSources></configuration>')
[IO.File]::WriteAllText((Join-Path $root 'global.json'),'{"sdk":{"version":"10.0.405","rollForward":"disable","allowPrerelease":false}}')
$helperOut=Join-Path $root 'ordinary-dispatcher'
$pkgCache=Join-Path $root 'fresh-packages'
$oldCache=$env:NUGET_PACKAGES; $oldCli=$env:DOTNET_CLI_HOME; $oldTelemetry=$env:DOTNET_CLI_TELEMETRY_OPTOUT
try {
    $env:NUGET_PACKAGES=$pkgCache; $env:DOTNET_CLI_HOME=Join-Path $root 'dotnet-home'
    $env:DOTNET_CLI_TELEMETRY_OPTOUT='1'
    $sdk=Invoke-Bounded $Dotnet @('--version') $root (Join-Path $logs 'helper-sdk.log') 20
    Need ($sdk.stdout.Trim() -ceq '10.0.405') 'Wrong exact .NET SDK in pinned compilation scope.'
    $null=Invoke-Bounded $Dotnet @('restore',$helperProject,'--runtime','win-x64','--configfile',$cfg,'--no-http-cache','-p:NuGetAudit=true','-p:NuGetAuditMode=all') $root (Join-Path $logs 'helper-restore.log') 480
    $null=Invoke-Bounded $Dotnet @('publish',$helperProject,'-c','Release','-r','win-x64','--self-contained','--no-restore','-o',$helperOut) $root (Join-Path $logs 'helper-publish.log') 1800
} finally {
    $env:NUGET_PACKAGES=$oldCache; $env:DOTNET_CLI_HOME=$oldCli; $env:DOTNET_CLI_TELEMETRY_OPTOUT=$oldTelemetry
}
$DispatcherExe=Join-Path $helperOut 'TrenvoqManagedDispatcher.exe'
$DispatcherSha256=Sha $DispatcherExe
RequireHostedBuild
Add-Type -Path (Join-Path $PSScriptRoot 'ordinary_bridge_resource.cs')
Add-Type -Path (Join-Path $PSScriptRoot 'ordinary_brand_icon.cs')
$brandIcon=Join-Path $app 'assets/ui/trenvoq_windows.ico'
Need ((Sha $brandIcon) -ceq 'f92f780cdd66ea8ab1aab9e48d5000eb9bdc966c960c7448665d0f7bcf197cc1') 'Exact approved brand ICO required.'
$helper=[Trenvoq.Packaging.OrdinaryBridgeResource]::ReadPinnedHelper(
    [IO.Path]::GetFullPath($DispatcherExe),$DispatcherSha256)
# Only start expensive native linkage after exact SDK, package audit,
# ordinary helper AOT, resource code and helper contents have passed.
 $libs=@{
  'libGLES.windows.x86_64.a'='e840d55299525bb489daa37938f3f4982e9f2e88d2bfda4808a2443d5f412067'
  'libANGLE.windows.x86_64.a'='1d94ce96252a6c9e76e9cccb4491cb942f70226d991e0c68f0be9c137ef13dac'
  'libEGL.windows.x86_64.a'='a0453a1c3fb34664ba927eea3e724f5680abb1ed4c1cadd7c2ad792871720a2b'
 }
 Need (@(Get-ChildItem -LiteralPath $AngleRoot -Recurse -File).Count -eq 3) 'Unexpected ANGLE archive members.'
 foreach($lib in $libs.Keys){Need ((Sha (Join-Path $AngleRoot $lib)) -ceq $libs[$lib]) 'ANGLE member hash mismatch.'}
 $accessPins=@{
  'lib/windows/x86_64/mingw/static/libaccesskit.a'='18505b6dfcf907390a306d2a773dc9c66294cf8bc8bd09ebe87e431b8fbf0160'
  'include/accesskit.h'='ad663585317feb694494fe1544d356feb186b74c8169717a067e0a254960270b'
  'LICENSE-MIT'='23f18e03dc49df91622fe2a76176497404e46ced8a715d9d2b67a7446571cca3'
  'LICENSE.chromium'='845022e0c1db1abb41a6ba4cd3c4b674ec290f3359d9d3c78ae558d4c0ed9308'
  'LICENSE-APACHE'='62c7a1e35f56406896d7aa7ca52d0cc0d272ac022b5d2796e7d6905db8a3636a'
 }
 Need (@(Get-ChildItem -LiteralPath $AccessKitRoot -Recurse -File).Count -eq $accessPins.Count) 'Unexpected AccessKit SDK members.'
 foreach($member in $accessPins.Keys){
  $file=Join-Path $AccessKitRoot $member
  Need ([IO.File]::Exists($file) -and !((Get-Item -LiteralPath $file).Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Sha $file) -ceq $accessPins[$member]) 'AccessKit SDK member mismatch.'
 }
 $accessLib='lib/windows/x86_64/mingw/static/libaccesskit.a'
 $gccPath='C:\mingw64\bin\g++.exe'
 $gccDir=Split-Path -Parent $gccPath
 $gccMatches=@(Get-Command g++.exe -CommandType Application -All -ErrorAction Stop | Where-Object { $_.Source -ieq $gccPath })
 Need ($gccMatches.Count -eq 1 -and [IO.File]::Exists($gccPath)) 'Expected single pinned MinGW compiler path absent.'
 $gcc=$gccMatches[0].Source
 $env:PATH=$gccDir+';'+$env:PATH
 foreach($toolName in @('g++.exe','gcc.exe','ar.exe','windres.exe')){
  $selected=Get-Command $toolName -CommandType Application -All -ErrorAction Stop | Select-Object -First 1
  Need ($selected.Source -ieq (Join-Path $gccDir $toolName)) ('Unexpected first tool resolution: '+$toolName)
 }
 Write-Host "M3720_GCC_PATH_OK compiler=$gcc"
 $triple=(& $gcc '-dumpmachine').Trim()
 Need ($LASTEXITCODE -eq 0 -and $triple -ceq 'x86_64-w64-mingw32') 'Unexpected MinGW target.'
 $gccVersion=(& $gcc '-dumpfullversion').Trim()
 Need ($LASTEXITCODE -eq 0 -and $gccVersion -cmatch '^15\.2\.0$') 'Runner compiler changed from prior GCC 15.2.0; stop before building.'
$linkMap=Join-Path $root 'godot-gui.map'
Need ($linkMap -notmatch '[\s,]' -and !(Test-Path -LiteralPath $linkMap)) 'Invalid or preexisting GUI linker map path.'
$guiTarget='bin/godot.windows.template_release.x86_64.exe'
$args=@('-I','-m','SCons','platform=windows','arch=x86_64','target=template_release','use_mingw=yes','use_llvm=no','d3d12=no','angle=yes','accesskit=yes','module_astcenc_enabled=yes','redirect_build_objects=yes',"angle_libs=$AngleRoot","accesskit_sdk_path=$AccessKitRoot","custom_modules=$moduleBase","-j$Jobs")
# Compile the three application-specific translation units first, using
# the exact same engine tree, target, architecture, modules and toolchain.
# A successful preflight flows automatically into the full release link.
$nativeTargets=@(foreach($unit in @('register_types','release_trust','managed_inventory')) {
    "bin/obj/external/trenvoq_windows_managed_native/$unit.windows.template_release.x86_64.o"
})
$nativeArgs=@($args + @('-k') + $nativeTargets)
$null=Invoke-Bounded $Python $nativeArgs $engine (Join-Path $logs 'scons-native-preflight.log') 900
$fullArgs=@($args + @("linkflags=-Wl,-Map,$linkMap",$guiTarget))
$null=Invoke-Bounded $Python $fullArgs $engine (Join-Path $logs 'scons-release.log') 7200
 Need (!(Select-String -LiteralPath (Join-Path $logs 'scons-release.log') -Pattern 'The ANGLE rendering driver requires dependencies' -Quiet)) 'ANGLE silently disabled.'
 Need (!(Select-String -LiteralPath (Join-Path $logs 'scons-release.log') -Pattern 'The screen reader support driver requires dependencies' -Quiet)) 'AccessKit silently disabled.'
 Need ([IO.File]::Exists($linkMap)) 'Actual GUI linker map absent.'
 $loads=@([IO.File]::ReadLines($linkMap) | Where-Object { $_ -cmatch '^LOAD ' } | ForEach-Object { $_.Substring(5).Trim().Trim('"') })
 foreach($lib in $libs.Keys){
  $matches=@($loads | Where-Object { [IO.Path]::GetFileName($_) -ieq $lib })
  Need ($matches.Count -eq 1) ('Expected exactly one actual GUI linker LOAD entry: '+$lib)
  $resolved=[IO.Path]::GetFullPath($matches[0],$engine)
  $expected=[IO.Path]::GetFullPath((Join-Path $AngleRoot $lib))
  Need ($resolved -ieq $expected -and [IO.File]::Exists($resolved) -and (Sha $resolved) -ceq $libs[$lib]) ('Actual GUI link archive path/hash mismatch: '+$lib)
  Write-Host "M3720_GUI_LINK_MAP_PIN_OK archive=$lib"
 }
 $accessLoads=@($loads | Where-Object { [IO.Path]::GetFileName($_) -ieq 'libaccesskit.a' })
 Need ($accessLoads.Count -eq 1) 'Expected exact AccessKit archive in actual GUI link.'
 $accessResolved=[IO.Path]::GetFullPath($accessLoads[0],$engine)
 $accessExpected=[IO.Path]::GetFullPath((Join-Path $AccessKitRoot $accessLib))
 Need ($accessResolved -ieq $accessExpected -and [IO.File]::Exists($accessResolved) -and (Sha $accessResolved) -ceq $accessPins[$accessLib]) 'Actual AccessKit GUI link archive path/hash mismatch.'
 Write-Host "M3810_ACCESSKIT_GUI_LINK_MAP_PIN_OK sha256=$(Sha $accessResolved)"
 $astcLoads=@($loads | Where-Object { [IO.Path]::GetFileName($_) -cmatch '^libmodule_astcenc\..*\.a$' })
 Need ($astcLoads.Count -eq 1) 'Expected exact native ASTC module archive in actual GUI link.'
 $astcPath=[IO.Path]::GetFullPath($astcLoads[0],$engine)
 $modulePrefix=[IO.Path]::GetFullPath((Join-Path $engine 'bin/obj/modules')).TrimEnd('\')+'\'
 Write-Host "M3720_ASTC_MAP_LOAD path=$($astcLoads[0])"
 Need ($astcPath.StartsWith($modulePrefix,[StringComparison]::OrdinalIgnoreCase)) 'Native ASTC library not in exact redirected source build.'
 Need ([IO.File]::Exists($astcPath)) 'Native ASTC mapped library not present.'
 $expectedAstc=[IO.Path]::GetFullPath((Join-Path $modulePrefix ([IO.Path]::GetFileName($astcPath))))
 Need ($astcPath -ieq $expectedAstc) 'Unexpected ASTC module archive subpath.'
 Need (!((Get-Item -LiteralPath $astcPath).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected ASTC archive reparse point.'
 Write-Host "M3720_ASTC_GUI_LINK_MAP_OK archive=$([IO.Path]::GetFileName($astcPath)) sha256=$(Sha $astcPath) map_sha256=$(Sha $linkMap)"
 $header=[IO.File]::ReadAllText((Join-Path $engine 'modules/modules_enabled.gen.h'))
 Need ($header -cmatch '(?m)^#define MODULE_ASTCENC_ENABLED\b') 'Expected ASTC module absent.'
 Need ($header -cmatch '(?m)^#define MODULE_TRENVOQ_WINDOWS_MANAGED_NATIVE_ENABLED\b') 'Expected linked native module absent.'
$template=Join-Path $engine 'bin/godot.windows.template_release.x86_64.exe'
Need ([IO.File]::Exists($template)) 'No real module-linked release template.'
$objects=[ordered]@{}
foreach($unit in @('register_types','release_trust','managed_inventory')) {
    $hits=@(Get-ChildItem -LiteralPath (Join-Path $engine 'bin/obj') -File -Recurse |
        Where-Object { $_.Name -cmatch ('^'+$unit+'\.windows\.template_release\.x86_64\.(o|obj)$') -and $_.FullName -match 'trenvoq_windows_managed_native' })
    Need ($hits.Count -eq 1 -and $hits[0].Length -gt 0) "No unique native release object: $unit"
    $objects[$unit]=Sha $hits[0].FullName
}
$moduleHead=[IO.File]::ReadAllText((Join-Path $engine 'modules/modules_enabled.gen.h'))
Need ($moduleHead -cmatch '(?m)^#define MODULE_TRENVOQ_WINDOWS_MANAGED_NATIVE_ENABLED\b') 'Module absent from generated registration.'
$originalTemplate=$template
$template=Join-Path $root 'ordinary-linked-template.exe'
[IO.File]::Copy($originalTemplate,$template,$false)
[Trenvoq.Packaging.OrdinaryBridgeResource]::EmbedBeforeExport($template,$helper,$DispatcherSha256)
[Trenvoq.Packaging.OrdinaryBrandIcon]::EmbedBeforeExport($template,$brandIcon)
[Trenvoq.Packaging.OrdinaryBridgeResource]::AssertExactResourceAndVersion($template,$helper.Length,$DispatcherSha256)
[Trenvoq.Packaging.OrdinaryBrandIcon]::AssertExact($template,$brandIcon)
$exe=Join-Path $drop 'AuroraFox.exe'
$preset=Join-Path $app 'export_presets.cfg'
$originalPreset=Sha $preset
Use-ReleaseTemplate $preset $template
$null=Invoke-Bounded $editor @('--headless','--path',$app,'--export-release','Windows Desktop',$exe) $app (Join-Path $logs 'app-export.log') 300 (Join-Path $root 'editor-profile')
Need ([IO.File]::Exists($exe) -and -not [IO.File]::Exists((Join-Path $drop 'AuroraFox.pck'))) 'Expected embedded PCK.'
Need ((Sha $project) -ceq $sourceProjectSha) 'Application config changed.'
[Trenvoq.Packaging.OrdinaryBridgeResource]::AssertExactResourceAndVersion($exe,$helper.Length,$DispatcherSha256)
[Trenvoq.Packaging.OrdinaryBrandIcon]::AssertExact($exe,$brandIcon)
$brandProof=Invoke-Bounded $Python @('-I',(Join-Path $PSScriptRoot 'verify_pe_icon.py'),$exe,$brandIcon) $app (Join-Path $logs 'brand-icon-proof.log') 60
Need ($brandProof.stdout.Contains('BRAND_ICON_RESOURCE_EXACT')) 'Final exported Windows icon mismatch.'
Write-Host 'BRAND_ICON_RESOURCE_EXACT'

$ver=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
$fixedVersion=Get-FixedOrdinaryVersion $ver
Need (((Get-AuthenticodeSignature -LiteralPath $exe).Status -eq 'NotSigned') -and $fixedVersion -eq [Version]'1.6.0.2') 'Unexpected signed image or Win32 version.'
$productVersion=[Version]::new($ver.ProductMajorPart,$ver.ProductMinorPart,$ver.ProductBuildPart,$ver.ProductPrivatePart)
Need ($productVersion -eq [Version]'1.6.0.2') 'Unexpected Win32 product version.'
$fixedProof=Invoke-Bounded $Python @('-I',(Join-Path $PSScriptRoot 'verify_fixed_version_1601.py'),$exe,'--sha256',(Sha $exe)) $app (Join-Path $logs 'fixed-version-proof.log') 60
Need ($fixedProof.stdout.Contains('FIXED_VERSION_1602_BOTH_LANGUAGES_EXACT')) 'Final fixed version resources differ.'
Write-Host 'FIXED_VERSION_1602_BOTH_LANGUAGES_EXACT' 
RequireHostedBuild
$peScript=Join-Path $root 'compare_pe_text.py'
@'
import hashlib, struct, sys
def text_hash(p):
    with open(p,"rb") as f:
        assert f.read(2)==b"MZ"
        f.seek(60); where=int.from_bytes(f.read(4),"little")
        assert 64<=where<1048576
        f.seek(where)
        sig,machine,n,_,_,_,opt,_=struct.unpack("<4sHHIIIHH",f.read(24))
        assert sig==b"PE\0\0" and machine==0x8664 and 0<n<=32
        f.seek(where+24+opt)
        match=[]
        for _ in range(n):
            name,_,_,size,offset,*_=struct.unpack("<8sIIIIIIHHI",f.read(40))
            if name.rstrip(b"\0")==b".text": match.append((size,offset))
        assert len(match)==1
        size,where=match[0]
        assert 0<size<536870912 and where>0
        f.seek(where)
        h=hashlib.sha256()
        while size:
            b=f.read(min(size,1048576))
            assert b
            h.update(b); size-=len(b)
        return h.hexdigest()
t=[text_hash(p) for p in sys.argv[1:]]
assert len(set(t))==1, t
print(t[0])
'@ | Set-Content -LiteralPath $peScript -Encoding utf8NoBOM
$textHash=(& $Python -I $peScript $originalTemplate $template $exe).Trim()
Need ($LASTEXITCODE -eq 0 -and $textHash -cmatch '^[a-f0-9]{64}\z') 'Packaged native executable section differs.'
# Product launches and native singleton probe are reserved for later
# isolated Windows qualification. This stage never starts the built app.
$provenance=[ordered]@{
  schema='trenvoq.windows.unsigned.hosted-review.v1'; maintenance_revision='1.6.0.2'; windows_custom_features='trenvoq_component_candidate'; ordinary_native_methods=$approved; helper_project_sha256=$helperProjectSha; sdk_version="10.0.405"; offline_package_inventory_sha256=$PackageInventorySha256; source_commit=$Exact; source_tree=$sourceTree; godot_commit=$Godot;
  editor_zip_sha256=$EditorSha; editor_sha256=(Sha $editor); python_scons=$guard;
  compile_args=$fullArgs; angle_archive_sha256='ebf94e32334b04fa76b3907727c7a69c35adb713cf0a5d194c83c7ad955217bd'; angle_members=$libs; angle_link_map_sha256=(Sha $linkMap); accesskit_archive_sha256='02a08691b78fc6f8f88f6546e997b9f90b4ecbedf5ca5c621dbab144a4b18964'; accesskit_members=$accessPins; accesskit_link_map_sha256=(Sha $linkMap); astc_archive_sha256=(Sha $astcPath); native_compiler=$gccVersion; module_sources=$moduleHashes; module_objects=$objects;
  template_sha256=(Sha $template); unmodified_template_sha256=(Sha $originalTemplate); pre_pck_resource='10:21585:0409'; dispatcher_sha256=$DispatcherSha256; dispatcher_bytes=$helper.Length; original_preset_sha256=$originalPreset; scratch_preset_sha256=(Sha $preset);
  linked_pe_text_sha256=$textHash; brand_icon_sha256=(Sha $brandIcon); brand_icon_resource='exact_seven_images'; source_provider_ready=$false; runtime_provider_ready='unverified';
  executable_sha256=(Sha $exe); executable_bytes=(Get-Item -LiteralPath $exe).Length; win32_file_version=$fixedVersion.ToString();
  product_started=$false; ready_flag='source_pinned_false';
  compile_log_sha256=(Sha (Join-Path $logs 'scons-release.log'));
  dependency_audit_source='https://api.nuget.org/v3/index.json'; dependency_audit_mode='all';
  dependency_audit_log_sha256=(Sha (Join-Path $logs 'helper-restore.log'));
  signed_installed_go=$false; ordinary_signed_switch_rollback='not_exercised';
  signed=$false; upload=$false; helper_launched=$false; weights_bundled=$false; full_setup=$false
}
$provenance | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $drop 'provenance.json') -Encoding utf8NoBOM
Write-Host "TRENVOQ_UNSIGNED_WINDOWS_HOSTED_REVIEW_OK root=$drop sha256=$($provenance.executable_sha256) no_upload=true release_ready=false"
[ordered]@{candidate_root=$drop}
