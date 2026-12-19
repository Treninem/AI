# Test only. No inputs, product imports, process launch, or update/profile access.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) {
    throw 'Test requires Windows on an NTFS scratch volume.'
}
Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class TrenvoqPointerFixtureMove {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool MoveFileExW(string source, string destination, uint flags);
}
'@

function Assert-Fixture([bool] $Condition, [string] $Failure) {
    if (-not $Condition) { throw $Failure }
}

$utf8 = [Text.UTF8Encoding]::new($false, $true)
$root = [IO.Path]::GetFullPath([IO.Path]::Combine($env:RUNNER_TEMP, 'tq-pointer-test-' + [Guid]::NewGuid().ToString('N')))
$volume = [IO.Path]::GetPathRoot($root)
Assert-Fixture ($volume -cmatch '^[A-Za-z]:\\$' -and [IO.DriveInfo]::new($volume).DriveFormat -eq 'NTFS') 'Fixed local-drive NTFS path required.'
Assert-Fixture ([IO.DriveInfo]::new($volume).DriveType -eq [IO.DriveType]::Fixed) 'Non-fixed scratch drive refused.'
$trust = @{
    'generation-04' = @{ Version = '1.5.0.4'; Hash = '8677dbfc6e6d24713398d2fbf96ef2982650c4f0b40edad52941c3a8e7b7fec5' }
    'generation-05' = @{ Version = '1.5.0.5'; Hash = '1da82de61792432f2a50ef3c7173f3ac4a5b3b69a2081cae12518de43352eae0' }
}

function Assert-PlainPath([string] $Path, [switch] $MissingLeaf) {
    $expected = [IO.Path]::GetFullPath($Path)
    Assert-Fixture ([string]::Equals($expected, $Path, [StringComparison]::OrdinalIgnoreCase) -and
        [string]::Equals([IO.Path]::GetPathRoot($Path), $volume, [StringComparison]::OrdinalIgnoreCase)) 'Noncanonical or other-volume path.'
    while ($Path) {
        try {
            $attrs = [IO.File]::GetAttributes($Path)
            Assert-Fixture (($attrs -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'Reparse entry refused.'
        } catch [IO.FileNotFoundException] {
            if (-not ($MissingLeaf -and $Path -eq $expected)) { throw }
        }
        $Path = [IO.Path]::GetDirectoryName($Path)
    }
}

function Write-DurableNew([string] $Path, [byte[]] $Bytes) {
    Assert-PlainPath $Path -MissingLeaf
    $stream = [IO.FileStream]::new($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::WriteThrough)
    try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}

# Asset bytes and the corresponding version oracle are synthetic pins built into
# this test. Never derive admission facts from command-line or app input.
function Get-VerifiedFixture([ValidateSet('generation-04','generation-05')][string] $Name) {
    $path = [IO.Path]::Combine($root, $Name, 'app.fixture')
    Assert-PlainPath $path
    $stream = [IO.FileStream]::new($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $pin = $trust[$Name]
        $oracle = $utf8.GetBytes("TRENVOQ-FIXTURE:$($pin.Version)`n")
        Assert-Fixture ($stream.Length -eq $oracle.Length) 'Wrong candidate length.'
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hex = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
        finally { $sha.Dispose() }
        $stream.Position = 0
        $reader = [IO.StreamReader]::new($stream, $utf8, $false, 1024, $true)
        try { $payload = $reader.ReadToEnd() } finally { $reader.Dispose() }
        Assert-Fixture ($hex -ceq $pin.Hash -and $payload -ceq $utf8.GetString($oracle)) 'Wrong candidate hash/version.'
        # Keep the verified bytes pinned against writes/deletes until switch finishes.
        return $stream
    } catch { $stream.Dispose(); throw }
}

$pointer = [IO.Path]::Combine($root, 'active')
$leasePath = [IO.Path]::Combine($root, 'pointer.lease')
function Open-WriterLease {
    Assert-PlainPath $leasePath -MissingLeaf
    return [IO.File]::Open($leasePath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
}
function Read-FixturePointer {
    Assert-PlainPath $pointer
    $stream = [IO.File]::Open($pointer, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
    try {
        Assert-Fixture ($stream.Length -eq 14) 'Wrong pointer byte length.'
        $reader = [IO.StreamReader]::new($stream, $utf8, $false, 1024, $true)
        try { $value = $reader.ReadToEnd() } finally { $reader.Dispose() }
        Assert-Fixture ($value -ceq "generation-04`n" -or $value -ceq "generation-05`n") 'Unknown pointer.'
        return $value.Substring(0, 13)
    } finally { $stream.Dispose() }
}

function Set-FixturePointer(
    [ValidateSet('generation-04','generation-05')][string] $Expected,
    [ValidateSet('generation-04','generation-05')][string] $Target,
    [switch] $BeforeCommitStop
) {
    $held = Open-WriterLease
    $old = $null
    $next = $null
    try {
        Assert-Fixture ($Expected -cne $Target) 'Expected distinct old and target.'
        # Compare committed pointer before reading either generation's payload.
        Assert-Fixture ((Read-FixturePointer) -ceq $Expected) 'Stale expected pointer.'
        $old = Get-VerifiedFixture $Expected
        $next = Get-VerifiedFixture $Target
        $stage = [IO.Path]::Combine($root, 'active-stage-' + [Guid]::NewGuid().ToString('N'))
        Write-DurableNew $stage ($utf8.GetBytes("$Target`n"))
        if ($BeforeCommitStop) { return }  # Explicitly leave stale stage; never recover by scanning it.
        Assert-PlainPath $stage
        Assert-Fixture ((Read-FixturePointer) -ceq $Expected) 'Pointer changed before commit.'
        # REPLACE_EXISTING | WRITE_THROUGH. No COPY_ALLOWED or cross-volume fallback.
        if (-not [TrenvoqPointerFixtureMove]::MoveFileExW($stage, $pointer, 9)) {
            $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
            throw [ComponentModel.Win32Exception]::new($code)
        }
        Assert-Fixture ((Read-FixturePointer) -ceq $Target) 'Committed pointer readback failed.'
    } finally {
        if ($null -ne $next) { $next.Dispose() }
        if ($null -ne $old) { $old.Dispose() }
        $held.Dispose()
    }
}
function Expect-FixtureFailure([scriptblock] $Action, [string] $MessagePattern) {
    try { & $Action } catch {
        if ($_.Exception.Message -like $MessagePattern) { return }
        throw
    }
    throw "Expected failure ($MessagePattern), but action succeeded."
}

$created = $false
try {
    Assert-PlainPath ([IO.Path]::GetDirectoryName($root))
    Assert-Fixture (-not [IO.Directory]::Exists($root)) 'Unexpected existing fixture root.'
    [void][IO.Directory]::CreateDirectory($root)
    $created = $true
    foreach ($key in $trust.Keys) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($root,$key))
        Write-DurableNew ([IO.Path]::Combine($root,$key,'app.fixture')) ($utf8.GetBytes("TRENVOQ-FIXTURE:$($trust[$key].Version)`n"))
    }
    Write-DurableNew $pointer ($utf8.GetBytes("generation-04`n"))
    Assert-Fixture ((Read-FixturePointer) -ceq 'generation-04') 'Initial committed selection failed.'

    $exclusive = Open-WriterLease
    try {
        $blocked = $false
        try { $other = Open-WriterLease; $other.Dispose() } catch [IO.IOException] { $blocked = $true }
        Assert-Fixture $blocked 'Second writer lease should have been denied.'
    } finally { $exclusive.Dispose() }

    Set-FixturePointer generation-04 generation-05 -BeforeCommitStop
    Assert-Fixture ((Read-FixturePointer) -ceq 'generation-04') 'Pre-commit interruption changed selection.'
    Assert-Fixture ([IO.Directory]::GetFiles($root,'active-stage-*').Length -eq 1) 'Interrupted stage was not left.'

    $blockedReader = [IO.File]::Open($pointer, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $blocked = $false
        try { Set-FixturePointer generation-04 generation-05 }
        catch [ComponentModel.Win32Exception] {
            if ($_.Exception.NativeErrorCode -notin @(5,32,33)) { throw }
            $blocked = $true
        }
        Assert-Fixture $blocked 'Windows should deny replacing a destination opened without delete sharing.'
    } finally { $blockedReader.Dispose() }
    Assert-Fixture ((Read-FixturePointer) -ceq 'generation-04') 'Failed native replacement changed selection.'

    $cand = [IO.Path]::Combine($root,'generation-05','app.fixture')
    [IO.File]::WriteAllText($cand, "TRENVOQ-FIXTURE:1.5.0.6`n", $utf8)
    Expect-FixtureFailure { Set-FixturePointer generation-05 generation-04 } 'Stale expected pointer.'
    Expect-FixtureFailure { Set-FixturePointer generation-04 generation-05 } 'Wrong candidate hash/version.'
    Assert-Fixture ((Read-FixturePointer) -ceq 'generation-04') 'Unverified candidate changed selection.'
    [IO.File]::WriteAllText($cand, "TRENVOQ-FIXTURE:1.5.0.5`n", $utf8)
    Set-FixturePointer generation-04 generation-05
    Set-FixturePointer generation-05 generation-04  # Explicit fixture-authorized inverse CAS.
    Assert-Fixture ((Read-FixturePointer) -ceq 'generation-04') 'Rollback did not restore old selection.'
    Assert-Fixture ([IO.Directory]::GetFiles($root,'active-stage-*').Length -eq 2) 'Stale stages were unexpectedly reused.'

    [IO.File]::WriteAllText($pointer, "generation-99`n", $utf8)
    Expect-FixtureFailure { Set-FixturePointer generation-04 generation-05 } 'Unknown pointer.'
    Write-Output 'TRENVOQ_GENERATION_POINTER_NATIVE_FIXTURE_OK ntfs=true stale_stage=true failed_replace=true fence=true rollback=true corrupt_hold=true'
} finally {
    if ($created) { [IO.Directory]::Delete($root, $true) }
}
