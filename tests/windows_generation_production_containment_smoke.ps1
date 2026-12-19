# Disposable native test for the production containment implementation itself.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}
$source = @(
    (Join-Path $PSScriptRoot '../update/native/windows_generation_trial_containment.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_inert_preflight.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_staged_admission.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_pending_journal.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_transfer_selection.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_managed_cache_storage.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_managed_cache_session.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_materialize_stage.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_sibling_preparation.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_preparation_layout.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_external_stage_pipeline.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_external_inert.cs'),
    (Join-Path $PSScriptRoot '../update/native/windows_generation_signed_inventory.cs'),
    (Join-Path $PSScriptRoot 'fixtures/generation_image_native_fixture.cs'),
    (Join-Path $PSScriptRoot 'fixtures/generation_production_trial_entry_fixture.cs')
)
Add-Type -Path $source
$root = Join-Path $env:RUNNER_TEMP ('tqjob-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($root)))
if ($ntfs.DriveType -ne 'Fixed' -or $ntfs.DriveFormat -ne 'NTFS') { throw 'Fixed local NTFS required' }
try {
    [void][IO.Directory]::CreateDirectory($root)
    try { [TrenvoqProductionTrialEntryFixture]::Check($root,(Join-Path ([Environment]::SystemDirectory) 'cmd.exe')) }
    catch { Write-Output ($_.Exception.ToString()); throw }
    Write-Output 'TRENVOQ_WINDOWS_PRODUCTION_TRIAL_CONTAINMENT_OK native_job_list=true keep_lease=true sibling_denied=true wrong_lease_denied=true killed_on_last_job_close=true child_never_resumed=true routed_no_ready_denied=true'
} finally {
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
