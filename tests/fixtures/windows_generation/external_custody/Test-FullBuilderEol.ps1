param([Parameter(Mandatory)][string]$Base)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $Base).Path
$dir=Join-Path $root 'tests/fixtures/windows_generation/external_custody'
$builder=Join-Path $dir 'Build-ExternalCustodyApphosts.ps1'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tq-key-eol-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
$oldCi=$env:GITHUB_ACTIONS
$oldRunner=$env:RUNNER_TEMP
$env:GITHUB_ACTIONS='true'
$env:RUNNER_TEMP=$temp
$keys=[Security.Cryptography.RSA]::Create(4096)
try{
    $Ephemeral=[Convert]::ToBase64String($keys.ExportSubjectPublicKeyInfo())
    $SourceRoot=Join-Path $temp 'pristine-source'
    $source=Join-Path $SourceRoot 'update/native'
    [void][IO.Directory]::CreateDirectory($source)
    [void][IO.Directory]::CreateDirectory((Join-Path $source 'dispatcher'))
    $pinPath=Join-Path $source 'dispatcher/global.json'
    [IO.File]::Copy((Join-Path $root 'update/native/dispatcher/global.json'),$pinPath)
    $exactPin=[IO.File]::ReadAllText($pinPath)
    [IO.File]::WriteAllText((Join-Path $temp 'global.json'),'{"sdk":{"version":"10.0.900","rollForward":"disable"}}')
    Copy-Item -LiteralPath @(Get-ChildItem (Join-Path $root 'update/native/*.cs') | Select-Object -ExpandProperty FullName) -Destination $source
    Copy-Item -LiteralPath @(Get-ChildItem $dir -Filter 'External*.cs' | Select-Object -ExpandProperty FullName) -Destination $temp
    $baseline=Join-Path $source 'windows_generation_signed_inventory.cs'
    $gitRaw=[IO.File]::ReadAllText($baseline).Replace("`r`n","`n")
    $oldKey=[regex]::Match($gitRaw,'ReleaseDerBase64 = "([A-Za-z0-9+/=]+)"').Groups[1].Value
    $raw=[IO.File]::ReadAllText($builder)
    # Replay the known-bad project property against the exact current
    # builder. A later unrelated corrective parent is not an error fixture.
    $ridAnchor='    <RuntimeIdentifier>win-x64</RuntimeIdentifier>'
    if(([regex]::Matches($raw,[regex]::Escape($ridAnchor))).Count -ne 1 -or
       $raw.Contains('<RuntimeFrameworkVersion>',[StringComparison]::Ordinal)){
        throw 'Unexpected fixture runtime graph source'
    }
    $legacy=$raw.Replace($ridAnchor,($ridAnchor+"`n    <RuntimeFrameworkVersion>10.0.16</RuntimeFrameworkVersion>"))
    # Linux cannot emulate a Windows native launcher; this test substitutes
    # only the one OS predicate and AOT publish/metadata in disposable test
    # copies. The full actual builder performs all other guards and transforms.
    $anchor='if(!$IsWindows -or $env:GITHUB_ACTIONS'
    $mock='if(!$true -or $env:GITHUB_ACTIONS'
    if($IsWindows){$mock=$anchor}
    $portable=Join-Path $temp 'Actual-builder-under-test.ps1'
    $oldPortable=Join-Path $temp 'Old-builder-reproduction.ps1'
    foreach($s in @($raw,$legacy)){
        if(([regex]::Matches($s,[regex]::Escape($anchor))).Count -ne 1){throw 'Unrecognized host guard'}
    }
    [IO.File]::WriteAllText($portable,$raw.Replace($anchor,$mock))
    [IO.File]::WriteAllText($oldPortable,$legacy.Replace($anchor,$mock))
    $global:TqFixtureNativeCallCount=0
    $global:TqFixtureExpectedBody=''
    $global:TqFixtureStubbedNames=[Collections.Generic.List[string]]::new()
    $global:TqFixtureInstalled=@('10.0.405','10.0.900')
    $global:TqFixtureCompiler='10.0.16'
    $global:TqFixtureWindowsRef='10.0.17763.57'
    $global:TqFixturePlatformCompiler='10.0.16'
    function dotnet {
        $global:LASTEXITCODE=0
        $probe=[IO.DirectoryInfo]::new($PWD.Path)
        $selected=$null
        while($null -ne $probe){
            $config=Join-Path $probe.FullName 'global.json'
            if(Test-Path -LiteralPath $config -PathType Leaf){
                $pin=[IO.File]::ReadAllText($config)|ConvertFrom-Json
                if($pin.sdk.rollForward -cne 'disable'){throw 'Stub refuses unpinned SDK resolution'}
                $selected=$pin.sdk.version
                break
            }
            $probe=$probe.Parent
        }
        if($null -eq $selected){$selected=($global:TqFixtureInstalled | Sort-Object -Descending)[0]}
        if($global:TqFixtureInstalled -cnotcontains $selected){
            $global:LASTEXITCODE=145
            return 'The specified SDK is not installed'
        }
        if($args.Count -eq 1 -and $args[0] -ceq '--version'){return $selected}
        if($selected -cne '10.0.405' -or
           (Split-Path -Parent $args[1]) -cne $PWD.Path -or
           ![IO.File]::Exists((Join-Path $PWD.Path 'global.json'))){
            throw 'Apphost publish selected wrong SDK/project working dir'
        }
        $project=[xml][IO.File]::ReadAllText([string]$args[1])
        if($null -ne $project.Project.PropertyGroup.SelectSingleNode('RuntimeFrameworkVersion')){
            throw 'Duplicate Windows SDK PackageDownload (NU1505)'
        }
        if($project.Project.PropertyGroup.RuntimeIdentifier -cne 'win-x64' -or
           $project.Project.PropertyGroup.PublishAot -cne 'true' -or
           $project.Project.PropertyGroup.NuGetAudit -cne 'true' -or
           $project.Project.PropertyGroup.TreatWarningsAsErrors -cne 'true' -or
           $project.Project.PropertyGroup.TargetFramework -cne 'net10.0-windows10.0.17763.0'){
            throw 'Unexpected exact generated NativeAOT project'
        }
        $restore=$args[0] -ceq 'restore'
        if($restore){
            if($args.Count -ne 7 -or $args[2] -cne '-p:Configuration=Release'){throw 'Unexpected restore arguments'}
            $identity=$args[3..6]
        }else{
            if($args.Count -ne 11 -or $args[0] -cne 'publish' -or
               $args[2] -cne '-c' -or $args[3] -cne 'Release' -or $args[4] -cne '--no-restore' -or $args[5] -cne '-o'){
                throw ('Unexpected native build arguments: '+($args -join '|'))
            }
            $identity=$args[7..10]
        }
        if($identity[0] -cnotmatch '^-p:AssemblyName=(AuroraFox|TrenvoqManagedDispatcher)$' -or
           $identity[1] -cne '-p:FileVersion=1.5.0.5' -or $identity[2] -cne '-p:Version=1.5.0.5'){
            throw 'Unexpected restore/build identity arguments'
        }
        $leaf=$Matches[1]
        if($identity[3] -cne "-p:BaseIntermediateOutputPath=obj/$leaf/"){throw 'Wrong PE-specific obj path'}
        $actualPub=[IO.File]::ReadAllText((Join-Path (Split-Path -Parent $args[1]) 'source/windows_generation_signed_inventory.cs'))
        if($actualPub -cne $global:TqFixtureExpectedBody){throw 'Token transform altered content or EOL'}
        $obj=Join-Path $PWD.Path ("obj/$leaf")
        if($restore){
            [void][IO.Directory]::CreateDirectory($obj)
            $restored=@{libraries=@{("Microsoft.DotNet.ILCompiler/"+$global:TqFixtureCompiler)=@{}};
                project=@{frameworks=@{'net10.0-windows10.0.17763.0'=@{downloadDependencies=@(
                    @{name='Microsoft.NETCore.App.Runtime.win-x64';version='[10.0.16, 10.0.16]'},
                    @{name='Microsoft.NETCore.App.Runtime.NativeAOT.win-x64';version='[10.0.16, 10.0.16]'},
                    @{name='Microsoft.Windows.SDK.NET.Ref';version=('[{0}, {0}]' -f $global:TqFixtureWindowsRef)},
                    @{name='runtime.win-x64.Microsoft.DotNet.ILCompiler';version=('[{0}, {0}]' -f $global:TqFixturePlatformCompiler)}
                )}}}}
            [IO.File]::WriteAllText((Join-Path $obj 'project.assets.json'),($restored|ConvertTo-Json -Compress -Depth 10))
            return
        }
        foreach($candidate in @('AuroraFox','TrenvoqManagedDispatcher')){
            if(!(Test-Path -LiteralPath (Join-Path $PWD.Path "obj/$candidate/project.assets.json") -PathType Leaf)){
                throw 'Publisher reached before both exact restores'
            }
        }
        [void][IO.Directory]::CreateDirectory([string]$args[6])
        [IO.File]::WriteAllText((Join-Path $args[6] ($leaf+'.exe')),'AOT test-only stand-in '+$leaf)
        [void]$global:TqFixtureStubbedNames.Add($leaf)
        $global:TqFixtureNativeCallCount++
    }
    function Get-Item {
        param([string]$LiteralPath)
        $item=Microsoft.PowerShell.Management\Get-Item -LiteralPath $LiteralPath
        if($LiteralPath.StartsWith($temp,[StringComparison]::Ordinal) -and
           $item.Name -cin @('AuroraFox.exe','TrenvoqManagedDispatcher.exe') -and
           [IO.File]::ReadAllText($item.FullName) -ceq ('AOT test-only stand-in '+[IO.Path]::GetFileNameWithoutExtension($item.Name))){
            return [pscustomobject]@{Name=$item.Name;FullName=$item.FullName;Length=$item.Length;VersionInfo=@{FileVersion='1.5.0.5'}}
        }
        $item
    }
    function Run([string]$scriptPath,[string]$inputText,[string]$key,[string]$expectFailure,[int]$expectedFailedCalls=0){
        [IO.File]::WriteAllText($baseline,$inputText,[Text.UTF8Encoding]::new($false))
        $global:TqFixtureExpectedBody=$inputText.Replace($oldKey,$Ephemeral)
        $count=$global:TqFixtureNativeCallCount
        $buildRoot=Join-Path $temp ('tq-custody-build-'+[Guid]::NewGuid().ToString('N'))
        $actual=@();$failed=''
        try {
            $actual=@(& $scriptPath -SourceRoot $SourceRoot -BuildRoot $buildRoot -FixturePublicSpkiBase64 $key -ExpectedSdk '10.0.405')
        } catch { $failed=$_.Exception.Message }
        if([string]::IsNullOrEmpty($expectFailure)){
            if($failed -or ($global:TqFixtureNativeCallCount-$count) -ne 2 -or $actual.Count -ne 2 -or
               $actual[0].Leaf -cne 'AuroraFox.exe' -or $actual[1].Leaf -cne 'TrenvoqManagedDispatcher.exe' -or
               $actual[0].Sha256 -ceq $actual[1].Sha256){
                throw ('Actual builder did not prepare both apphosts: '+$failed)
            }
        } elseif($failed -cnotlike $expectFailure -or ($global:TqFixtureNativeCallCount-$count) -ne $expectedFailedCalls -or (Test-Path -LiteralPath $buildRoot)){
            throw ("Wrong rejection/cleanup: expected $expectFailure got "+$failed)
        }
    }

    $crlf=$gitRaw.Replace("`n","`r`n")
    Run $oldPortable $crlf $Ephemeral 'Duplicate Windows SDK PackageDownload (NU1505)'
    $global:TqFixtureInstalled=@('10.0.900')
    Run $portable $crlf $Ephemeral 'Pinned fixture SDK mismatch (selected unavailable)'
    $global:TqFixtureInstalled=@('10.0.405','10.0.900')
    [IO.File]::WriteAllText($pinPath,$exactPin.Replace('10.0.405','10.0.900'))
    Run $portable $crlf $Ephemeral 'Fixture SDK source is not exact reviewed dispatcher pin'
    [IO.File]::WriteAllText($pinPath,$exactPin)
    $global:TqFixtureCompiler='10.0.900'
    Run $portable $crlf $Ephemeral 'Fixture apphost did not restore the reviewed ILCompiler'
    $global:TqFixtureCompiler='10.0.16'
    $global:TqFixtureWindowsRef='10.0.16'
    Run $portable $crlf $Ephemeral 'Fixture restored an unexpected framework or linker version: Microsoft.Windows.SDK.NET.Ref'
    $global:TqFixtureWindowsRef='10.0.17763.57'
    $global:TqFixturePlatformCompiler='10.0.900'
    Run $portable $crlf $Ephemeral 'Fixture restored an unexpected framework or linker version: runtime.win-x64.Microsoft.DotNet.ILCompiler'
    $global:TqFixturePlatformCompiler='10.0.16'
    Run $portable $gitRaw $Ephemeral ''
    Run $portable $crlf $Ephemeral ''
    Run $portable $gitRaw $oldKey 'Unapproved official source key or fixture attempted official key'
    Run $portable ($gitRaw.Replace($oldKey,$Ephemeral)) $Ephemeral 'Unapproved official source key or fixture attempted official key'
    $line=[regex]::Match($gitRaw,'(?m)^\s*private const string ReleaseDerBase64 = "[^"]+";').Value
    Run $portable ($gitRaw+"`n"+$line+"`n") $Ephemeral 'Missing unique official constant'
    Run $portable ($gitRaw.Replace('ReleaseDerBase64 =','UnknownFixtureConstant =')) $Ephemeral 'Missing unique official constant'
    'FULL_ACTUAL_BUILDER_RESTORE_GRAPH_CONTRACT_OK old_global_runtime_override_denied=true exact_sdk=true missing_sdk_denied=true altered_pin_denied=true wrong_ilcompiler_denied=true wrong_platform_linker_denied=true wrong_windows_reference_denied=true both_restores_before_links=true lf=true crlf=true exact_two_argv=true old_and_bad_keys_denied=true cleanup=true windows_aot_stubbed=true'
} finally{
    $keys.Dispose()
    $env:GITHUB_ACTIONS=$oldCi
    $env:RUNNER_TEMP=$oldRunner
    Remove-Item -LiteralPath $temp -Recurse -Force
}
