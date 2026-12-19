# Test only. The production anchor is immutable. A positive signed fixture uses
# a separately compiled scratch assembly and entropy-generated ephemeral key.
param([switch] $Native,[switch] $ActualInert,[string] $GodotConsole)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Native -and ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true')) {
    throw 'Native signed admission test requires a disposable Windows CI runner.'
}
if ($ActualInert -and (-not $Native -or -not $GodotConsole)) {
    throw 'The real product Boot check requires -Native -ActualInert -GodotConsole <path>.'
}
function Export-ActualInert([string] $Engine,[string] $Destination) {
    $project = Join-Path (Get-Location) 'project.godot'
    $presets = Join-Path (Get-Location) 'export_presets.cfg'
    $originalProject = [IO.File]::ReadAllText($project)
    $originalPresets = [IO.File]::ReadAllText($presets)
    if ($originalProject -notmatch '(?m)^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"\r?$' -or
        $originalProject -notmatch '(?m)^config/name="AuroraFox"\r?$') { throw 'Expected actual product project, not the debug overlay' }
    $versionRx = [regex]::new('(?m)^config/version="1\.5\.0\.5"(?=\r?$)')
    $changedProject = $versionRx.Replace($originalProject,'config/version="1.5.0.9"',1)
    if ($originalProject -ceq $changedProject) { throw 'Production fixture bridge version changed' }
    $first = [regex]::Match($originalPresets,'(?s)\A\[preset\.0\].*?(?=\[preset\.1\])')
    if (-not $first.Success -or -not $first.Value.Contains('name="Windows Desktop"')) { throw 'No exact Windows fixture export preset' }
    $features = [regex]::new('(?m)^custom_features=""(?=\r?$)')
    $changed = $features.Replace($first.Value,'custom_features="trenvoq_generation_secondary"',1)
    if ($changed -ceq $first.Value) { throw 'Missing old fixture custom_features line' }
    $versionLines = [regex]::new('(?m)^application/(file_version|product_version|modify_resources)=.*(?:\r?\n|\z)')
    $changed = $versionLines.Replace($changed,'').TrimEnd()
    $changed += [Environment]::NewLine + 'application/file_version="1.5.0.9"' + [Environment]::NewLine +
        'application/product_version="1.5.0.9"' + [Environment]::NewLine + 'application/modify_resources=true' +
        [Environment]::NewLine + [Environment]::NewLine
    try {
        [IO.File]::WriteAllText($project,$changedProject)
        [IO.File]::WriteAllText($presets,($changed + $originalPresets.Substring($first.Length)))
        & $Engine --headless --path . --export-debug 'Windows Desktop' $Destination
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Destination)) {
            throw 'Temporary actual Windows secondary export failed.'
        }
    } finally {
        [IO.File]::WriteAllText($project,$originalProject)
        [IO.File]::WriteAllText($presets,$originalPresets)
    }
}
$root = if ($Native) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$dir = Join-Path $root ('tqsign-' + [Guid]::NewGuid().ToString('N'))
$nativeFiles = @('windows_generation_signed_inventory.cs','windows_generation_staged_admission.cs','windows_generation_transfer_selection.cs','windows_managed_cache_storage.cs','windows_managed_cache_session.cs','windows_generation_materialize_stage.cs','windows_generation_sibling_preparation.cs','windows_generation_preparation_layout.cs','windows_generation_external_stage_pipeline.cs','windows_generation_external_inert.cs',
    'windows_generation_trial_containment.cs','windows_generation_inert_preflight.cs','windows_generation_pending_journal.cs')
$key = [Security.Cryptography.RSA]::Create(4096)
try {
    [void][IO.Directory]::CreateDirectory($dir)
    $embedded = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../update/native/windows_generation_signed_inventory.cs'))
    $keyLine = [regex]::new('(?m)private const string ReleaseDerBase64 = "([A-Za-z0-9+/=]+)";')
    if ($keyLine.Matches($embedded).Count -ne 1) { throw 'Expected one fixed production trust anchor' }
    $shipPem = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../update/release_public.pub'))
    $wanted = ($shipPem -replace '(?m)^-----[^\r\n]*','' -replace '\s','')
    if ($keyLine.Match($embedded).Groups[1].Value -cne $wanted) { throw 'Native anchor differs from shipped release public key' }

    Add-Type -TypeDefinition ($embedded + @'

namespace Trenvoq.Update.Native {
    public static class VerifyForeignKeyFixture {
        public static void Deny(byte[] payload,byte[] signature) {
            try { WindowsGenerationSignedInventory.ReadSignedManagedTarget(payload,signature,new Version(1,5,0,9)); }
            catch (IOException e) { if (e.Message != "Invalid release signature") throw;
                try { WindowsGenerationSignedInventory.ReadSignedManagedTransferCatalog(payload,signature,new Version(1,5,0,9)); }
                catch (IOException transfer) { if (transfer.Message == "Invalid release signature") return; throw; }
            }
            throw new IOException("Production code trusted a foreign fixture key");
        }
    }
}
'@)
    $body = [Text.Encoding]::UTF8.GetBytes('{"version":"1.5.0.9"}')
    $foreign = $key.SignData($body,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    [Trenvoq.Update.Native.VerifyForeignKeyFixture]::Deny($body,$foreign)

    $paths = [Collections.Generic.List[string]]::new()
    foreach ($name in $nativeFiles) {
        $text = [IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot '../update/native') $name))
        if ($name -eq 'windows_generation_materialize_stage.cs') {
            # Never compile the legacy in-root staging helper into product.
            $text = "#define TRENVOQ_INROOT_FIXTURE_ONLY" + [Environment]::NewLine + $text
        }
        if ($name -eq 'windows_generation_signed_inventory.cs') {
            # Change only a throwaway assembly, never a production source path.
            $fixtureKey = [Convert]::ToBase64String($key.ExportSubjectPublicKeyInfo())
            $text = $keyLine.Replace($text,('private const string ReleaseDerBase64 = "' + $fixtureKey + '";'),1)
        }
        $dest = Join-Path $dir $name
        [IO.File]::WriteAllText($dest,$text.Replace('Trenvoq.Update.Native','TrenvoqFixture.TrustedStage'))
        $paths.Add($dest)
    }
    $contract = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures/generation_signed_admission_fixture.cs'))
    $contractFile = Join-Path $dir 'generation_signed_admission_fixture.cs'
    [IO.File]::WriteAllText($contractFile,$contract.Replace('Trenvoq.Update.Native','TrenvoqFixture.TrustedStage'))
    $paths.Add($contractFile)
    $paths.Add((Join-Path $PSScriptRoot 'fixtures/generation_image_native_fixture.cs'))
    Add-Type -Path ($paths.ToArray())
    [TrenvoqSignedAdmissionFixture]::CheckEnvelope($key)
    [TrenvoqSignedAdmissionFixture]::CheckTransferCatalog($key)
    Write-Output 'TRENVOQ_WINDOWS_SIGNED_TRANSFER_CATALOG_OK reused_history=true whole_and_part_bounds=true malicious_metadata_refused=true'

    if ($Native) {
        $ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($dir)))
        if ($ntfs.DriveType -ne 'Fixed' -or $ntfs.DriveFormat -ne 'NTFS') { throw 'Fixed local NTFS required' }
        $compiler = Join-Path ([IO.Directory]::GetParent([Environment]::SystemDirectory).FullName) 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        if (-not (Test-Path -LiteralPath $compiler)) { throw 'Expected inbox Framework64 compiler' }
        $images = @{}
        foreach ($version in @('1.5.0.5','1.5.0.9')) {
            $code = 'using System.Reflection;[assembly: AssemblyVersion("{0}")][assembly: AssemblyFileVersion("{0}")] class Stub {{ static int Main() {{ return 1; }} }}' -f $version
            $source = Join-Path $dir ("stub-$version.cs")
            $binary = Join-Path $dir ("stub-$version.exe")
            [IO.File]::WriteAllText($source,$code)
            & $compiler /nologo /target:exe /optimize+ "/out:$binary" $source
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $binary)) { throw 'Synthetic PE compilation failed' }
            $images[$version] = $binary
        }
        $install = Join-Path $dir 'staging-fixture'
        [void][IO.Directory]::CreateDirectory($install)
        [TrenvoqSignedAdmissionFixture]::CheckTransferSource((Join-Path $dir 'source-selection'),$images['1.5.0.5'],$images['1.5.0.9'],$key)
        Write-Output 'TRENVOQ_WINDOWS_SIGNED_TRANSFER_SELECTION_OK pinned=true partial_reuse=true read_errors_denied=true model_untouched=true'
        $cacheAnchor=Join-Path $dir 'owned-managed-cache-anchor'
        . (Join-Path $PSScriptRoot '../update/windows_component_replace.ps1')
        Initialize-TrenvoqComponentReplaceIO
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($cacheAnchor)
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory((Join-Path $cacheAnchor 'managed-cache'))
        [TrenvoqSignedAdmissionFixture]::CheckCacheSession((Join-Path $dir 'cache-selection'),$images['1.5.0.5'],$images['1.5.0.9'],$cacheAnchor,$key)
        Write-Output 'TRENVOQ_WINDOWS_MANAGED_CACHE_SESSION_OK independent_selection=true resumed=true verified_whole=true sealed_reuse=true'
        $materialRoot=Join-Path $dir 'materialize-install'
        [void][IO.Directory]::CreateDirectory($materialRoot)
        $materialStore=Join-Path $materialRoot '.tq-generations'
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($materialStore)
        $voidStage=Join-Path $materialStore 'generation-0000000000000008'
        $materialStage=Join-Path $materialStore 'generation-0000000000000009'
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($voidStage)
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($materialStage)
        $materialCache=Join-Path $dir 'materialize-cache'
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($materialCache)
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory((Join-Path $materialCache 'managed-cache'))
        [TrenvoqSignedAdmissionFixture]::CheckMaterializeStage($materialRoot,$images['1.5.0.5'],$images['1.5.0.9'],$materialCache,$voidStage,$materialStage,$key)
        Write-Output 'TRENVOQ_WINDOWS_GENERATION_CACHE_TO_STAGE_OK fixed_only=true pending_only=true active=false model_profile_unchanged=true'
        $preparePeer=Join-Path $dir 'independently-private-preparation-peer'
        $unknownPeer=Join-Path $dir 'untrusted-inherited-peer'
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($preparePeer)
        [void][IO.Directory]::CreateDirectory($unknownPeer)
        [TrenvoqSignedAdmissionFixture]::CheckSiblingPreparation((Join-Path $dir 'sibling-legacy-root'),$images['1.5.0.5'],$preparePeer,$unknownPeer,$key)
        Write-Output 'TRENVOQ_WINDOWS_PRIVATE_SIBLING_PREP_OK fresh=true deterministic=true alias_reparse_refused=true legacy_root_untouched=true'
        [TrenvoqSignedAdmissionFixture]::CheckSiblingLayout((Join-Path $dir 'sibling-layout-legacy-root'),$images['1.5.0.5'],$images['1.5.0.9'],$preparePeer,$key)
        Write-Output 'TRENVOQ_WINDOWS_SIBLING_PREPARED_LAYOUT_OK signed=true exclusive_external_lease=true fresh_stage=true legacy_untouched=true active=false'
        $externalInertPeer=Join-Path $dir 'sip'
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($externalInertPeer)
        [TrenvoqSignedAdmissionFixture]::CheckExternalStagePipeline((Join-Path $dir 'sibling-external-pipeline'),$images['1.5.0.5'],$images['1.5.0.9'],$externalInertPeer,$key,$true,$false)
        Write-Output 'TRENVOQ_WINDOWS_SIGNED_EXTERNAL_INERT_SILENT_DENIED signed=true actual_child=true no_activation=true'
        Write-Output 'TRENVOQ_WINDOWS_SIGNED_EXTERNAL_STAGE_PIPELINE_OK cache=true exact_slot=true previous_unchanged=true model_profile_unchanged=true active=false'
        Write-Output 'TRENVOQ_WINDOWS_JOINED_SIBLING_INERT_SILENT_OK sealed_cache=true exact_stage=true bad_signature_no_write=true no_ready=true replay_denied=true active=false'
        [TrenvoqSignedAdmissionFixture]::CheckNtfs($install,$images['1.5.0.5'],$images['1.5.0.9'],$key)
        [TrenvoqSignedAdmissionFixture]::CheckPendingRecovery((Join-Path $dir 'journal-fixture'),$images['1.5.0.5'],$images['1.5.0.9'],$key)
        Write-Output 'TRENVOQ_WINDOWS_DURABLE_PENDING_OK owned=true reopened_signed_stage=true orphan_ignored=true corrupt_hold=true stale_active_unchanged=true no_pointer_authority=true'

        [TrenvoqSignedAdmissionFixture]::CheckInertRun((Join-Path $dir 'silent-fixture'),$images['1.5.0.5'],$images['1.5.0.9'],$key,$false)
        Write-Output 'TRENVOQ_WINDOWS_SIGNED_INERT_SILENT_DENIED signed=true actual_child=true pointer_unchanged=true'
        if ($ActualInert) {
            $product = Join-Path $dir 'production-secondary.exe'
            Export-ActualInert ((Resolve-Path $GodotConsole).Path) $product
            [TrenvoqSignedAdmissionFixture]::CheckExternalStagePipeline((Join-Path $dir 'sibling-actual-boot'),$images['1.5.0.5'],$product,$externalInertPeer,$key,$true,$true)
            Write-Output 'TRENVOQ_WINDOWS_JOINED_SIBLING_INERT_BOOT_OK sealed_cache=true actual_inert_boot=true replay_denied=true active=false'
            Write-Output 'TRENVOQ_WINDOWS_SIGNED_EXTERNAL_INERT_OK actual_boot=true native_pid=true natural_hold=true replay_denied=true no_activation=true'
            [TrenvoqSignedAdmissionFixture]::CheckInertRun((Join-Path $dir 'actual-fixture'),$images['1.5.0.5'],$product,$key,$true)
            Write-Output 'TRENVOQ_WINDOWS_SIGNED_OWNED_INERT_RUN_OK actual_boot=true native_pid=true signed_fixture=true natural_hold=true replay_denied=true pointer_unchanged=true'
        }
    }
    Write-Output ("TRENVOQ_WINDOWS_SIGNED_ADMISSION_SMOKE_OK platform_rsa=true production_foreign_key_denied=true fixture_key_isolated=true native=" + ([bool]$Native).ToString().ToLowerInvariant())
} finally {
    $key.Dispose()
    if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
}
