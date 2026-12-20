# Disposable known-source NativeAOT apphost build (test-only, no signing).
param(
    [Parameter(Mandatory)][string]$SourceRoot,
    [Parameter(Mandatory)][string]$BuildRoot,
    [Parameter(Mandatory)][string]$FixturePublicSpkiBase64,
    [Parameter(Mandatory)][string]$ExpectedSdk
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if(!$IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or
   [string]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or $ExpectedSdk -cnotmatch '^10\.0\.\d+$'){
    throw 'Only an isolated Windows Actions fixture is supported'
}
$base=(Resolve-Path -LiteralPath $SourceRoot).Path
$scratch=[IO.Path]::GetFullPath($BuildRoot)
$runner=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
if([IO.Path]::GetDirectoryName($scratch) -ine $runner -or
   [IO.Path]::GetFileName($scratch) -cnotmatch '^tq-custody-build-[0-9a-f]{32}$' -or
   (Test-Path -LiteralPath $scratch)){throw 'Build root must be a fresh fixed-format runner child'}
if((Get-Item -LiteralPath $runner).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Runner root reparse refused'}
$der=[Convert]::FromBase64String($FixturePublicSpkiBase64)
if([Convert]::ToBase64String($der) -cne $FixturePublicSpkiBase64){throw 'Fixture public key encoding not canonical'}
$pub=[Security.Cryptography.RSA]::Create()
try{
    $bytesRead=0
    $pub.ImportSubjectPublicKeyInfo($der,[ref]$bytesRead)
    if($bytesRead -ne $der.Length -or $pub.KeySize -ne 4096){throw 'Wrong disposable public SPKI'}
}finally{$pub.Dispose()}
$names=@('ExternalOwnerCustodyFixture.cs','ExternalCustodyJobsFixture.cs','ExternalCustodyFixtureChannels.cs',
    'ExternalCustodyApphost.cs','ExternalCustodyFixtureController.cs')
$native=Join-Path $base 'update/native'
$approved=@('windows_generation_external_inert.cs','windows_generation_external_stage_pipeline.cs',
    'windows_generation_inert_preflight.cs','windows_generation_materialize_stage.cs','windows_generation_pending_journal.cs',
    'windows_generation_preparation_layout.cs','windows_generation_review_owner_pipe.cs','windows_generation_received_lease.cs','windows_generation_review_canonical_cache.cs',
    'windows_generation_review_canonical_stage_offer.cs','windows_generation_review_local_server.cs','windows_generation_review_owned_pointer_coord.cs',
    'windows_generation_review_private_main_pointer.cs','windows_generation_sibling_preparation.cs','windows_generation_signed_inventory.cs',
    'windows_generation_staged_admission.cs','windows_generation_transfer_selection.cs','windows_generation_trial_containment.cs',
    'windows_managed_cache_session.cs','windows_managed_cache_storage.cs')
$paths=@($names|ForEach-Object{Join-Path $PSScriptRoot $_})+@($approved|ForEach-Object{Join-Path $native $_})
foreach($path in $paths){
    $item=Get-Item -LiteralPath $path
    if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Fixture source must be plain file'}
}
if(@($paths | ForEach-Object{[IO.Path]::GetFileName($_)} | Sort-Object -Unique).Count -ne $paths.Count){
    throw 'Ambiguous fixture source inputs'
}
[void][IO.Directory]::CreateDirectory($scratch)
try{
    $src=Join-Path $scratch 'source'
    [void][IO.Directory]::CreateDirectory($src)
    foreach($path in $paths){ [IO.File]::Copy($path,(Join-Path $src ([IO.Path]::GetFileName($path)))) }
    $inv=Join-Path $src 'windows_generation_signed_inventory.cs'
    $raw=[IO.File]::ReadAllText($inv)
    # Git checkout on Windows can leave CRLF. Anchor at the logical EOL
    # without consuming the newline so only the public-key token is replaced.
    $pattern='(?m)(private const string ReleaseDerBase64 = ")([A-Za-z0-9+/=]+)(";)(?=\r?$)'
    $hits=[regex]::Matches($raw,$pattern)
    if($hits.Count -ne 1){throw 'Missing unique official constant'}
    $old=$hits[0].Groups[2]
    $officialDer=[Convert]::FromBase64String($old.Value)
    $officialPin=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($officialDer)).ToLowerInvariant()
    if($officialPin -cne 'c56aeaf050bec45fe6d6133c9d3384207a3eb07b221c4957c640e9fa7fca27b3' -or
       $old.Value -ceq $FixturePublicSpkiBase64){
        throw 'Unapproved official source key or fixture attempted official key'
    }
    $updated=$raw.Substring(0,$old.Index)+$FixturePublicSpkiBase64+$raw.Substring($old.Index+$old.Length)
    [IO.File]::WriteAllText($inv,$updated,[Text.UTF8Encoding]::new($false))
    # The dotnet muxer searches for global.json from its current working
    # directory, not from a path passed to publish. Bind both apphost builds
    # to the same reviewed dispatcher pin before entering fresh runner temp.
    $sdkSource=Join-Path $base 'update/native/dispatcher/global.json'
    $sdkAnchor=Get-Item -LiteralPath $sdkSource
    if($sdkAnchor.PSIsContainer -or ($sdkAnchor.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Fixture SDK source must be a plain file'
    }
    $pin=[IO.File]::ReadAllText($sdkSource)
    $pinHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
        [Text.Encoding]::UTF8.GetBytes($pin.Replace("`r`n","`n")))).ToLowerInvariant()
    if($pinHash -cne 'f6d7a4064608b374f57a00a671aebced05c259feeb666f9ab365d7b211594308'){
        throw 'Fixture SDK source is not exact reviewed dispatcher pin'
    }
    $sdkPin=$pin|ConvertFrom-Json
    if($sdkPin.sdk.version -cne $ExpectedSdk -or $sdkPin.sdk.rollForward -cne 'disable'){
        throw 'Fixture SDK pin does not match expected SDK'
    }
    [IO.File]::WriteAllText((Join-Path $scratch 'global.json'),$pin,[Text.UTF8Encoding]::new($false))

    $proj=Join-Path $scratch 'ExternalCustodyFixture.csproj'
    [IO.File]::WriteAllText($proj,@'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net10.0-windows10.0.17763.0</TargetFramework>
    <StartupObject>Trenvoq.Tests.ExternalCustodyApphost</StartupObject>
    <PublishAot>true</PublishAot>
    <SelfContained>true</SelfContained>
    <RuntimeIdentifier>win-x64</RuntimeIdentifier>
    <!-- The exact SDK pins the .NET runtime. A global RuntimeFrameworkVersion also overrides Windows SDK references. -->
    <NuGetAudit>true</NuGetAudit>
    <TreatWarningsAsErrors>true</TreatWarningsAsErrors>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
  </PropertyGroup>
  <ItemGroup><Compile Include="source/*.cs"/></ItemGroup>
</Project>
'@)
    Push-Location $scratch
    try{
        $actual=((& dotnet --version) -join '').Trim()
        if($LASTEXITCODE -ne 0 -or $actual -cne $ExpectedSdk){
            $identified=if($actual -cmatch '^\d+\.\d+\.\d+$'){$actual}else{'unavailable'}
            throw "Pinned fixture SDK mismatch (selected $identified)"
        }
        Write-Host "External fixture exact SDK selected: $actual"
        $jobs=@(foreach($name in @('AuroraFox','TrenvoqManagedDispatcher')){
            [pscustomobject]@{Leaf=$name;Output=(Join-Path $scratch ('published-'+$name));
                Identity=@("-p:AssemblyName=$name",'-p:FileVersion=1.5.0.5','-p:Version=1.5.0.5',"-p:BaseIntermediateOutputPath=obj/$name/")}
        })
        # NuGet resolves both exact graphs before linking either PE. Confirm
        # compiler and independent Windows SDK/runtime downloads in assets.
        foreach($job in $jobs){
            $leaf=$job.Leaf
            $identity=$job.Identity
            & dotnet restore $proj '-p:Configuration=Release' @identity | Out-Host
            if($LASTEXITCODE -ne 0){throw "NativeAOT disposable apphost restore failed for $leaf"}
            $assets=Get-Content -Raw -LiteralPath (Join-Path $scratch ("obj/$leaf/project.assets.json")) | ConvertFrom-Json -AsHashtable
            $compiler=@($assets.libraries.Keys | Where-Object { $_ -match '(?i)^Microsoft\.DotNet\.ILCompiler/' })
            if($compiler.Count -ne 1 -or $compiler[0] -cne 'Microsoft.DotNet.ILCompiler/10.0.16'){
                throw 'Fixture apphost did not restore the reviewed ILCompiler'
            }
            $framework=$assets.project.frameworks['net10.0-windows10.0.17763.0']
            if($null -eq $framework){throw 'Fixture restored the wrong Windows framework'}
            $downloads=@{}
            foreach($download in $framework.downloadDependencies){
                if($downloads.ContainsKey($download.name)){throw 'Fixture restored duplicate framework downloads'}
                $downloads[$download.name]=$download.version
            }
            foreach($expected in @{
                'Microsoft.NETCore.App.Runtime.win-x64'='[10.0.16, 10.0.16]';
                'Microsoft.NETCore.App.Runtime.NativeAOT.win-x64'='[10.0.16, 10.0.16]';
                'Microsoft.Windows.SDK.NET.Ref'='[10.0.17763.57, 10.0.17763.57]';
                'runtime.win-x64.Microsoft.DotNet.ILCompiler'='[10.0.16, 10.0.16]'
            }.GetEnumerator()){
                if($downloads[$expected.Key] -cne $expected.Value){
                    throw ('Fixture restored an unexpected framework or linker version: '+$expected.Key)
                }
            }
        }
        foreach($job in $jobs){
            $leaf=$job.Leaf
            $identity=$job.Identity
            $out=$job.Output
            & dotnet publish $proj -c Release --no-restore -o $out @identity | Out-Host
            if($LASTEXITCODE -ne 0){throw "NativeAOT disposable apphost build failed for $leaf"}
            $exe=Get-Item -LiteralPath (Join-Path $out ($leaf+'.exe'))
            if($exe.Length -le 0 -or $exe.Length -gt 32MB -or
               $exe.VersionInfo.FileVersion -cne '1.5.0.5'){throw 'Invalid disposable apphost artifact'}
            [pscustomobject]@{Leaf=$exe.Name;Path=$exe.FullName;Bytes=$exe.Length;
                Sha256=(Get-FileHash -LiteralPath $exe.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
        }
    } finally { Pop-Location }
} catch {
    Remove-Item -LiteralPath $scratch -Recurse -Force
    throw
}
