# Disposable full-package native loading proof; never load into the live app.
param(
    [Parameter(Mandatory)][string] $GodotExecutable,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string] $GodotSha256
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$windows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
if ($windows -and ($env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP)) {
    throw 'Windows native provider smoke requires a disposable CI runner.'
}
if ([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne [Runtime.InteropServices.Architecture]::X64) {
    throw 'This prototype qualifies only the x86-64 ABI.'
}
$GodotExecutable = (Resolve-Path $GodotExecutable).Path
$scratch = if ($windows) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$root = Join-Path $scratch ('tqprovider-' + [Guid]::NewGuid().ToString('N'))
$abiDir = Join-Path $root 'abi'
$layout = Join-Path $root 'verified-layout'
$utf8 = [Text.UTF8Encoding]::new($false,$true)
$envNames = @('APPDATA','LOCALAPPDATA','XDG_DATA_HOME','XDG_CONFIG_HOME')
$prior = @{}
foreach ($key in $envNames) { $prior[$key] = [Environment]::GetEnvironmentVariable($key) }
$hostPin = $null
$layoutPins = [Collections.Generic.List[IDisposable]]::new()

function Require([bool] $ok,[string] $reason) { if (-not $ok) { throw $reason } }
function ShaStream([IO.Stream] $sourceStream) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [Convert]::ToHexString($sha.ComputeHash($sourceStream)).ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function ShaFile([string] $File) {
    $h = [IO.File]::OpenRead($File)
    try { return ShaStream $h } finally { $h.Dispose() }
}
function Invoke-OwnedGodot([string] $Directory,[string[]] $Argv,[string] $LogName) {
    $log = Join-Path $root $LogName
    # Paths in user arguments go through Windows command-line quoting, not a shell.
    $allArgs = @('--headless','--log-file',('"' + $log + '"')) + $Argv
    $p = Start-Process -FilePath $GodotExecutable -WorkingDirectory $Directory -ArgumentList $allArgs -PassThru
    try {
        if (-not $p.WaitForExit(30000)) {
            $p.Kill()
            $p.WaitForExit()
            throw "Owned Godot process timed out: $LogName"
        }
        Require ($p.ExitCode -eq 0) "Godot exited $($p.ExitCode): $LogName"
        if (Test-Path -LiteralPath $log) { return [IO.File]::ReadAllText($log,$utf8) }
        return ''
    } finally { $p.Dispose() }
}
function TypeSize($api,[string] $name) {
    $sizes = @($api.builtin_class_sizes | Where-Object { $_.build_configuration -ceq 'float_64' })
    Require ($sizes.Count -eq 1) 'No exact float_64 Godot ABI'
    $row = @($sizes[0].sizes | Where-Object { $_.name -ceq $name })
    Require ($row.Count -eq 1 -and $row[0].size -gt 0 -and $row[0].size -le 16) "Unexpected ABI size for $name"
    return [int]$row[0].size
}
function MethodHash($api,[string] $class,[string] $name) {
    $instance = @($api.classes | Where-Object { $_.name -ceq $class })
    Require ($instance.Count -eq 1) "Unknown native class $class"
    $method = @($instance[0].methods | Where-Object { $_.name -ceq $name })
    Require ($method.Count -eq 1 -and $method[0].hash -gt 0) "Unknown native method $class.$name"
    return [long]$method[0].hash
}
function Verify-Package([byte[]] $Manifest,[byte[]] $Signature,[Security.Cryptography.RSA] $Public) {
    Require ($Public.VerifyData($Manifest,$Signature,[Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.RSASignaturePadding]::Pkcs1)) 'Fixture package signature rejected'
    $rows = $utf8.GetString($Manifest) | ConvertFrom-Json
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $keep = [Collections.Generic.List[IDisposable]]::new()
    $success = $false
    try {
        Require (($rows.files.Count -eq $fileNames.Count) -and $rows.schema -ceq 'trenvoq.native.provider.fixture.v1') 'Wrong signed fixture inventory'
        foreach ($row in $rows.files) {
            Require (($row.name -cin $fileNames) -and $seen.Add($row.name)) 'Unauthorized fixture path'
            $p = Join-Path $layout $row.name
            $attrs = [IO.File]::GetAttributes($p)
            Require (($attrs -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and
                ($attrs -band [IO.FileAttributes]::Directory) -eq 0) 'Unsafe fixture entry type'
            $stream = [IO.File]::Open($p,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            $keep.Add($stream)
            if ($stream.Length -ne $row.length -or (ShaStream $stream) -cne $row.sha) { throw 'Fixture package file digest mismatch' }
        }
        Require (@([IO.Directory]::EnumerateFileSystemEntries($layout)).Count -eq $fileNames.Count) 'Unlisted full-package fixture artifact'
        $success = $true
        return ,$keep
    } finally { if (-not $success) { foreach ($h in $keep) { $h.Dispose() } } }
}

try {
    [void][IO.Directory]::CreateDirectory($abiDir)
    [void][IO.Directory]::CreateDirectory($layout)
    $env:APPDATA = Join-Path $root 'roaming'
    $env:LOCALAPPDATA = Join-Path $root 'local'
    $env:XDG_DATA_HOME = Join-Path $root 'xdg-data'
    $env:XDG_CONFIG_HOME = Join-Path $root 'xdg-conf'
    foreach ($key in $envNames) {
        $path = [Environment]::GetEnvironmentVariable($key)
        [void][IO.Directory]::CreateDirectory($path)
    }

    $hostPin = [IO.File]::Open($GodotExecutable,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    Require ((ShaStream $hostPin) -ceq $GodotSha256) 'Unexpected Godot host digest'
    [void](Invoke-OwnedGodot $abiDir @('--dump-gdextension-interface','--dump-extension-api') 'api.log')
    $api = [IO.File]::ReadAllText((Join-Path $abiDir 'extension_api.json'),$utf8) | ConvertFrom-Json -Depth 100
    Require ($api.header.version_major -eq 4 -and $api.header.precision -ceq 'single' -and
        $api.header.version_build -ceq 'official' -and
        (($windows -and $api.header.version_minor -eq 7 -and $api.header.version_patch -eq 1) -or
         (-not $windows -and $api.header.version_minor -eq 8 -and $api.header.version_patch -eq 0))) 'Unexpected official host version or precision'
    $symbols = [ordered]@{
        TQ_STRINGNAME_SIZE=(TypeSize $api 'StringName'); TQ_STRING_SIZE=(TypeSize $api 'String')
        TQ_DICTIONARY_SIZE=(TypeSize $api 'Dictionary'); TQ_REGISTER_HASH=(MethodHash $api 'Engine' 'register_singleton')
        TQ_UNREGISTER_HASH=(MethodHash $api 'Engine' 'unregister_singleton'); TQ_HAS_HASH=(MethodHash $api 'Engine' 'has_singleton')
        TQ_NOTIFICATION_HASH=(MethodHash $api 'Object' 'notification')
    }
    $defines = foreach ($key in $symbols.Keys) { '#define ' + $key + ' ' + $symbols[$key].ToString() }
    [IO.File]::WriteAllLines((Join-Path $abiDir 'trenvoq_provider_abi.h'),[string[]]$defines,$utf8)
    $source = (Resolve-Path (Join-Path $PSScriptRoot '../native/managed_provider_registration.c')).Path
    $libName = if ($windows) { 'managed_provider.dll' } else { 'managed_provider.so' }
    $lib = Join-Path $layout $libName
    if ($windows) {
        $vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
        Require (Test-Path -LiteralPath $vswhere) 'Official Visual Studio toolchain selector missing'
        $vs = (& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
        Require (-not [string]::IsNullOrWhiteSpace($vs)) 'MSVC x86-64 toolchain unavailable'
        $vsCommand = Join-Path $vs 'Common7/Tools/VsDevCmd.bat'
        $bat = Join-Path $abiDir 'compile.cmd'
        $commands = @(
            '@echo off',
            ('call "' + $vsCommand + '" -no_logo -arch=x64'),
            'if errorlevel 1 exit /b 2',
            ('cd /d "' + $abiDir + '"'),
            ('cl /nologo /TC /LD /MT /W4 /WX /wd4191 /I"' + $abiDir + '" "' + $source + '" /link /MANIFEST:EMBED /IMPLIB:"' + (Join-Path $abiDir 'managed_provider.lib') + '" /OUT:"' + $lib + '"'),
            'exit /b %errorlevel%'
        )
        [IO.File]::WriteAllLines($bat,$commands,[Text.Encoding]::ASCII)
        & $env:ComSpec /d /c $bat
    } else {
        & cc -std=c11 -Wall -Wextra -Werror -Wno-cast-function-type -fPIC -shared -fvisibility=hidden -I $abiDir $source -o $lib
    }
    Require ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $lib)) 'Native provider compilation failed'

    $flavor = if ($windows) { 'windows.x86_64' } else { 'linux.x86_64' }
    [IO.File]::WriteAllText((Join-Path $layout 'project.godot'),"config_version=5" + [Environment]::NewLine + '[application]' +
        [Environment]::NewLine + 'config/name="NativeRegistrationFixture"' + [Environment]::NewLine,$utf8)
    $descriptor = Join-Path $layout 'managed_provider.gdextension'
    $lines = @('[configuration]','entry_symbol = "trenvoq_managed_provider_init"','compatibility_minimum = "4.7"',
        'reloadable = false','[libraries]',($flavor + ' = "res://' + $libName + '"'))
    [IO.File]::WriteAllLines($descriptor,$lines,$utf8)
    [IO.File]::Copy((Join-Path $PSScriptRoot 'managed_provider_native_registration.gd'),(Join-Path $layout 'probe.gd'))
    [IO.File]::Copy((Join-Path $PSScriptRoot 'managed_provider_native_typed_calls.gd'),(Join-Path $layout 'typed_calls.gd'))
    $fileNames = @('project.godot','managed_provider.gdextension',$libName,'probe.gd','typed_calls.gd')
    $files = foreach ($item in $fileNames) {
        $f = Join-Path $layout $item
        [ordered]@{name=$item; length=(Get-Item -LiteralPath $f).Length; sha=(ShaFile $f)}
    }
    $manifest = $utf8.GetBytes(([ordered]@{schema='trenvoq.native.provider.fixture.v1';files=@($files)} |
        ConvertTo-Json -Depth 5 -Compress))
    $key = [Security.Cryptography.RSA]::Create(2048)
    $verifier = [Security.Cryptography.RSA]::Create()
    try {
        $verifier.ImportParameters($key.ExportParameters($false))
        $sig = $key.SignData($manifest,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
        $original = [IO.File]::ReadAllBytes($descriptor)
        [IO.File]::AppendAllText($descriptor,'tampered before load',$utf8)
        try {
            $discard = Verify-Package $manifest $sig $verifier
            foreach ($h in $discard) { $h.Dispose() }
            throw 'Tampered descriptor reached verified loading path'
        } catch { if ($_.Exception.Message -cne 'Fixture package file digest mismatch') { throw } }
        [IO.File]::WriteAllBytes($descriptor,$original)
        $layoutPins = Verify-Package $manifest $sig $verifier
    } finally { $key.Dispose(); $verifier.Dispose() }
    # No editor import and no .godot extension list. The probe checks absence
    # before an explicit load, after authenticating the whole fixture layout.
    $expectedHash = if ($windows) { 'a13da4feb' } else { '6b1d9928d' }
    $log = Invoke-OwnedGodot $layout @('--script','res://probe.gd','--',$expectedHash) 'registration.log'
    Write-Output $log
    Require ($log.Contains('TRENVOQ_NATIVE_MANAGED_REGISTRATION_OK') -and $log -notmatch 'SCRIPT ERROR:|Parse Error:|ERROR:') 'Native registration proof failed'
    Write-Output 'TRENVOQ_AUTHENTICATED_FIXTURE_PROVIDER_LOAD_OK pinned_host=true signed_fixture=true tampered_before_load_denied=true managed_ready=false no_helper_started=true'
} finally {
    foreach ($handle in $layoutPins) { $handle.Dispose() }
    if ($null -ne $hostPin) { $hostPin.Dispose() }
    foreach ($key in $prior.Keys) { [Environment]::SetEnvironmentVariable($key,$prior[$key]) }
    if ([IO.Directory]::Exists($root)) { [IO.Directory]::Delete($root,$true) }
}
