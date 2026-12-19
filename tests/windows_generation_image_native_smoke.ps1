# Disposable test only. Creates an exact owned suspended process; never runs its code.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}
Add-Type -Path (Join-Path $PSScriptRoot 'fixtures/generation_image_native_fixture.cs')
function Assert-Fixture([bool] $Condition, [string] $Failure) {
    if (-not $Condition) { throw $Failure }
}
function Expect-FixtureFailure([scriptblock] $Action, [string] $Reason) {
    try { & $Action } catch {
        if ($_.Exception.GetBaseException().Message -ceq $Reason) { return }
        throw
    }
    throw "Expected fixture failure: $Reason"
}

$fixture = Join-Path $env:RUNNER_TEMP ('tqimg-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($fixture)))
Assert-Fixture ($ntfs.DriveType -eq 'Fixed' -and $ntfs.DriveFormat -eq 'NTFS') 'Fixed local NTFS required'
$rootName = Join-Path $fixture 'AuroraFox'
$store = Join-Path $rootName '.tq-generations'
$trueGeneration = 'generation-0000000000000042'
$wrongGeneration = 'generation-0000000000000043'
$exactDir = Join-Path $store $trueGeneration
$wrongDir = Join-Path $store $wrongGeneration
$exactPath = Join-Path $exactDir 'AuroraFox.exe'
$wrongPath = Join-Path $wrongDir 'AuroraFox.exe'
# Fixture source only. The known artifact bytes come from a held system image;
# this is NOT a production trust root or signature check.
$sourcePath = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
$handles = [Collections.Generic.List[IDisposable]]::new()
$child = $null
function Hold([string] $Path, [bool] $Directory, [bool] $Hash, [bool] $IsSystemSource = $false) {
    $handle = [TrenvoqGenerationImageFixtureNative]::Open($Path,$Directory,$Hash,$IsSystemSource)
    $handles.Add($handle)
    return $handle
}

try {
    [void][IO.Directory]::CreateDirectory($exactDir)
    [void][IO.Directory]::CreateDirectory($wrongDir)
    $source = Hold $sourcePath $false $true $true
    $sourceInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo($sourcePath)
    $sourceVersion = [version]::new($sourceInfo.FileMajorPart,$sourceInfo.FileMinorPart,$sourceInfo.FileBuildPart,$sourceInfo.FilePrivatePart)
    [IO.File]::Copy($sourcePath, $exactPath)
    [IO.File]::Copy($sourcePath, $wrongPath)
    $f = Hold $fixture $true $false
    $r = Hold $rootName $true $false
    $s = Hold $store $true $false
    $g = Hold $exactDir $true $false
    $b = Hold $wrongDir $true $false
    $exact = Hold $exactPath $false $true
    $wrong = Hold $wrongPath $false $true
    foreach ($pin in @($f,$s,$g,$b,$exact,$wrong)) { Assert-Fixture ($r.Volume -ceq $pin.Volume) 'Wrong fixture volume' }
    Assert-Fixture ($r.Key -ceq ($f.Key + '/AuroraFox') -and $s.Key -ceq ($r.Key + '/.tq-generations')) 'Wrong fixed root chain'
    Assert-Fixture ($g.Key -ceq ($s.Key + '/' + $trueGeneration) -and $exact.Key -ceq ($g.Key + '/AuroraFox.exe')) 'Wrong canonical exact-image chain'
    Assert-Fixture ($b.Key -ceq ($s.Key + '/' + $wrongGeneration) -and $wrong.Key -ceq ($b.Key + '/AuroraFox.exe')) 'Wrong canonical sibling chain'
    Assert-Fixture ($exact.FileId -cne $wrong.FileId -and $exact.Hash -ceq $wrong.Hash) 'Negative sibling must be byte-identical but a distinct file'
    $pinned = [TrenvoqGenerationImageFixtureNative]::PinFixtureArtifact($exactPath, $exact, $source.Hash, $source.Length)
    $siblingPin = [TrenvoqGenerationImageFixtureNative]::PinFixtureArtifact($wrongPath, $wrong, $source.Hash, $source.Length)
    Expect-FixtureFailure { [void][TrenvoqGenerationImageFixtureNative]::CreateFixtureProbe($wrongPath, $exact, $pinned) } 'Image does not match held artifact identity'
    $child = [TrenvoqGenerationImageFixtureNative]::CreateFixtureProbe($exactPath, $exact, $pinned)
    $pidFromCreationHandle = $child.ProcessId
    $timeFromCreationHandle = $child.CreationFileTime
    Assert-Fixture ($pidFromCreationHandle -gt 0 -and $timeFromCreationHandle -gt 0) 'Instance identity unavailable'
    $proof = $child.Attest($exact, $pinned, $pidFromCreationHandle, $timeFromCreationHandle)
    Assert-Fixture ($proof.ProcessId -eq $pidFromCreationHandle -and $proof.CreationFileTime -eq $timeFromCreationHandle -and
        $proof.Image.FinalKey -ceq $exact.Key -and $proof.Image.FileId -ceq $exact.FileId -and
        $proof.Image.Sha256 -ceq $source.Hash -and $proof.Image.ArtifactVersion -eq $sourceVersion -and
        $proof.VersionProvenance -ceq 'PE_VERSION_RESOURCE_OF_HELD_HASH_PINNED_IMAGE') 'Typed exact running-image evidence mismatched'
    Expect-FixtureFailure { [void]$child.Attest($exact, $pinned, $pidFromCreationHandle, ($timeFromCreationHandle + 1)) } 'Wrong process instance'
    Expect-FixtureFailure { [void]$child.Attest($exact, $pinned, ($pidFromCreationHandle + 1), $timeFromCreationHandle) } 'Wrong process instance'
    Expect-FixtureFailure { [void]$child.Attest($wrong, $siblingPin, $pidFromCreationHandle, $timeFromCreationHandle) } 'Image does not match held artifact identity'
    $child.Dispose()
    Expect-FixtureFailure { [void]$child.Attest($exact, $pinned, $pidFromCreationHandle, $timeFromCreationHandle) } 'Owned child exited or process handle invalid'
    Write-Output 'TRENVOQ_WINDOWS_GENERATION_IMAGE_NATIVE_FIXTURE_OK ntfs=true suspended=true exact_instance=true distinct_same_bytes_denied=true app_started=false production_authority=false'
} finally {
    try { if ($null -ne $child) { $child.Dispose() } }
    finally {
        for ($i = $handles.Count - 1; $i -ge 0; --$i) { $handles[$i].Dispose() }
        if ([IO.Directory]::Exists($fixture)) { [IO.Directory]::Delete($fixture, $true) }
    }
}
