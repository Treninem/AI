[CmdletBinding()]
param([string] $NativeDispatcherExe)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($NativeDispatcherExe -and !$IsWindows) { throw 'Real owned dispatcher requires the disposable Windows runner' }
$repo = Split-Path -Parent $PSScriptRoot
$native = Join-Path $repo 'update/native'
$source = @('windows_generation_signed_inventory.cs','windows_generation_trial_containment.cs','windows_generation_inert_preflight.cs',
    'windows_generation_staged_admission.cs','windows_generation_pending_journal.cs','windows_managed_dispatcher_owner.cs')
$temp = Join-Path ([IO.Path]::GetTempPath()) ('tq-owner-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try {
    $fixture = Join-Path $repo 'tests/fixtures/windows_managed_dispatcher_owner_fixture.cs'
    $pinned = [byte[]]@(1,8,2,7)
    if ($NativeDispatcherExe) {
        $base = Join-Path $temp 'synthetic-install'
        $dispatcher = Join-Path $base '.tq-dispatcher'
        $outside = Join-Path $temp 'tq-dispatcher-scratch-owned'
        foreach ($i in @($base,$dispatcher,$outside)) { [void][IO.Directory]::CreateDirectory($i) }
        $bridgeFile = Join-Path $base 'AuroraFox.exe'
        $path = Join-Path $dispatcher 'TrenvoqManagedDispatcher.exe'
        [IO.File]::Copy((Resolve-Path -LiteralPath $NativeDispatcherExe).Path,$path)
        # Exact lease slot is a production identity predicate, but this install
        # and its separately owned scratch are both undisclosed disposable paths.
        [IO.File]::WriteAllBytes((Join-Path $base 'owner.lease'),[byte[]]@(1))
        # Never executed. Use inbox Framework64 csc as in the signed-stage smoke:
        # PowerShell Add-Type can emit the attribute without a native VERSIONINFO.
        $compiler = Join-Path ([IO.Directory]::GetParent([Environment]::SystemDirectory).FullName) 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'Expected inbox Framework64 compiler for versioned bridge fixture' }
        $fixtureSource = Join-Path $temp 'synthetic-bridge.cs'
        [IO.File]::WriteAllText($fixtureSource,'using System.Reflection; [assembly: AssemblyVersion("1.5.0.5")][assembly: AssemblyFileVersion("1.5.0.5")] class SyntheticBridge { static int Main() { return 1; } }')
        & $compiler /nologo /target:exe /platform:x64 /optimize+ "/out:$bridgeFile" $fixtureSource
        if ($LASTEXITCODE -ne 0 -or ![IO.File]::Exists($bridgeFile)) { throw 'Versioned synthetic bridge PE was not built' }

        # Check this synthetic PE before digest/signature preparation. The
        # extended DOS form is also checked; it is what the production pin yields.
        $pe = [System.Reflection.PortableExecutable.PEReader]::new([IO.File]::OpenRead($bridgeFile))
        try { $resources = $pe.PEHeaders.PEHeader.ResourceTableDirectory.Size } finally { $pe.Dispose() }
        function Read-FixedVersion([string] $image) {
            $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($image)
            return [Version]::new($info.FileMajorPart,$info.FileMinorPart,$info.FileBuildPart,$info.FilePrivatePart)
        }
        $normal = Read-FixedVersion $bridgeFile
        $extended = Read-FixedVersion ('\\?\' + [IO.Path]::GetFullPath($bridgeFile))
        Write-Output "TRENVOQ_DISPATCHER_BRIDGE_FIXTURE_PE normal=$normal extended=$extended resource_table_bytes=$resources"
        if ($resources -le 0 -or $normal -ne [Version]'1.5.0.5' -or $extended -ne [Version]'1.5.0.5') {
            throw 'Synthetic bridge native VERSIONINFO must report exact 1.5.0.5 in both Win32 path forms'
        }
        $pinned = [IO.File]::ReadAllBytes($bridgeFile)
        $helper = [IO.File]::ReadAllBytes($path)
    } else {
        $helper = [byte[]]@(6,1,7)
    }

    $bridgeHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($pinned)).ToLowerInvariant()
    $helperHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($helper)).ToLowerInvariant()
    $bridge = [Text.Encoding]::UTF8.GetBytes('{"channel":"stable","version":"1.5.0.5","windows_components":{"descriptor":{"schema":"trenvoq.windows.components.v1","base_version":"1.5.0.4","target_version":"1.5.0.5","files":[{"path":"AuroraFox.exe","size":'+$pinned.Length+',"sha256":"'+$bridgeHash+'"}]}}}')
    $bundleText = '{"schema":"trenvoq.windows.dispatcher.bundle.v1","channel":"stable","bridge_version":"1.5.0.5","bridge_sha256":"'+$bridgeHash+'","helper":{"path":"TrenvoqManagedDispatcher.exe","size":'+$helper.Length+',"sha256":"'+$helperHash+'"}}'
    $rsa = [Security.Cryptography.RSA]::Create(4096)
    try {
        $foreign = [Convert]::ToBase64String($rsa.ExportSubjectPublicKeyInfo())
        function Sign([byte[]] $raw) {
            return ,$rsa.SignData($raw,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
        }
        foreach ($item in @{
            bridge=$bridge; bundle=[Text.Encoding]::UTF8.GetBytes($bundleText);
            wrongBridge=[Text.Encoding]::UTF8.GetBytes($bundleText.Replace($bridgeHash,('a'*64)));
            wrongHelper=[Text.Encoding]::UTF8.GetBytes($bundleText.Replace($helperHash,('b'*64)));
            wrongLeaf=[Text.Encoding]::UTF8.GetBytes($bundleText.Replace('TrenvoqManagedDispatcher.exe','Other.exe'))
        }.GetEnumerator()) {
            [IO.File]::WriteAllBytes((Join-Path $temp ($item.Key+'.json')),$item.Value)
            [IO.File]::WriteAllBytes((Join-Path $temp ($item.Key+'.sig')),(Sign $item.Value))
        }
    } finally { $rsa.Dispose() }

    $exactInventory = [IO.File]::ReadAllText((Join-Path $native $source[0]))
    $replace = [regex]'(ReleaseDerBase64\s*=\s*")[A-Za-z0-9+/=]+(")'
    if ($replace.Matches($exactInventory).Count -ne 1) { throw 'Cannot isolate fixture trust' }
    $driver = Join-Path $temp 'driver.ps1'
    @'
param($Root,$Native,$Fixture,$IsolatedTrust,$RunNative)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -Path @(@($Fixture) + @(Get-ChildItem -LiteralPath $Native -Filter '*.cs' | ForEach-Object FullName))
function Bytes($name) { return ,([IO.File]::ReadAllBytes((Join-Path $Root $name))) }
function Denied([scriptblock] $call,$reason) {
    $denied = $false
    try { & $call | Out-Null } catch { if ($_.Exception.ToString().Contains($reason)) { $denied=$true } else { throw } }
    if (!$denied) { throw ('Expected closed branch: '+$reason) }
}
function ParseBundle($name) {
    [Trenvoq.Tests.DispatcherFixture]::Parse((Bytes bridge.json),(Bytes bridge.sig),(Bytes ($name+'.json')),(Bytes ($name+'.sig')))
}
if ($IsolatedTrust -ne 'yes') {
    Denied { ParseBundle 'bundle' } 'Invalid release signature'
    Write-Output 'TRENVOQ_DISPATCHER_PRODUCTION_ANCHOR_DENIES_FIXTURE_OK'
    exit 0
}
[void](ParseBundle 'bundle')
Denied { ParseBundle 'wrongBridge' } 'not bound to the exact bridge'
Denied { ParseBundle 'wrongLeaf' } 'Unexpected dispatcher bundle image'
Write-Output 'TRENVOQ_DISPATCHER_BUNDLE_PARSE_OK purpose_bound=true exact_bridge=true foreign_leaf_denied=true'
if ($RunNative -eq 'yes') {
    $install = Join-Path $Root 'synthetic-install'
    $scratch = Join-Path $Root 'tq-dispatcher-scratch-owned'
    $wire = [IO.MemoryStream]::new()
    $writer = [IO.BinaryWriter]::new($wire)
    $writer.Write([Text.Encoding]::ASCII.GetBytes('TQD1'))
    $bridgeRaw = Bytes bridge.json
    foreach ($word in @(1,$bridgeRaw.Length,512,0,0,0,0)) { $writer.Write([uint32]$word) }
    $writer.Write($bridgeRaw)
    $writer.Write((Bytes bridge.sig))
    $request = $wire.ToArray()
    $writer.Dispose()
    function Launch($name,[bool]$exclusive) {
        [Trenvoq.Tests.DispatcherFixture]::Probe($install,$scratch,$bridgeRaw,(Bytes bridge.sig),
            (Bytes ($name+'.json')),(Bytes ($name+'.sig')),$request,$exclusive,12000)
    }
    Denied { Launch 'bundle' $false } 'exclusive native install lease'
    Denied { Launch 'wrongHelper' $true } 'content does not match signed bundle'
    $unapproved = Join-Path $install '.tq-dispatcher/unapproved.txt'
    [IO.File]::WriteAllText($unapproved,'disposable fixture')
    try { Denied { Launch 'bundle' $true } 'Unexpected entry in dispatcher' } finally { Remove-Item -LiteralPath $unapproved }
    # The helper itself still uses production trust. It should reject the
    # foreign manifest after the exact isolated-authorized launch.
    if ((Launch 'bundle' $true) -ne 2) { throw 'Owned helper did not return its exact negative diagnostic' }
    if (@(Get-ChildItem -LiteralPath $scratch -Force).Count -ne 0) { throw 'Private scratch was mutated' }
    Write-Output 'TRENVOQ_DISPATCHER_OWNED_ROUNDTRIP_OK exact_native_image=true private_pipes=true sidecar_denied=true bad_hash_denied=true lease_required=true activation=false'
}
'@ | Set-Content -LiteralPath $driver -Encoding utf8
    $pwsh = (Get-Process -Id $PID).Path
    foreach ($case in @('no','yes')) {
        $here = Join-Path $temp ('compiler-' + $case)
        [void][IO.Directory]::CreateDirectory($here)
        foreach ($s in $source) { Copy-Item -LiteralPath (Join-Path $native $s) -Destination $here }
        if ($case -eq 'yes') {
            # Alternative public key exists only in this throwaway compiled test,
            # never in production driver, helper or project dependency.
            [IO.File]::WriteAllText((Join-Path $here $source[0]),$replace.Replace($exactInventory,('${1}'+$foreign+'${2}'),1))
        }
        $nativeCase = if ($NativeDispatcherExe) { 'yes' } else { 'no' }
        & $pwsh -NoLogo -NoProfile -File $driver $temp $here $fixture $case $nativeCase
        if ($LASTEXITCODE -ne 0) { throw "Dispatcher fixture case $case failed" }
    }
} finally { Remove-Item -Recurse -Force -LiteralPath $temp }
