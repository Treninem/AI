# Test only. The production anchor is immutable. A positive signed fixture uses
# a separately compiled scratch assembly and entropy-generated ephemeral key.
param([switch] $Native,[switch] $ActualInert,[string] $GodotConsole,[switch] $DisposableMain,[switch] $CompileDisposableMainFixtureOnly,[switch] $JoinSidebarPointer,[switch] $VerifyOriginalReceivedLease)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Native -and ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
    -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true')) {
    throw 'Native signed admission test requires a disposable Windows CI runner.'
}
if ($ActualInert -and (-not $Native -or -not $GodotConsole)) {
    throw 'The real product Boot check requires -Native -ActualInert -GodotConsole <path>.'
}
if ($DisposableMain -and (!$Native -or !$ActualInert -or $CompileDisposableMainFixtureOnly)) {
    throw 'Disposable Main needs -Native -ActualInert -GodotConsole <pinned Windows console>'
}
if ($JoinSidebarPointer -and -not $DisposableMain) { throw 'Joined sidebar pointer needs the opt-in disposable Main trial' }
if ($VerifyOriginalReceivedLease -and (!$Native -or $ActualInert -or $DisposableMain -or $CompileDisposableMainFixtureOnly)) {
    throw 'Original received-lease proof requires -Native alone in the disposable Windows runner'
}
$wantFixtureAssembly=$DisposableMain -or $CompileDisposableMainFixtureOnly
$wantReceivedLease=$VerifyOriginalReceivedLease
function Invoke-FixtureGodot([string] $Engine,[string] $Phase,[string[]] $Arguments) {
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = (Resolve-Path -LiteralPath $Engine).Path
    $psi.WorkingDirectory = (Get-Location).Path
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    foreach ($arg in $Arguments) { $psi.ArgumentList.Add($arg) }
    $child = [Diagnostics.Process]::Start($psi)
    try {
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        $finished = $child.WaitForExit(180000)
        if (-not $finished) {
            $child.Kill($true)
            if (-not $child.WaitForExit(5000)) { throw "Godot fixture $Phase did not terminate" }
        }
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout,$stderr),5000)) {
            throw "Godot fixture $Phase logs did not close"
        }
        $rc = $child.ExitCode
        $log = $stdout.Result + [Environment]::NewLine + $stderr.Result
        # The editor can report resource/script errors and still return success on --import.
        $engineError = $log -match '(?m)^\s*(?:(?:SCRIPT|USER) )?ERROR:'
        Write-Host ('TRENVOQ_FIXTURE_GODOT_PHASE phase={0} pid={1} exit={2} nt_hex=0x{2:X8} completed={3} engine_error={4}' -f $Phase,$child.Id,$rc,$finished,$engineError)
        if (-not $finished -or $rc -ne 0 -or $engineError) {
            Write-Host ($log.TrimEnd())
            throw "Godot fixture $Phase failed; see stage and raw native exit above."
        }
        Write-Host (($log -split '\r?\n' | Select-Object -Last 10) -join [Environment]::NewLine)
    } finally { $child.Dispose() }
}
function Export-ActualInert([string] $Engine,[string] $Destination,[switch] $MainFixture) {
    $project = Join-Path (Get-Location) 'project.godot'
    $presets = Join-Path (Get-Location) 'export_presets.cfg'
    $originalProject = [IO.File]::ReadAllText($project)
    $originalPresets = [IO.File]::ReadAllText($presets)
    if ($originalProject -notmatch '(?m)^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"\r?$' -or
        $originalProject -notmatch '(?m)^config/name="AuroraFox"\r?$') { throw 'Expected actual product project, not the debug overlay' }
    if ($MainFixture -and $originalProject -match '(?m)^config/use_custom_user_dir\s*=\s*true\s*$') {
        throw 'Disposable Main requires the pinned default Godot scratch profile layout'
    }
    $versionRx = [regex]::new('(?m)^config/version="1\.5\.0\.5"(?=\r?$)')
    $changedProject = $versionRx.Replace($originalProject,'config/version="1.5.0.9"',1)
    if ($originalProject -ceq $changedProject) { throw 'Production fixture bridge version changed' }
    $first = [regex]::Match($originalPresets,'(?s)\A\[preset\.0\].*?(?=\[preset\.1\])')
    if (-not $first.Success -or -not $first.Value.Contains('name="Windows Desktop"')) { throw 'No exact Windows fixture export preset' }
    $features = [regex]::new('(?m)^custom_features=""(?=\r?$)')
    $tags=if($MainFixture){'trenvoq_generation_secondary,trenvoq_fixture_main_trial'}else{'trenvoq_generation_secondary'}
    $changed = $features.Replace($first.Value,('custom_features="'+$tags+'"'),1)
    if ($changed -ceq $first.Value) { throw 'Missing old fixture custom_features line' }
    $versionLines = [regex]::new('(?m)^application/(file_version|product_version|modify_resources)=.*(?:\r?\n|\z)')
    $changed = $versionLines.Replace($changed,'').TrimEnd()
    $changed += [Environment]::NewLine + 'application/file_version="1.5.0.9"' + [Environment]::NewLine +
        'application/product_version="1.5.0.9"' + [Environment]::NewLine + 'application/modify_resources=true' +
        [Environment]::NewLine + [Environment]::NewLine
    # Serialize ResourceImporter work only for this disposable editor run. The shipped
    # project and assets are unchanged; one import and one export, never a retry.
    if ($changedProject -match '(?m)^\[editor\]\s*$') { throw 'Fixture must not override an existing editor section' }
    $changedProject += "`n`n[editor]`nimport/use_multiple_threads=false`n"
    try {
        [IO.File]::WriteAllText($project,$changedProject)
        [IO.File]::WriteAllText($presets,($changed + $originalPresets.Substring($first.Length)))
        $common = @('--headless','--no-header','--path','.')
        Invoke-FixtureGodot $Engine 'preimport' ($common + @('--import'))
        if (-not (Test-Path -LiteralPath '.godot/imported' -PathType Container)) {
            throw 'Godot preimport did not create an import cache'
        }
        Invoke-FixtureGodot $Engine 'export' ($common + @('--export-debug','Windows Desktop',$Destination))
        if (-not (Test-Path -LiteralPath $Destination -PathType Leaf)) {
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
if ($wantReceivedLease) { $nativeFiles+= 'windows_generation_received_lease.cs' }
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

    function Replace-ExactFixtureText([string] $Text,[string] $From,[string] $To) {
        if ([regex]::Matches($Text,[regex]::Escape($From)).Count -ne 1) { throw 'Fixture source anchor changed' }
        return $Text.Replace($From,$To)
    }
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
        if ($wantFixtureAssembly) {
            switch ($name) {
                'windows_generation_external_inert.cs' {
                    $text=Replace-ExactFixtureText $text 'internal sealed class PostInertOwnership : IDisposable' 'internal sealed partial class PostInertOwnership : IDisposable'
                }
                'windows_generation_inert_preflight.cs' {
                    $text=Replace-ExactFixtureText $text 'private static uint NativePeerOwner(' 'internal static uint NativePeerOwner('
                }
                'windows_generation_trial_containment.cs' {
                    $text=Replace-ExactFixtureText $text 'string canonical, WindowsGenerationInertPreflight route, string isolatedEnvironment) {' 'string canonical, WindowsGenerationInertPreflight route, string isolatedEnvironment, StringBuilder fixtureCommand = null) {'
                    $text=Replace-ExactFixtureText $text 'var command = route == null ? null : route.CommandFor(path);' 'var command = fixtureCommand ?? (route == null ? null : route.CommandFor(path));'
                }
            }
        }
        $dest = Join-Path $dir $name
        [IO.File]::WriteAllText($dest,$text.Replace('Trenvoq.Update.Native','TrenvoqFixture.TrustedStage'))
        $paths.Add($dest)
    }
    $contract = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures/generation_signed_admission_fixture.cs'))
    if ($wantFixtureAssembly) {
        $contract=Replace-ExactFixtureText $contract 'public static class TrenvoqSignedAdmissionFixture' 'public static partial class TrenvoqSignedAdmissionFixture'
        $contract=Replace-ExactFixtureText $contract '                        handoff.RequireStillOwned();' '                        handoff.RequireStillOwned(); RunDisposableMainIfRequested(handoff);'
        $fixtureParent=Join-Path $dir 'fixture-main-parent.cs'
        $fixtureParentSource=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures/windows_generation/disposable_main_parent_fixture.cs'))
        [IO.File]::WriteAllText($fixtureParent,$fixtureParentSource.Replace('Trenvoq.Update.Native','TrenvoqFixture.TrustedStage'))
        $paths.Add($fixtureParent)
    }
    if ($wantReceivedLease) {
        $contract=Replace-ExactFixtureText $contract 'public static class TrenvoqSignedAdmissionFixture' 'public static partial class TrenvoqSignedAdmissionFixture'
        $receivedFixture=Join-Path $dir 'generation_received_owner_lease_fixture.cs'
        $receivedText=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures/generation_received_owner_lease_fixture.cs'))
        [IO.File]::WriteAllText($receivedFixture,$receivedText.Replace('Trenvoq.Update.Native','TrenvoqFixture.TrustedStage'))
        $paths.Add($receivedFixture)
    }
    $contractFile = Join-Path $dir 'generation_signed_admission_fixture.cs'
    [IO.File]::WriteAllText($contractFile,$contract.Replace('Trenvoq.Update.Native','TrenvoqFixture.TrustedStage'))
    $paths.Add($contractFile)
    $paths.Add((Join-Path $PSScriptRoot 'fixtures/generation_image_native_fixture.cs'))
    Add-Type -Path ($paths.ToArray())
    [TrenvoqSignedAdmissionFixture]::CheckRetainedCacheWire()
    Write-Output 'TRENVOQ_RETAINED_CACHE_DECODER_OK bounded=true replay_nonce_path_eof_denied=true windows_storage=false'
    [TrenvoqSignedAdmissionFixture]::CheckRetainedCacheRequest($key)
    Write-Output 'TRENVOQ_RETAINED_CACHE_REQUEST_OK native_signed_latest=true bytes_digest_version_bound=true windows_storage=false'
    if ($CompileDisposableMainFixtureOnly) {
        [TrenvoqSignedAdmissionFixture]::CheckDisposableMainPointerComparison()
        [TrenvoqSignedAdmissionFixture]::CheckSidebarIngressContract()
        Write-Output 'TRENVOQ_FIXTURE_SIDEBAR_INGRESS_BYTES_OK exact_length=true no_authority=true native_stage=false'
        Write-Output 'TRENVOQ_MAIN_POINTER_COMPARE_CONTRACT_OK previous_bytes_and_native_id=true kernel_transition=false'
        Write-Output 'TRENVOQ_DISPOSABLE_MAIN_PARENT_FIXTURE_COMPILE_OK production_gate=false windows_roundtrip=false'
        return
    }
    [TrenvoqSignedAdmissionFixture]::CheckDirectoryAnchor()
    Write-Output 'TRENVOQ_WINDOWS_DIRECTORY_ANCHOR_CONTRACT_OK mutable_length_ignored=true exact_path_volume_file_index=true file_length_still_strict=true'
    Write-Output 'TRENVOQ_WINDOWS_CASE_ALIAS_NEGATIVE_ORACLE_OK exact_denial=true other_identity_failure_not_swallowed=true'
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
        if ($wantReceivedLease) {
            . (Join-Path $PSScriptRoot '../update/windows_component_replace.ps1')
            Initialize-TrenvoqComponentReplaceIO
            $preparePeer=Join-Path $dir 'independently-private-preparation-peer'
            [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($preparePeer)
            [TrenvoqSignedAdmissionFixture]::CheckReceivedOwnerLease((Join-Path $dir 'received-lease-test-root'),$images['1.5.0.5'],$images['1.5.0.9'],$preparePeer,$key)
            Write-Output 'TRENVOQ_WINDOWS_DUPLICATED_ORIGINAL_LEASE_OK retained=true shared_denied=true readonly_denied=true wrong_id_denied=true released=true app_started=false'
            return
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
        if ($ActualInert -and !$DisposableMain) {
            $product = Join-Path $dir 'production-secondary.exe'
            Export-ActualInert ((Resolve-Path $GodotConsole).Path) $product
            [TrenvoqSignedAdmissionFixture]::CheckExternalStagePipeline((Join-Path $dir 'sibling-actual-boot'),$images['1.5.0.5'],$product,$externalInertPeer,$key,$true,$true)
            Write-Output 'TRENVOQ_WINDOWS_JOINED_SIBLING_INERT_BOOT_OK sealed_cache=true actual_inert_boot=true replay_denied=true active=false'
            Write-Output 'TRENVOQ_WINDOWS_POST_INERT_OWNERSHIP_OK exact_joined_observation=true retained_lease_and_artifacts=true replay_denied=true main=false active=false'
            Write-Output 'TRENVOQ_WINDOWS_SIGNED_EXTERNAL_INERT_OK actual_boot=true native_pid=true natural_hold=true replay_denied=true no_activation=true'
            [TrenvoqSignedAdmissionFixture]::CheckInertRun((Join-Path $dir 'actual-fixture'),$images['1.5.0.5'],$product,$key,$true)
            Write-Output 'TRENVOQ_WINDOWS_SIGNED_OWNED_INERT_RUN_OK actual_boot=true native_pid=true signed_fixture=true natural_hold=true replay_denied=true pointer_unchanged=true'
        }

        if ($DisposableMain) {
            $mainKey=[Security.Cryptography.RSA]::Create(4096)
            $firewallRules=@{}
            try {
                # Write only a private archive of exact checkout sources.
                $sourceRoot=(& git rev-parse --show-toplevel).Trim()
                if ($LASTEXITCODE -ne 0) { throw 'Cannot locate exact product source checkout' }
                $archive=Join-Path $dir 'main-fixture-project.zip'
                & git -c core.autocrlf=false -c core.eol=lf -C $sourceRoot archive --format=zip "--output=$archive" HEAD
                if ($LASTEXITCODE -ne 0) { throw 'Cannot archive exact product source' }
                $projectScratch=Join-Path $dir 'main-fixture-project'
                [IO.Compression.ZipFile]::ExtractToDirectory($archive,$projectScratch)
                $pins=@{
                    'startup/windows_generation_boot.gd'='5465f5c4945a41f024b57e8b4abf790eb191531a74f159843fdf7622f372c924'
                    'startup/windows_generation_startup_admission.gd'='6483a61f652a21ba253c0e81d24ecef40be23130c5d1d349b62d01196df22654'
                }
                foreach ($relative in $pins.Keys) {
                    $path=Join-Path $projectScratch $relative
                    $raw=[IO.File]::ReadAllBytes($path)
                    $rawHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($raw)).ToLowerInvariant()
                    if ($rawHash -cne $pins[$relative]) {
                        # Only normalize CRLF on the fixture copy. The exact
                        # pinned LF bytes must still match, or abort the test.
                        $strictUtf8=[Text.UTF8Encoding]::new($false,$true)
                        $clean=$strictUtf8.GetBytes($strictUtf8.GetString($raw).Replace("`r`n","`n"))
                        $cleanHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($clean)).ToLowerInvariant()
                        if ($cleanHash -cne $pins[$relative]) {
                            throw "Exact disposable startup overlay base hash mismatch for ${relative}: raw=$rawHash lf=$cleanHash"
                        }
                        [IO.File]::WriteAllBytes($path,$clean)
                    }
                }
                $fixtures=Join-Path $PSScriptRoot 'fixtures/windows_generation'
                & git -C $projectScratch apply --unidiff-zero (Join-Path $fixtures 'disposable-main-overlay.patch')
                if ($LASTEXITCODE -ne 0) { throw 'Disposable Main overlay did not apply' }
                $testFolder=Join-Path $projectScratch 'test_only'
                [void][IO.Directory]::CreateDirectory($testFolder)
                $gate=[IO.File]::ReadAllText((Join-Path $fixtures 'fixture_main_admission.gd.txt'))
                $gate=Replace-ExactFixtureText $gate '@TRENVOQ_FIXTURE_PUBLIC_KEY@' $mainKey.ExportSubjectPublicKeyInfoPem()
                [IO.File]::WriteAllText((Join-Path $testFolder 'fixture_main_admission.gd'),$gate)
                $product=Join-Path $dir 'disposable-main-version-1.5.0.9.exe'
                $engine=(Resolve-Path -LiteralPath $GodotConsole).Path
                Push-Location $projectScratch
                try { Export-ActualInert $engine $product -MainFixture } finally { Pop-Location }

                $guard=[Action[string,bool]]({
                    param([string] $image,[bool] $install)
                    if ($install) {
                        $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore)
                        if ($profiles.Count -ne 3 -or @($profiles | Where-Object { [string]$_.Enabled -cne 'True' }).Count -ne 0) {
                            throw 'Disposable Main requires active firewall profiles'
                        }
                        $name='TQ-Disposable-Main-'+[Guid]::NewGuid().ToString('N')
                        $firewallRules[$image]=$name
                        if ((Get-Service -Name MpsSvc).Status -ne 'Running') { throw 'Windows Firewall service is not running' }
                        # No prefixes or allow exceptions. The test only proceeds
                        # if this exact image can reach its kernel-verified IPv4
                        # loopback listener without weakening this rule.
                        $null=New-NetFirewallRule -Name $name -DisplayName $name -PolicyStore PersistentStore -Direction Outbound -Action Block -Profile Any -Enabled True -Program $image -RemoteAddress Any -Protocol Any
                        $active=Get-NetFirewallRule -Name $name -PolicyStore ActiveStore
                        $filter=Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $active
                        $addresses=Get-NetFirewallAddressFilter -AssociatedNetFirewallRule $active
                        $ports=Get-NetFirewallPortFilter -AssociatedNetFirewallRule $active
                        if ($active.Action -ne 'Block' -or $active.Direction -ne 'Outbound' -or [string]$active.Enabled -cne 'True' -or
                            [string]$active.Profile -ne 'Any' -or $filter.Program -ine $image -or
                            (@($addresses.LocalAddress) -join ',') -ne 'Any' -or
                            (@($addresses.RemoteAddress) -join ',') -ne 'Any' -or
                            [string]$ports.Protocol -ne 'Any') {
                            throw 'Disposable Main outbound isolation did not bind'
                        }
                    } elseif($firewallRules.ContainsKey($image)) {
                        Remove-NetFirewallRule -Name $firewallRules[$image] -PolicyStore PersistentStore -ErrorAction SilentlyContinue
                        $firewallRules.Remove($image)
                    }
                }.GetNewClosure())
                $feed=$null
                if ($JoinSidebarPointer) {
                    $joinedBench=Join-Path $env:RUNNER_TEMP ('tq-joined-'+[Guid]::NewGuid().ToString('N'))
                    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($joinedBench)
                    $joinedWire=Join-Path $joinedBench 'wire'
                    [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($joinedWire)
                    $sidebarRunner=Join-Path $PSScriptRoot 'windows_managed_loopback_native_smoke.ps1'
                    $feed=[TrenvoqSignedAdmissionFixture+PrepareFixtureSidebarFeed]({
                        param([byte[]]$raw,[byte[]]$sig,[string]$keyPem,[byte[]]$proof,$parts)
                        [IO.File]::WriteAllBytes((Join-Path $joinedWire 'latest.json'),$raw)
                        [IO.File]::WriteAllBytes((Join-Path $joinedWire 'latest.sig'),$sig)
                        [IO.File]::WriteAllText((Join-Path $joinedWire 'public.pem'),$keyPem)
                        [IO.File]::WriteAllBytes((Join-Path $joinedWire 'proof.json'),$proof)
                        foreach ($part in $parts.GetEnumerator()) {
                            if ($part.Key -cnotmatch '^tq-v2-[0-9a-f]{64}[.]part-[0-9]{3}$') { throw 'Unexpected parent part leaf' }
                            [IO.File]::WriteAllBytes((Join-Path $joinedWire $part.Key),$part.Value)
                        }
                        # Child stdout and stage marker are diagnostics only. Native ingest below
                        # independently verifies every sealed byte under the same retained lease.
                        & $sidebarRunner -Godot $engine -NativePointer -JoinedFixtureBench $joinedBench | Out-Host
                        return [TrenvoqSignedAdmissionFixture+OpenFixtureSidebarBlob]({
                            param([string]$digest,[long]$length)
                            if ($digest -cnotmatch '^[0-9a-f]{64}$' -or $length -lt 1 -or $length -gt 134217728) {
                                throw 'Unexpected native selected blob'
                            }
                            $path=Join-Path $joinedWire ('sealed-'+$digest)
                            if (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                                throw 'Fixture ingress refused a reparse point'
                            }
                            $stream=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
                            if ($stream.Length -ne $length) { $stream.Dispose(); throw 'Wrong joined cache length' }
                            return $stream
                        }.GetNewClosure())
                    }.GetNewClosure())
                }
                foreach($mode in $(if ($JoinSidebarPointer) { @(0) } else { @(1,2,3,0) })) {
                    [TrenvoqSignedAdmissionFixture]::CheckDisposableMainTrial((Join-Path $dir "main-fixture-$mode"),$images['1.5.0.5'],$product,$externalInertPeer,$key,$mainKey,$guard,$mode,$null,$feed)
                    Write-Output "TRENVOQ_DISPOSABLE_MAIN_CASE_OK mode=$mode shared_private_peer=true"
                }
                if ($JoinSidebarPointer) {
                    Write-Output 'TRENVOQ_WINDOWS_CLICK_JOINED_MAIN_POINTER_OK real_click=true parent_signed=true native_seal=true private_fixture_only=true'
                } else {
                Write-Output 'TRENVOQ_DISPOSABLE_OWNED_MAIN_TRIAL_OK same_image_after_inert=true native_pid_birth_file=true scope_profile_only=true wrong_and_no_proof_denied=true actual_main=true active=false'
                }
            } finally {
                foreach($rule in $firewallRules.Values) {
                    Remove-NetFirewallRule -Name $rule -PolicyStore PersistentStore -ErrorAction SilentlyContinue
                }
                $mainKey.Dispose()
            }
        }
    }
    Write-Output ("TRENVOQ_WINDOWS_SIGNED_ADMISSION_SMOKE_OK platform_rsa=true production_foreign_key_denied=true fixture_key_isolated=true native=" + ([bool]$Native).ToString().ToLowerInvariant())
} finally {
    $key.Dispose()
    if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$true) }
}
