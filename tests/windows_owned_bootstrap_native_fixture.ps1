[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Editor,
    [Parameter(Mandatory)][string]$Python,
    [Parameter(Mandatory)][string]$NativeHelper,
    [Parameter(Mandatory)][string]$HelperSha,
    [Parameter(Mandatory)][string]$HelperCommit
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Require([bool]$ok,[string]$reason) { if (!$ok) { throw $reason } }
Require ($IsWindows -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and
    $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/review/trenvoq-managed-native-recovery' -and
    -not [string]::IsNullOrWhiteSpace($env:RUNNER_TEMP)) 'Exact review-only Windows Actions fixture required'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$source=(Resolve-Path -LiteralPath $Source).Path
$editor=(Resolve-Path -LiteralPath $Editor).Path
$py=(Resolve-Path -LiteralPath $Python).Path
$runner=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path
Require ((& git -C $root rev-parse HEAD).Trim() -ceq $env:GITHUB_SHA) 'Wrong review source'
Require ((& git -C $source rev-parse HEAD).Trim() -ceq 'a13da4feb8d8aefc283c3763d33a2f170a18d541') 'Wrong official Godot source'
Require ((& $editor --version) -match '^4\.7\.1\.stable\.official\.a13da4feb$') 'Wrong official editor'
Require ((& $py -c 'import SCons; print(SCons.__version__)').Trim() -ceq '4.9.1') 'Wrong SCons'
$helper=Get-Item -LiteralPath $NativeHelper
Require ($HelperCommit -ceq $env:GITHUB_SHA -and $HelperSha -cmatch '^[0-9a-f]{64}$' -and
    $helper.Name -ceq 'TrenvoqManagedDispatcher.exe' -and $helper.Directory.Parent.FullName -ieq $runner -and
    $helper.Directory.Name -cmatch '^tq-static-rcdata-custody-[0-9a-f]{32}$' -and
    -not ($helper.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
    -not ($helper.Directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Missing exact same-job helper'
$receipt=Get-Content -Raw -LiteralPath (Join-Path $helper.Directory.FullName 'fixture-receipt.json') | ConvertFrom-Json
Require ($receipt.schema -ceq 'trenvoq.windows.static.fixture.receipt.v1' -and $receipt.commit -ceq $env:GITHUB_SHA -and
    $receipt.sha256 -ceq $HelperSha -and $receipt.image -ceq $helper.Name -and $receipt.rid -ceq 'win-x64' -and
    $receipt.sdk -ceq '10.0.405' -and $receipt.ilcompiler -ceq '10.0.16' -and $receipt.runtime_requested -ceq '10.0.16' -and
    (Get-FileHash -LiteralPath $helper.FullName).Hash.ToLowerInvariant() -ceq $HelperSha) 'Unverified helper custody'

$work=Join-Path $runner ('tq-owned-bootstrap-'+[Guid]::NewGuid().ToString('N'))
$moduleDir=Join-Path $work 'modules'
$module=Join-Path $moduleDir 'trenvoq_windows_managed_native'
$project=Join-Path $work 'project'
$wire=Join-Path $work 'wire'
$profile=Join-Path $work 'profile'
$log=Join-Path $work 'fixture.log'
$drop=Join-Path $work 'drop'
$utf8=[Text.UTF8Encoding]::new($false)
$local=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData,[Environment+SpecialFolderOption]::DoNotVerify)
Require (-not [string]::IsNullOrWhiteSpace($local) -and [IO.Path]::IsPathFullyQualified($local)) 'Native test account has no LocalAppData'
$local=(Resolve-Path -LiteralPath $local).Path
$programs=Join-Path $local 'Programs'
$install=Join-Path $programs 'AuroraFox'
$peer=Join-Path $local 'TRENVOQ.ManagedUpdate'
$installed=Join-Path $install 'AuroraFox.exe'
$madePrograms=$false
$madeInstall=$false
$madePeer=$false
$child=$null
$oldAppData=$env:APPDATA
$oldWire=$env:TRENVOQ_NATIVE_PROOF_WIRE
$key=[Security.Cryptography.RSA]::Create(4096)
function Put([string]$path,[string]$value) { [IO.File]::WriteAllText($path,$value,$utf8) }
function SignFixture([byte[]]$bytes) {
    return ,$key.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
}
function Transform-Once([string]$text,[string]$anchor,[string]$replacement) {
    Require ([regex]::Matches($text,[regex]::Escape($anchor)).Count -eq 1) "Unexpected fixture compile anchor"
    return $text.Replace($anchor,$replacement)
}
try {
    Require (!(Test-Path -LiteralPath $install) -and !(Test-Path -LiteralPath $peer)) 'Refuse existing install or peer'
    foreach ($directory in @($moduleDir,$project,$wire,$profile,$drop)) { [void][IO.Directory]::CreateDirectory($directory) }
    Copy-Item -LiteralPath (Join-Path $root 'native/godot_modules/trenvoq_windows_managed_native') -Destination $module -Recurse
    $header=Join-Path $module 'release_trust.h'
    $sourceHeader=[IO.File]::ReadAllText($header)
    $pattern=[regex]'(?s)-----BEGIN PUBLIC KEY-----.*?-----END PUBLIC KEY-----'
    $keyAnchor=$pattern.Match($sourceHeader)
    Require ($pattern.Matches($sourceHeader).Count -eq 1 -and
        (($keyAnchor.Value -replace '\s','') -ceq ([IO.File]::ReadAllText((Join-Path $root 'update/release_public.pub')) -replace '\s',''))) 'Unexpected product signing anchor'
    Put $header ($pattern.Replace($sourceHeader,([Text.RegularExpressions.MatchEvaluator]{param($m) $key.ExportSubjectPublicKeyInfoPem().Trim()}),1))
    [IO.File]::AppendAllText((Join-Path $module 'SCsub'),([Environment]::NewLine + 'env_modules.Append(CPPDEFINES=["TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED"])' + [Environment]::NewLine),$utf8)
    $register=Join-Path $module 'register_types.cpp'
    $text=[IO.File]::ReadAllText($register)
    $text=Transform-Once $text '#include "register_types.h"' ('#include "register_types.h"' + [Environment]::NewLine + '#include "owned_bootstrap.h"')
    $anchor='static void _bind_methods() {'
    $text=Transform-Once $text $anchor ($anchor + [Environment]::NewLine + @'
        ClassDB::bind_method(D_METHOD("check_bootstrap_fixture", "bundle", "bundle_sig", "target", "target_sig"), &TrenvoqWindowsManagedNative::check_bootstrap_fixture);
'@)
    $anchor='bool managed_update_ready() const { return false; }'
    $text=Transform-Once $text $anchor ($anchor + [Environment]::NewLine + @'
        int check_bootstrap_fixture(const PackedByteArray &bundle,const PackedByteArray &bsig,const PackedByteArray &target,const PackedByteArray &tsig) {
            auto fused=trenvoq_owned_bootstrap::ParentPins::open_read_only(bundle,bsig,target,tsig);
            if(!fused) return 0;
            return fused->materialize_then_discard_for_fixture()?2:1;
        }
'@)
    Put $register $text

    # Compile the actual PE resource writer and its production internal
    # reader into one unit, *before* any SCons work. Reference to a separate
    # assembly would not make the reader's internal type/method accessible.
    $nativeFiles=@(
        'windows_generation_signed_inventory.cs','windows_generation_staged_admission.cs',
        'windows_generation_trial_containment.cs','windows_generation_inert_preflight.cs',
        'windows_generation_pending_journal.cs','windows_generation_transfer_selection.cs',
        'windows_managed_cache_storage.cs','windows_managed_cache_session.cs',
        'windows_generation_materialize_stage.cs','windows_generation_sibling_preparation.cs',
        'windows_generation_preparation_layout.cs','windows_generation_external_stage_pipeline.cs',
        'windows_generation_external_inert.cs','windows_managed_dispatcher_owner.cs',
        'windows_generation_preparation_dispatcher.cs','windows_generation_embedded_dispatcher_provision.cs'
    )
    $rcSources=@($nativeFiles | ForEach-Object { Join-Path (Join-Path $root 'update/native') $_ })
    $rcSources+=Join-Path $root 'tests/fixtures/windows_generation_static_rcdata_fixture.cs'
    foreach($entry in $rcSources) { Require (Test-Path -LiteralPath $entry -PathType Leaf) 'Missing exact resource fixture source' }
    Add-Type -Path $rcSources
    $writerType=[Trenvoq.Tests.StaticBridgeResourceFixture]
    $readerType=$writerType.Assembly.GetType('Trenvoq.Update.Native.WindowsGenerationStagedAdmission+SiblingPreparation+PreparedLayout',$true)
    Require ($readerType.Assembly -eq $writerType.Assembly -and $null -ne $readerType.GetMethod(
        'ReadOwnedDispatcherResource',[Reflection.BindingFlags]'Static,NonPublic')) 'Production RCDATA reader is not in the exact fixture unit'
    $helperBytes=[Trenvoq.Tests.StaticBridgeResourceFixture]::ReadPinnedHelper($helper.FullName,$HelperSha)
    # The official archive SHA was pinned by the job. Probe numeric RCDATA and
    # native VERSIONINFO on a throwaway copy of that PE, not on the editor or
    # on a production/cached build. This runs the actual internal reader.
    Require ($editor.EndsWith('_console.exe',[StringComparison]::OrdinalIgnoreCase)) 'Expected pinned official console editor'
    $stockEditor=$editor.Substring(0,$editor.Length-12)+'.exe'
    Require (Test-Path -LiteralPath $stockEditor -PathType Leaf) 'Missing matching pinned official editor PE'
    $preflightFolder=Join-Path $work 'rcdata-preflight'
    [void][IO.Directory]::CreateDirectory($preflightFolder)
    $preflightImage=Join-Path $preflightFolder 'fixture-static-debug.exe'
    [IO.File]::Copy($stockEditor,$preflightImage)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($preflightImage,$helperBytes,$HelperSha)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::AssertExactResourceAndVersion($preflightImage,$helperBytes.Length,$HelperSha)
    Require ($null -ne [IO.FileSystemAclExtensions].GetMethod('Create',[Type[]]@(
        [IO.DirectoryInfo],[Security.AccessControl.DirectorySecurity]
    ))) 'Protected directory creation API unavailable'
    Write-Output 'TRENVOQ_WINDOWS_RCDATA_PREFLIGHT_OK same_assembly=true actual_reader=true native_version=1.5.0.5 exact_helper=true before_link=true'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures/windows_owned_bootstrap_native_probe.gd') -Destination (Join-Path $project 'probe.gd')
    Put (Join-Path $project 'project.godot') @'
config_version=5
[application]
config/name="TQOwnedBootstrapNativeFixture"
run/main_scene="res://main.tscn"
[editor]
import/use_multiple_threads=false
[rendering]
renderer/rendering_method="gl_compatibility"
'@
    . (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
    $quote=[char]34
    $projectArgs=@('--headless','--path',($quote+$project+$quote))
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--check-only','--script','res://probe.gd')) -Phase 'combined-owned-bootstrap-parse' -TimeoutSeconds 60
    Require ($code -eq 0) 'Owned fixture GDScript preflight failed'
    Push-Location $source
    try {
        $nativeBuild=@('platform=windows','arch=x86_64','target=template_debug','d3d12=no',"custom_modules=$moduleDir",'-j4')
        # Generate the known pinned Godot headers before compiling the exact
        # three fixture-bearing translation units, without building any renderer.
        $headers=@('core/version_generated.gen.h','core/object/gdvirtual.gen.h',
            'core/profiling/profiling.gen.h','core/extension/gdextension_interface.gen.h',
            'core/extension/gdextension_interface_dump.gen.h','core/extension/ext_wrappers.gen.h',
            'core/disabled_classes.gen.h','modules/modules_enabled.gen.h')
        & $py -m SCons @nativeBuild @headers
        if($LASTEXITCODE -ne 0){throw 'Pinned native generated header preflight failed'}
        $objects=@(@('managed_inventory','register_types','release_trust') | ForEach-Object {
            "bin/obj/external/trenvoq_windows_managed_native/$($_).windows.template_debug.x86_64.o"
        })
        & $py -m SCons @nativeBuild @objects
        if($LASTEXITCODE -ne 0 -or @($objects | Where-Object { !(Test-Path -LiteralPath $_ -PathType Leaf) }).Count -ne 0){
            throw 'Exact fixture-bearing native objects did not compile'
        }
        Write-Output 'TRENVOQ_WINDOWS_FIXTURE_OBJECT_PREFLIGHT_OK godot=a13da4feb windows_x64=true module_units=3 no_link=true'
        & $py -m SCons @nativeBuild
        if($LASTEXITCODE -ne 0){throw 'Static native Windows compile failed'}
    } finally { Pop-Location }
    $template=Join-Path $source 'bin/godot.windows.template_debug.x86_64.exe'
    Require (Test-Path -LiteralPath $template -PathType Leaf) 'Missing exact static template'
    $templateCopy=Join-Path $drop 'fixture-static-debug.exe'
    [IO.File]::Copy($template,$templateCopy)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($templateCopy,$helperBytes,$HelperSha)

    Put (Join-Path $project 'main.tscn') @'
[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://probe.gd" id="1"]
[node name="Probe" type="Node"]
script=ExtResource("1")
'@
    $preset=@'
[preset.0]
name="Fixture"
platform="Windows Desktop"
runnable=true
custom_features="trenvoq_owned_bootstrap_fixture"
export_filter="all_resources"
include_filter=""
exclude_filter=""
[preset.0.options]
custom_template/debug="@TEMPLATE@"
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
application/modify_resources=false
'@
    Put (Join-Path $project 'export_presets.cfg') ($preset.Replace('@TEMPLATE@',$templateCopy.Replace('\','/')))
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--import')) -Phase 'combined-owned-bootstrap-import' -TimeoutSeconds 180
    Require ($code -eq 0) 'Owned fixture import failed'
    $exe=Join-Path $drop 'AuroraFox.exe'
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--export-debug','Fixture',($quote+$exe+$quote))) -Phase 'combined-owned-bootstrap-export' -TimeoutSeconds 180
    Require ($code -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) 'Owned fixture export failed'
    [Trenvoq.Tests.StaticBridgeResourceFixture]::AssertExactResourceAndVersion($exe,$helperBytes.Length,$HelperSha)
    $imageSha=(Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant()
    # Full authenticated test manifest; no locator or transport authority goes to native C++.
    $target=$utf8.GetBytes((@{schema_version=2;channel='stable';version='1.5.0.9';windows_managed=@{
        schema='trenvoq.windows.managed.v2';layout='trenvoq.windows.managed-core.v1';target_version='1.5.0.9';
        target_commit=('a'*40);min_compatible_version='1.5.0.5';managed_files=@(
            @{path='AuroraFox.exe';size=1;sha256=('a'*64)},@{path='api/install_api.ps1';size=1;sha256=('a'*64)},@{path='computer/install_computer.ps1';size=1;sha256=('a'*64)}
        );blobs=@{('a'*64)=@{}}
    }}|ConvertTo-Json -Compress -Depth 10))
    $targetHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($target)).ToLowerInvariant()
    $meta=@{schema='trenvoq.windows.dispatcher.bundle.v2';channel='stable';bridge_version='1.5.0.5';bridge_sha256=$imageSha;
        target_version='1.5.0.9';target_manifest_sha256=$targetHash;
        helper=@{path='TrenvoqManagedDispatcher.exe';size=$helperBytes.Length;sha256=$HelperSha}}
    $bundle=$utf8.GetBytes(($meta|ConvertTo-Json -Compress -Depth 6))
    $meta.bridge_sha256='0'*64
    $wrong=$utf8.GetBytes(($meta|ConvertTo-Json -Compress -Depth 6))
    [IO.File]::WriteAllBytes((Join-Path $wire 'target.json'),$target)
    [IO.File]::WriteAllBytes((Join-Path $wire 'target.sig'),(SignFixture $target))
    [IO.File]::WriteAllBytes((Join-Path $wire 'bundle.json'),$bundle)
    [IO.File]::WriteAllBytes((Join-Path $wire 'bundle.sig'),(SignFixture $bundle))
    [IO.File]::WriteAllBytes((Join-Path $wire 'wrong-bundle.json'),$wrong)
    [IO.File]::WriteAllBytes((Join-Path $wire 'wrong-bundle.sig'),(SignFixture $wrong))

    if (!(Test-Path -LiteralPath $programs)) { [void][IO.Directory]::CreateDirectory($programs); $madePrograms=$true }
    Require (!(Test-Path -LiteralPath $install) -and !(Test-Path -LiteralPath $peer)) 'Pre-existing state appeared'
    [void][IO.Directory]::CreateDirectory($install)
    $madeInstall=$true
    foreach($d in @('api','computer')) { [void][IO.Directory]::CreateDirectory((Join-Path $install $d)) }
    [IO.File]::Copy($exe,$installed)
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm("O:$($sid)D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;$sid)")
    [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($peer),$acl)
    $madePeer=$true
    $env:APPDATA=$profile
    $env:TRENVOQ_NATIVE_PROOF_WIRE=$wire
    $psi=[Diagnostics.ProcessStartInfo]::new($installed)
    $psi.WorkingDirectory=$drop
    $psi.UseShellExecute=$false
    foreach($item in @('--headless','--log-file',$log)) { $psi.ArgumentList.Add($item) }
    foreach($n in @('GITHUB_ENV','GITHUB_OUTPUT','GITHUB_TOKEN','GH_TOKEN','ACTIONS_RUNTIME_TOKEN','ACTIONS_ID_TOKEN_REQUEST_TOKEN','ACTIONS_ID_TOKEN_REQUEST_URL')){
        [void]$psi.Environment.Remove($n)
    }
    $child=[Diagnostics.Process]::Start($psi)
    Require ($child.WaitForExit(45000)) 'Owned Windows fixture exceeded deadline'
    if(Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log }
    Require ($child.ExitCode -eq 0 -and (Test-Path -LiteralPath $log) -and
        (Select-String -Quiet -SimpleMatch -LiteralPath $log 'TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_COMBINED_OK exact_05=true scanner=true protected_materialization=true signed_target=true helper_started=false ready=false')) 'Native positive/negative fixture failed'
    Require (@(Get-ChildItem -LiteralPath $peer -Force).Count -eq 0) 'Materializer left contents in fixture peer'
    Require ((Get-FileHash -LiteralPath $installed).Hash.ToLowerInvariant() -ceq $imageSha) 'Installed fixture image changed'
    Require (@(& git -C $root status --porcelain).Count -eq 0) 'Repository changed during test'
} finally {
    $key.Dispose()
    $env:APPDATA=$oldAppData
    $env:TRENVOQ_NATIVE_PROOF_WIRE=$oldWire
    if($child) {
        if(!$child.HasExited){ $child.Kill(); $child.WaitForExit(3000)|Out-Null }
        $child.Dispose()
    }
    if($madePeer) { [IO.Directory]::Delete($peer,$false) }
    if($madeInstall) {
        if(Test-Path -LiteralPath $installed) { [IO.File]::Delete($installed) }
        foreach($d in @('api','computer')) { $path=Join-Path $install $d; if(Test-Path -LiteralPath $path) { [IO.Directory]::Delete($path,$false) } }
        [IO.Directory]::Delete($install,$false)
    }
    if($madePrograms) { [IO.Directory]::Delete($programs,$false) }
}
