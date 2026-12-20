Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function New-RetainedFixtureBuildInputs([string]$SourceRoot,[string]$BuildRoot,[string]$FixturePublicSpki) {
    $utf8=[Text.UTF8Encoding]::new($false)
    if(Test-Path -LiteralPath $BuildRoot){throw 'Existing fixture build root'}
    $der=[Convert]::FromBase64String($FixturePublicSpki)
    $pub=[Security.Cryptography.RSA]::Create()
    try {
        $count=0
        $pub.ImportSubjectPublicKeyInfo($der,[ref]$count)
        if($count -ne $der.Length -or $pub.KeySize -ne 4096 -or
                [Convert]::ToBase64String($der) -cne $FixturePublicSpki){throw 'Wrong disposable public SPKI'}
    } finally { $pub.Dispose() }
    $native=Join-Path $SourceRoot 'update/native'
    $list=@('dispatcher/managed_dispatcher.cs','windows_generation_cache_bootstrap_wire.cs',
        'windows_generation_cache_handle_handoff.cs','windows_generation_external_inert.cs',
        'windows_generation_external_stage_pipeline.cs','windows_generation_inert_preflight.cs',
        'windows_generation_materialize_stage.cs','windows_generation_pending_journal.cs',
        'windows_generation_preparation_layout.cs','windows_generation_received_lease.cs',
        'windows_generation_review_owner_pipe.cs','windows_generation_sibling_preparation.cs',
        'windows_generation_signed_inventory.cs','windows_generation_staged_admission.cs',
        'windows_generation_transfer_selection.cs','windows_generation_trial_containment.cs',
        'windows_generation_verified_cache_peer.cs','windows_managed_cache_session.cs',
        'windows_managed_cache_storage.cs','windows_managed_dispatcher_owner.cs')
    $sources=Join-Path $BuildRoot 'source'
    [void][IO.Directory]::CreateDirectory($sources)
    foreach($name in $list) {
        $p=Get-Item -LiteralPath (Join-Path $native $name)
        if($p.PSIsContainer -or ($p.Attributes -band [IO.FileAttributes]::ReparsePoint)){
            throw 'Fixture compile input is not a plain file'
        }
        [IO.File]::Copy($p.FullName,(Join-Path $sources $p.Name))
    }
    $inv=Join-Path $sources 'windows_generation_signed_inventory.cs'
    $raw=[IO.File]::ReadAllText($inv)
    $rx=[regex]'(?m)(private const string ReleaseDerBase64 = ")([A-Za-z0-9+/=]+)(";)(?=\r?$)'
    $hits=$rx.Matches($raw)
    if($hits.Count -ne 1){throw 'Missing unique official signing pin'}
    $token=$hits[0].Groups[2]
    $official=[Convert]::FromBase64String($token.Value)
    $pin=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($official)).ToLowerInvariant()
    if($pin -cne 'c56aeaf050bec45fe6d6133c9d3384207a3eb07b221c4957c640e9fa7fca27b3' -or
            $token.Value -ceq $FixturePublicSpki){throw 'Unapproved key substitution'}
    $updated=$raw.Substring(0,$token.Index)+$FixturePublicSpki+$raw.Substring($token.Index+$token.Length)
    if($rx.Matches($updated).Count -ne 1 -or $rx.Match($updated).Groups[2].Value -cne $FixturePublicSpki){
        throw 'Staged public key did not match exactly'
    }
    [IO.File]::WriteAllText($inv,$updated,$utf8)
    $sdk=[IO.File]::ReadAllText((Join-Path $native 'dispatcher/global.json'))
    $sdkHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($sdk.Replace("`r`n","`n")))).ToLowerInvariant()
    if($sdkHash -cne 'f6d7a4064608b374f57a00a671aebced05c259feeb666f9ab365d7b211594308'){throw 'Unexpected dispatcher SDK pin bytes'}
    [IO.File]::WriteAllText((Join-Path $BuildRoot 'global.json'),$sdk,$utf8)
    $project=Join-Path $BuildRoot 'RetainedBootstrapFixture.csproj'
    [IO.File]::WriteAllText($project,@'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net10.0-windows10.0.17763.0</TargetFramework>
    <RuntimeIdentifier>win-x64</RuntimeIdentifier>
    <AssemblyName>TrenvoqManagedDispatcher</AssemblyName>
    <StartupObject>Trenvoq.Update.Dispatcher.ManagedDispatcher</StartupObject>
    <Version>1.5.0.5</Version>
    <FileVersion>1.5.0.5</FileVersion>
    <PublishAot>true</PublishAot>
    <SelfContained>true</SelfContained>
    <NuGetAudit>true</NuGetAudit>
    <TreatWarningsAsErrors>true</TreatWarningsAsErrors>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
    <DefineConstants>TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF</DefineConstants>
  </PropertyGroup>
  <ItemGroup><Compile Include="source/*.cs"/></ItemGroup>
</Project>
'@,$utf8)
    return $project
}

function Build-RetainedFixtureHelper([string]$SourceRoot,[string]$BuildRoot,[string]$FixturePublicSpki) {
    if(!$IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or [string]::IsNullOrWhiteSpace($env:RUNNER_TEMP)){
        throw 'Fixture helper publish requires isolated Windows Actions'
    }
    $full=[IO.Path]::GetFullPath($BuildRoot)
    if([IO.Path]::GetDirectoryName($full) -ine [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\') -or
            [IO.Path]::GetFileName($full) -cnotmatch '^tq-v3-helper-[0-9a-f]{32}$'){
        throw 'Fixture helper requires a fresh named runner child'
    }
    $project=New-RetainedFixtureBuildInputs $SourceRoot $full $FixturePublicSpki
    $published=Join-Path $full 'published'
    Push-Location $full
    try {
        $sdk=((& dotnet --version) -join '').Trim()
        if($LASTEXITCODE -ne 0 -or $sdk -cne '10.0.405'){throw 'Wrong working-directory SDK'}
        & dotnet restore $project '-p:Configuration=Release' | Out-Host
        if($LASTEXITCODE -ne 0){throw 'Proof helper restore failed'}
        $assets=Get-Content -Raw -LiteralPath 'obj/project.assets.json'|ConvertFrom-Json -AsHashtable
        $names=@($assets.libraries.Keys|Where-Object {$_ -match '(?i)^Microsoft\.DotNet\.ILCompiler/'})
        if($names.Count -ne 1 -or $names[0] -cne 'Microsoft.DotNet.ILCompiler/10.0.16'){
            throw 'Unexpected proof helper NativeAOT compiler pin'
        }
        & dotnet publish $project -c Release --no-restore -o $published | Out-Host
        if($LASTEXITCODE -ne 0){throw 'Proof helper publish failed'}
    } finally {Pop-Location}
    $exe=Get-Item -LiteralPath (Join-Path $published 'TrenvoqManagedDispatcher.exe')
    if($exe.PSIsContainer -or ($exe.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $exe.Length -lt 256 -or $exe.Length -gt 32MB){
        throw 'Unexpected proof helper PE'
    }
    return $exe
}

function Export-RetainedFixtureWire([string]$Work,[string]$Editor,[string]$Template,[IO.FileInfo]$Helper,
        [byte[]]$Target,[Security.Cryptography.RSA]$EphemeralSigner,[string]$ProbeSource) {
    if(!$IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or
            $Target.Length -lt 2 -or $Target.Length -gt 8MB -or $EphemeralSigner.KeySize -ne 4096){
        throw 'Proof bridge export is isolated Windows only'
    }
    $utf8=[Text.UTF8Encoding]::new($false)
    $targetMeta=$utf8.GetString($Target)|ConvertFrom-Json -AsHashtable
    if($targetMeta.version -cne '1.5.0.9' -or $targetMeta.channel -cne 'stable' -or
            $targetMeta.windows_managed.target_version -cne $targetMeta.version){throw 'Unexpected fixture target'}
    $area=Join-Path $Work 'retained-bootstrap-v3'
    if(Test-Path -LiteralPath $area){throw 'Refuse reused proof export area'}
    $project=Join-Path $area 'project'
    $wire=Join-Path $area 'wire'
    $drop=Join-Path $area 'drop'
    foreach($d in @($project,$wire,$drop)){[void][IO.Directory]::CreateDirectory($d)}
    $helperBytes=[IO.File]::ReadAllBytes($Helper.FullName)
    $helperSha=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($helperBytes)).ToLowerInvariant()
    $sealedTemplate=Join-Path $drop 'fixture-static-debug.exe'
    [IO.File]::Copy($Template,$sealedTemplate)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($sealedTemplate,$helperBytes,$helperSha)
    [IO.File]::Copy($ProbeSource,(Join-Path $project 'probe.gd'))
    [IO.File]::WriteAllText((Join-Path $project 'project.godot'),@'
[application]
config/name="Retained bootstrap proof"
run/main_scene="res://main.tscn"
[rendering]
renderer/rendering_method="gl_compatibility"
'@,$utf8)
    [IO.File]::WriteAllText((Join-Path $project 'main.tscn'),@'
[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://probe.gd" id="1"]
[node name="Probe" type="Node"]
script=ExtResource("1")
'@,$utf8)
    $preset=@'
[preset.0]
name="RetainedProof"
platform="Windows Desktop"
runnable=true
custom_features="trenvoq_owned_retained_cache_proof"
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
    [IO.File]::WriteAllText((Join-Path $project 'export_presets.cfg'),$preset.Replace('@TEMPLATE@',$sealedTemplate.Replace('\','/')),$utf8)
    $quote=[char]34
    $exportArgs=@('--headless','--path',($quote+$project+$quote))
    $code=Invoke-AuroraBoundedProcess -FilePath $Editor -ArgumentList ($exportArgs+@('--import')) -Phase 'retained-v3-fixture-import' -TimeoutSeconds 180
    if($code -ne 0){throw 'Proof project import failed'}
    $exe=Join-Path $drop 'AuroraFox.exe'
    $code=Invoke-AuroraBoundedProcess -FilePath $Editor -ArgumentList ($exportArgs+@('--export-debug','RetainedProof',($quote+$exe+$quote))) -Phase 'retained-v3-fixture-export' -TimeoutSeconds 180
    if($code -ne 0 -or !(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Proof bridge export failed'}
    [Trenvoq.Tests.StaticBridgeResourceFixture]::AssertExactResourceAndVersion($exe,$helperBytes.Length,$helperSha)
    $bridgeSha=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    $bridge=$utf8.GetBytes((@{version='1.5.0.5';channel='stable';windows_components=@{descriptor=@{
        schema='trenvoq.windows.components.v1';base_version='1.5.0.4';target_version='1.5.0.5';
        files=@(@{path='AuroraFox.exe';size=([IO.FileInfo]::new($exe).Length);sha256=$bridgeSha})
    }}}|ConvertTo-Json -Compress -Depth 10))
    $base=@{schema='trenvoq.windows.dispatcher.bundle.v2';channel='stable';bridge_version='1.5.0.5';
        bridge_sha256=$bridgeSha;target_version=$targetMeta.version;
        target_manifest_sha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Target)).ToLowerInvariant();
        helper=@{path='TrenvoqManagedDispatcher.exe';size=$helperBytes.Length;sha256=$helperSha}}
    $setup=$utf8.GetBytes(($base|ConvertTo-Json -Compress -Depth 6))
    $base.schema='trenvoq.windows.dispatcher.bundle.v3'
    $base.purpose='managed-retained-cache'
    $proof=$utf8.GetBytes(($base|ConvertTo-Json -Compress -Depth 6))
    foreach($entry in @(@{Name='bridge';Body=$bridge},@{Name='target';Body=$Target},
            @{Name='bundle-setup-v2';Body=$setup},@{Name='bundle-v3';Body=$proof})){
        $body=[byte[]]$entry.Body
        $signature=$EphemeralSigner.SignData($body,[Security.Cryptography.HashAlgorithmName]::SHA256,
            [Security.Cryptography.RSASignaturePadding]::Pkcs1)
        if($signature.Length -ne 512){throw 'Unexpected disposable signature size'}
        [IO.File]::WriteAllBytes((Join-Path $wire ($entry.Name+'.json')),$body)
        [IO.File]::WriteAllBytes((Join-Path $wire ($entry.Name+'.sig')),$signature)
    }
    return [pscustomobject]@{Bridge=$exe;BridgeSha=$bridgeSha;HelperSha=$helperSha;Wire=$wire;Area=$area}
}

function Remove-RetainedFixtureBuildRoot([string]$Root) {
    $full=[IO.Path]::GetFullPath($Root)
    if([IO.Path]::GetDirectoryName($full) -ine [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\') -or
            [IO.Path]::GetFileName($full) -cnotmatch '^tq-v3-helper-[0-9a-f]{32}$'){
        throw 'Refuse cleanup outside exact retained fixture build root'
    }
    $base=Get-Item -LiteralPath $full
    if(!$base.PSIsContainer -or ($base.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Refuse unsafe retained fixture cleanup root'
    }
    $todo=[Collections.Generic.Queue[string]]::new()
    $nodes=[Collections.Generic.List[object]]::new()
    $todo.Enqueue($full)
    while($todo.Count) {
        $leaf=$todo.Dequeue()
        foreach($item in Get-ChildItem -LiteralPath $leaf -Force) {
            if($nodes.Count -ge 4096 -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){
                throw 'Refuse unsafe retained fixture cleanup member'
            }
            $nodes.Add($item)
            if($item.PSIsContainer){$todo.Enqueue($item.FullName)}
        }
    }
    for($i=$nodes.Count-1;$i -ge 0;$i--) {
        $item=$nodes[$i]
        if($item.PSIsContainer){[IO.Directory]::Delete($item.FullName,$false)}
        else{[IO.File]::Delete($item.FullName)}
    }
    [IO.Directory]::Delete($full,$false)
}

function Assert-RetainedFixturePackagingContract([string]$PackingScript,[string]$FreshRoot) {
    # Use the caller's exact AST, not a second hand-written model of its name.
    $tokens=$null; $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($PackingScript,[ref]$tokens,[ref]$errors)
    if($errors.Count){throw 'Retained packaging AST rejected'}
    $exports=@($ast.FindAll({param($n)
        $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Export-RetainedFixtureWire'
    },$true))
    if($exports.Count -ne 1){throw 'Expected one retained exporter'}
    $sets=@($exports[0].FindAll({param($n)
        $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -ceq '$sealedTemplate'
    },$true))
    if($sets.Count -ne 1 -or $sets[0].Extent.Text -cne '$sealedTemplate=Join-Path $drop ''fixture-static-debug.exe'''){
        throw 'Retained RCDATA copy must use the exact writer basename'
    }
    $drop=Join-Path $FreshRoot 'not-created-rcdata-contract'
    if(Test-Path -LiteralPath $drop){throw 'Contract probe must not point at an existing path'}
    . ([scriptblock]::Create($sets[0].Extent.Text))
    [byte[]]$bytes=@(1,2,3,4)
    $sha=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $pastGuard=$false
    try { [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($sealedTemplate,$bytes,$sha) }
    catch {
        if($_.Exception.InnerException -isnot [IO.DirectoryNotFoundException]){throw}
        $pastGuard=$true
    }
    if(!$pastGuard){throw 'Exact retained exporter path did not reach actual resource File.Open'}
    foreach($case in @(
        @{Path=(Join-Path $drop 'fixture-v3-debug.exe');Bytes=$bytes;Sha=$sha},
        @{Path=$sealedTemplate;Bytes=$bytes;Sha=('0'*64)},
        @{Path=$sealedTemplate;Bytes=[byte[]]::new(32MB+1);Sha=$sha}
    )) {
        $denied=$false
        try {[Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($case.Path,$case.Bytes,$case.Sha)}
        catch {
            if($_.Exception.InnerException -isnot [IO.IOException] -or
                    $_.Exception.InnerException.Message -cne 'Unexpected owned static resource input'){throw}
            $denied=$true
        }
        if(!$denied){throw 'Actual resource writer accepted invalid fixture input'}
    }
    $text=$exports[0].Extent.Text
    $ordered=@(
        '$area=Join-Path $Work ''retained-bootstrap-v3''',
        "if(Test-Path -LiteralPath `$area){throw 'Refuse reused proof export area'}",
        '$drop=Join-Path $area ''drop''',
        '[IO.File]::Copy($Template,$sealedTemplate)',
        '::EmbedBeforeExport($sealedTemplate,$helperBytes,$helperSha)',
        '$preset.Replace(''@TEMPLATE@'',$sealedTemplate.Replace(''\'',''/''))',
        '($exportArgs+@(''--import''))',
        '$exe=Join-Path $drop ''AuroraFox.exe''',
        '($exportArgs+@(''--export-debug'',''RetainedProof'',($quote+$exe+$quote)))',
        '::AssertExactResourceAndVersion($exe,$helperBytes.Length,$helperSha)',
        '$bridgeSha=(Get-FileHash -LiteralPath $exe -Algorithm SHA256)',
        '$base.schema=''trenvoq.windows.dispatcher.bundle.v3''',
        '$EphemeralSigner.SignData'
    )
    $last=-1
    foreach($token in $ordered) {
        $now=$text.IndexOf($token,$last+1,[StringComparison]::Ordinal)
        if($now -le $last){throw 'Retained packaging path or artifact order changed'}
        $last=$now
    }
    foreach($line in @('name="RetainedProof"','platform="Windows Desktop"',
        'custom_features="trenvoq_owned_retained_cache_proof"','binary_format/embed_pck=true',
        'binary_format/architecture="x86_64"','application/modify_resources=false')) {
        if(!$text.Contains($line,[StringComparison]::Ordinal)){throw 'Retained export preset identity changed'}
    }
    Write-Output 'TRENVOQ_WINDOWS_RETAINED_RCDATA_HANDOFF_OK actual_guard=true old_leaf_denied=true wrong_hash_denied=true oversize_denied=true before_link=true'
}
