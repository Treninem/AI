param(
  [Parameter(Mandatory)][ValidateSet('Package','Clean','Inplace','Terminal')][string]$Mode,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$CandidateSha,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$CandidateCommit,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$CandidateTree
)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') { throw 'Disposable hosted Windows is required' }
. ./tests/windows_bounded_process.ps1
$here=$PSScriptRoot
$dest=Join-Path $env:LOCALAPPDATA 'Programs/AuroraFox'
$profile=Join-Path $env:APPDATA 'Godot/app_userdata/AuroraFox'
$exe=Join-Path $dest 'AuroraFox.exe'
$model=Join-Path $dest 'core_runtime/engine/aurorafox-core.gguf'
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
$base1514='5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a'
$setup=Join-Path $here 'out/TRENVOQ-1.5.1.5-Windows-Full-Setup.exe'
$installerArgs=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS')
function AssertHash([string]$Path,[string]$Expected) {
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $Expected) { throw "SHA256 mismatch: $Path" }
}
function AssertVersion([string]$Path,[string]$Expected) {
    $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
    if (('{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart) -cne $Expected) { throw "PE version mismatch: $Path" }
}
function Install([string]$Path,[string]$Phase) {
    $rc=Invoke-AuroraBoundedProcess -FilePath $Path -ArgumentList $installerArgs -Phase $Phase -TimeoutSeconds 1200
    if ($rc -ne 0) { throw "Installer failed (${Phase}): $rc" }
}
function Launch([string]$Phase) {
    $rc=Invoke-AuroraBoundedProcess -FilePath $exe -ArgumentList @('--headless','--quit-after','3') -Phase $Phase -TimeoutSeconds 120
    if ($rc -ne 0) { throw "Application launch failed (${Phase}): $rc" }
}
function InstallBase1514 {
    $baseline=(Resolve-Path -LiteralPath '.ci/base1514/TRENVOQ-1.5.1.4-Windows-Full-Setup.exe').Path
    AssertHash $baseline 'd0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47'
    if ((Get-Item -LiteralPath $baseline).Length -ne 2755425673) { throw 'Exact baseline size mismatch' }
    Install $baseline 'exact-1514-base'
    AssertHash $exe $base1514
    AssertVersion $exe '1.5.1.4'
    AssertHash $model $modelSha
    if ((Get-Item -LiteralPath $model).Length -ne 1282439264) { throw 'Wrong model length' }
}
function CheckPayload {
    AssertHash $exe $CandidateSha
    AssertVersion $exe '1.5.1.5'
    AssertHash $model $modelSha
    AssertHash (Join-Path $dest 'core_runtime/engine/llama-server.exe') '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
    foreach ($rel in @('core_runtime/engine/llama-server.exe','runtime/windows/uv/uv.exe','computer/python/python.exe','file_intelligence/python/python.exe','file_intelligence/ocr_runtime/tesseract.exe','update/windows_updater.ps1','update/release_public.pub')) {
        if (-not (Test-Path -LiteralPath (Join-Path $dest $rel) -PathType Leaf)) { throw "Incomplete payload: $rel" }
    }
    # The exact public PEM may be packaged from Git's Windows CRLF checkout.
    # Accept only the two byte-exact representations of the same pinned key.
    $keyPath=Join-Path $dest 'update/release_public.pub'
    $keyHash=(Get-FileHash -LiteralPath $keyPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $approvedKeyBytes=@('32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36','84808e1a36c162a1bdd562e7fa666b3bd8ef372dda4187a39684f67677908fa5')
    if ($keyHash -cnotin $approvedKeyBytes) { throw "Public key SHA256 mismatch: $keyHash" }
    Write-Host "FULL_1515_RELEASE_PUBLIC_KEY_EXACT_REPRESENTATION_OK sha256=$keyHash"
}
if ((Test-Path -LiteralPath $dest) -or (Test-Path -LiteralPath $profile)) { throw 'Disposable runner must start clean' }
if ($Mode -eq 'Package') {
    $candidate=(Resolve-Path -LiteralPath '.ci/candidate/AuroraFox.exe').Path
    $p=Get-Content -LiteralPath '.ci/candidate/provenance.json' -Raw | ConvertFrom-Json
    if ($p.schema -cne 'trenvoq.windows.unsigned.hosted-review.v1' -or $p.maintenance_revision -cne '1.5.1.5' -or $p.win32_file_version -cne '1.5.1.5' -or $p.source_commit -cne $CandidateCommit -or $p.source_tree -cne $CandidateTree -or $p.windows_custom_features -cne 'trenvoq_component_candidate' -or $p.signed -ne $false -or $p.weights_bundled -ne $false -or $p.executable_sha256 -cne $CandidateSha -or (Get-Item -LiteralPath $candidate).Length -ne $p.executable_bytes) { throw 'Candidate provenance does not match exact release input' }
    AssertHash $candidate $CandidateSha
    AssertVersion $candidate '1.5.1.5'
    if ($p.brand_icon_resource -cne 'exact_seven_images') { throw 'Brand icon provenance missing' }
    InstallBase1514
    # Stage approved installed payload without running the baseline (which creates mutable state).
    $allowed=@('AuroraFox.exe','core_runtime','runtime','models','voice','computer','file_intelligence','api','update','unins000.exe','unins000.dat','unins000.msg')
    foreach ($item in (Get-ChildItem -LiteralPath $dest -Force)) {
        if ($item.Name -cnotin $allowed) { throw "Unexpected clean payload top-level member: $($item.Name)" }
    }
    $reparse=@(Get-ChildItem -LiteralPath $dest -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })
    if ($reparse.Count -ne 0) { throw 'Staging payload has reparse members' }
    # Exclude old uninstaller and never package app-generated metadata; its original 05 hash was checked.
    Copy-Item -LiteralPath $candidate -Destination $exe -Force
    CheckPayload
    choco install innosetup --no-progress -y
    if ($LASTEXITCODE -ne 0) { throw 'Inno Setup install failed' }
    & 'C:/Program Files (x86)/Inno Setup 6/ISCC.exe' ("/DPayloadRoot="+$dest) ("/DCandidateHash="+$CandidateSha) (Join-Path $here 'full.iss')
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $setup -PathType Leaf)) { throw 'Full installer build failed' }
    $h=(Get-FileHash -LiteralPath $setup).Hash.ToLowerInvariant()
    Set-Content -LiteralPath ($setup+'.sha256') -Value "$h  TRENVOQ-1.5.1.5-Windows-Full-Setup.exe" -Encoding ascii
    Write-Host "FULL_1515_PACKAGE_READY sha256=$h"
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "setup_sha256=$h"
    exit 0
}
AssertHash $setup $env:SETUP_SHA
if ($Mode -eq 'Clean') {
    Install $setup 'full-1515-clean'
    CheckPayload
    Launch 'full-1515-clean-launch'
    if (-not (Test-Path -LiteralPath $profile -PathType Container)) { throw 'Expected profile not created' }
    Write-Host 'FULL_1515_CLEAN_INSTALL_AND_HEADLESS_LAUNCH_OK'
    exit 0
}

if ($Mode -eq 'Terminal') {
    # Recreate the prior, already qualified recovery path. Preserve the exact
    # terminal evidence; the 1515 installer may update only the registered
    # clean recovered 1514 root, not overwrite the old 1510.
    $legacy=(Resolve-Path '.ci/golden05/AuroraFox_Setup_Windows.exe').Path
    AssertHash $legacy 'e7bf6d262aab6ad72765df5a7bf30fea5631a160419a31f966cecaa062fa193e'
    Install $legacy 'exact-05-base'
    AssertHash $exe '3bb536dc6be8c0544b371221fee59edbc6fe19fcf9ebe8c36371b3bbe8ec8ebe'
    AssertHash $model $modelSha
    $maintenance=(Resolve-Path '.ci/golden1510/TRENVOQ-1.5.1.0-Windows-Maintenance.exe').Path
    AssertHash $maintenance 'a67fa59882d9f742b64131460120a7111432da48410d83df9733f3538442bafb'
    Install $maintenance 'exact-1510'
    $oldExe=$exe
    $oldHash='8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185'
    AssertHash $oldExe $oldHash
    $terminalRoot=& (Join-Path $here 'terminal-fixture.ps1') -InstallRoot $dest
    $journalBefore=@{}
    foreach ($entry in @(Get-ChildItem -LiteralPath $terminalRoot -File -Force)) { $journalBefore[$entry.Name]=(Get-FileHash -LiteralPath $entry.FullName).Hash }
    $baseFull=(Resolve-Path '.ci/base1514/TRENVOQ-1.5.1.4-Windows-Full-Setup.exe').Path
    AssertHash $baseFull 'd0b7a0a25f3c79e62a9f6bf4adf021b76fc26504338e6cf7099489b3379c3a47'
    Install $baseFull 'recover-exact-1514'
    $dest=Join-Path $env:LOCALAPPDATA 'Programs/TRENVOQ AI'
    $exe=Join-Path $dest 'AuroraFox.exe'
    $model=Join-Path $dest 'core_runtime/engine/aurorafox-core.gguf'
    $registered=(Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1').InstallLocation.TrimEnd('\')
    if ($registered -ne $dest) { throw 'Expected exact registered recovery root' }
    AssertHash $exe $base1514
    AssertHash $oldExe $oldHash
    foreach ($name in $journalBefore.Keys) { AssertHash (Join-Path $terminalRoot $name) $journalBefore[$name] }
} else { InstallBase1514 }
Launch 'exact-1514-profile' 
$junctionTarget=Join-Path $env:RUNNER_TEMP 'trenvoq-1515-redirected-profile'
if ((Test-Path -LiteralPath $junctionTarget) -or ((Get-Item -LiteralPath $profile).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Expected ordinary baseline profile' }
Move-Item -LiteralPath $profile -Destination $junctionTarget
[void](New-Item -ItemType Junction -Path $profile -Target $junctionTarget -ErrorAction Stop)
$chat=Join-Path $profile 'aurorafox_chats.json'
$fixture=@{active_chat_id='upgrade-smoke-1515';chats=@(@{id='upgrade-smoke-1515';title='Full 1515 synthetic sentinel';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
Set-Content -LiteralPath $chat -Value ($fixture | ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
$before=(Get-FileHash -LiteralPath $chat).Hash
$engine=Join-Path $dest 'core_runtime/engine/llama-server.exe'
$engineBefore=(Get-FileHash -LiteralPath $engine).Hash
Install $setup 'full-1515-over-1514'
CheckPayload
AssertHash $engine $engineBefore
AssertHash $chat $before
Launch 'full-1515-junction-launch'
if ((Get-Item -LiteralPath $profile).LinkType -ne 'Junction') { throw 'Profile junction replaced' }
$saved=Get-Content -LiteralPath $chat -Raw | ConvertFrom-Json
if (@($saved.chats | Where-Object { $_.id -eq 'upgrade-smoke-1515' -and $_.title -eq 'Full 1515 synthetic sentinel' }).Count -ne 1) { throw 'Synthetic chat lost after launch' }
Write-Host 'FULL_1515_EXACT_1514_REDIRECTED_PROFILE_MODEL_AND_HEADLESS_LAUNCH_OK'

if ($Mode -eq 'Terminal') {
    AssertHash $oldExe $oldHash
    foreach ($name in $journalBefore.Keys) { AssertHash (Join-Path $terminalRoot $name) $journalBefore[$name] }
    $regAfter=(Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1').InstallLocation.TrimEnd('\')
    if ($regAfter -ne $dest) { throw 'Recovered registration unexpectedly changed' }
    Write-Host 'FULL_1515_REGISTERED_RECOVERY_ROOT_1514_TO_1515_PRESERVED_OK'
}
