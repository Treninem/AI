[CmdletBinding()]
param([string] $NativeDispatcherExe,[switch] $ProvisionEmbedded)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if($ProvisionEmbedded -and !$NativeDispatcherExe){throw 'Supply the exact diagnostic NativeAOT fixture PE for kernel provisioning'}

if ($NativeDispatcherExe -and (!$IsWindows -or !$env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true')) {
    throw 'External dispatcher kernel check requires a disposable Windows Actions runner'
}
$base=if($NativeDispatcherExe){$env:RUNNER_TEMP}else{[IO.Path]::GetTempPath()}
$root=Join-Path $base ('tq-external-dispatcher-'+[Guid]::NewGuid().ToString('N'))
$native=Join-Path $PSScriptRoot '../update/native'
$list=@('windows_generation_signed_inventory.cs','windows_generation_staged_admission.cs','windows_generation_transfer_selection.cs',
    'windows_managed_cache_storage.cs','windows_managed_cache_session.cs','windows_generation_materialize_stage.cs',
    'windows_generation_sibling_preparation.cs','windows_generation_preparation_layout.cs','windows_generation_external_stage_pipeline.cs',
    'windows_generation_trial_containment.cs','windows_generation_inert_preflight.cs','windows_generation_pending_journal.cs',
    'windows_managed_dispatcher_owner.cs','windows_generation_preparation_dispatcher.cs','windows_generation_embedded_dispatcher_provision.cs')
$key=[Security.Cryptography.RSA]::Create(4096)
try {
    [void][IO.Directory]::CreateDirectory($root)
    $anchor=[regex]'(ReleaseDerBase64\s*=\s*")[A-Za-z0-9+/=]+(")'
    $pub=[Convert]::ToBase64String($key.ExportSubjectPublicKeyInfo())
    $fixture=Join-Path $PSScriptRoot 'fixtures/windows_generation_external_dispatcher_fixture.cs'
    $paths=[Collections.Generic.List[string]]::new()
    foreach($name in $list){
        $body=[IO.File]::ReadAllText((Join-Path $native $name))
        if($name -eq 'windows_generation_signed_inventory.cs'){
            if($anchor.Matches($body).Count -ne 1){throw 'Expected fixed trust anchor'}
            $body=$anchor.Replace($body,('${1}'+$pub+'${2}'),1)
        }
        $dest=Join-Path $root $name
        [IO.File]::WriteAllText($dest,$body)
        $paths.Add($dest)
    }
    $paths.Add($fixture)
    $paths.Add((Join-Path $PSScriptRoot 'fixtures/windows_generation_embedded_dispatcher_provision_fixture.cs'))
    Add-Type -Path ($paths.ToArray())
    [TrenvoqExternalDispatcherFixture]::CheckBundle($key)
    [TrenvoqExternalDispatcherFixture]::CheckAuthenticatedDispatcherFrame($key)
    Write-Output 'TRENVOQ_OWNED_DISPATCHER_EXACT_TARGET_FRAME_OK signed_bytes=true fixed_operation=true verdict_diagnostic=true'
    [TrenvoqExternalDispatcherFixture]::CheckEmbeddedDirectoryAnchor()
    Write-Output 'TRENVOQ_EMBEDDED_DISPATCHER_DIR_PIN_OK directory_length_mutable=true exact_path=true volume=true both_file_id_halves=true regular_file_size_strict=true'
    [TrenvoqExternalDispatcherFixture]::CheckEmbeddedResource()
    Write-Output 'TRENVOQ_EMBEDDED_DISPATCHER_PE_RESOURCE_OK bounded=true exact_lang=true foreign_digest_denied=true torn_table_denied=true'
    Write-Output 'TRENVOQ_EXTERNAL_DISPATCHER_BUNDLE_OK bound_bridge=true exact_target_raw=true tamper_denied=true isolated_trust=true'
    if($NativeDispatcherExe){
        $compiler=Join-Path ([IO.Directory]::GetParent([Environment]::SystemDirectory).FullName) 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        if(!(Test-Path -LiteralPath $compiler -PathType Leaf)){throw 'Expected inbox Framework64 compiler for fixture'}
        $source=Join-Path $root 'old.cs'
        $pe=Join-Path $root 'old.exe'
        [IO.File]::WriteAllText($source,'using System.Reflection;[assembly: AssemblyVersion("1.5.0.5")][assembly: AssemblyFileVersion("1.5.0.5")] class Old { static int Main() { return 1; } }')
        & $compiler /nologo /target:exe /platform:x64 /optimize+ "/out:$pe" $source
        if($LASTEXITCODE -ne 0 -or ![IO.File]::Exists($pe)){throw 'Cannot build exact fixture predecessor PE'}
        $helper=(Resolve-Path -LiteralPath $NativeDispatcherExe).Path
        if($ProvisionEmbedded){
            [TrenvoqExternalDispatcherFixture]::NativeEmbeddedProvision($root,$pe,$helper,$key)
            Write-Output 'TRENVOQ_EMBEDDED_DISPATCHER_PROVISION_OK signed_resource=true fixed_external_slot=true torn_denied=true replay_denied=true launched=false'
        } else {
        [TrenvoqExternalDispatcherFixture]::Native($root,$pe,$helper,$key)
        Write-Output 'TRENVOQ_EXTERNAL_DISPATCHER_OWNED_ROUNDTRIP_OK external_lease=true prior_untouched=true no_pending=true private_pipes=true exact_target_frame=true production_key_fixture_denied=true replay_denied=true activation=false persistent_transport_negative=true cancelled_before_launch=true'
        }
    }
} finally { $key.Dispose(); if(Test-Path -LiteralPath $root){Remove-Item -Recurse -Force -LiteralPath $root} }
