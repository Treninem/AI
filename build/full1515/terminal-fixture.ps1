# Disposable Windows only; force rollback through production replacement
# primitive using exact previously authenticated signed bytes and real EXEs.
# Not an ordinary-button qualification and never for a real profile.
param([Parameter(Mandatory)][string]$InstallRoot)
$ErrorActionPreference='Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') { throw 'Disposable hosted Windows is required' }
. ./update/windows_component_replace.ps1
$previous=(Join-Path $InstallRoot 'AuroraFox.exe')
$candidate=(Resolve-Path -LiteralPath '.ci/rollback1511/AuroraFox.exe').Path
$spec=@{manifest_sha256='98d24b59273df96ffdd41b7001a283a32257eef4646a35224f5bc7f1080031ba';old_sha256='8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185';new_sha256='8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99';old_bytes=107715992;new_bytes=107720480;base_version='1.5.1.0';target_version='1.5.1.1';nonce=('ab'*32)}
foreach ($pair in @(@($previous,$spec.old_sha256,$spec.old_bytes),@($candidate,$spec.new_sha256,$spec.new_bytes))) {
  if ((Get-FileHash -LiteralPath $pair[0]).Hash -ne $pair[1] -or (Get-Item -LiteralPath $pair[0]).Length -ne $pair[2]) { throw 'Exact rollback EXE pin mismatch' }
}
Initialize-TrenvoqComponentReplaceIO
$stage=Join-Path ([IO.Path]::GetDirectoryName($InstallRoot)) ('.trenvoq-staging-'+[guid]::NewGuid().ToString('N'))
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($stage)
Copy-Item -LiteralPath $candidate -Destination (Join-Path $stage 'AuroraFox.exe')
$lease=Open-TrenvoqComponentReplaceLease -InstallRoot $InstallRoot -StageRoot $stage -VerifiedSpec $spec
try {
  $envelope=[Convert]::FromBase64String((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'qualification-fixtures/signed-1511-envelope.b64') -Raw))
  $sha=[Security.Cryptography.SHA256]::Create()
  try { $actual=([BitConverter]::ToString($sha.ComputeHash($envelope))).Replace('-','').ToLowerInvariant() } finally { $sha.Dispose() }
  if ($actual -cne '1a9ba6e536614e0578c5798e7b2d7bb5caa90253e5730cdfe484e1acba713b4d') { throw 'Signed 1511 envelope mismatch' }
  $stream=[IO.File]::Open((Join-Path $lease.Root 'signed-input.bin'),'CreateNew','Write','None')
  try { $stream.Write($envelope,0,$envelope.Length);$stream.Flush($true) } finally { $stream.Dispose() }
  $begun=Invoke-TrenvoqComponentReplace -Lease $lease -Action Begin
  if ($begun.state -cne 'await_bound_startup') { throw 'Expected actual old-to-new executable swap' }
  $recovered=Invoke-TrenvoqComponentReplace -Lease $lease -Action Recover
  if ($recovered.state -cne 'old_ready_to_relaunch') { throw 'Expected actual old executable restoration' }
  if ((Get-FileHash -LiteralPath $previous).Hash -ne $spec.old_sha256 -or (Get-FileHash -LiteralPath $lease.Quarantine).Hash -ne $spec.new_sha256 -or (Get-FileHash -LiteralPath $lease.Prepared).Hash -ne (Get-FileHash -LiteralPath $lease.Restored).Hash) { throw 'Unexpected terminal rollback proof' }
  $root=$lease.Root
} finally { Close-TrenvoqComponentReplaceLease $lease }
Write-Host 'EXACT_1510_1511_FORCED_ROLLBACK_PRIMITIVE_OK'
return $root
