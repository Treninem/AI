[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ARCH -cne 'X64' -or -not $env:RUNNER_TEMP) { throw 'Dedicated disposable Windows x64 Actions runner only; never owner PC.' }
if ([IO.Path]::GetFileName($PSScriptRoot) -cne 'trenvoq-hybrid-broker-windows-dev') { throw 'Exact payload directory name required.' }
$expected = [ordered]@{
    'broker.hpp' = '5525cf0f4616310109a9770334e46616c65a8c5f889d5d677be5c25c6ffc53db'
    'mock.hpp' = '5d9732ae687af59f0d1887e35f152991f1efcd41f81603aaeba08fd80174686b'
    'owned_core_worker_commandline.h' = 'dbb054cf6190a816c8f2626345cf16b2913f85a2d90cb19e6bba73e1389bf602'
    'owned_core_worker_windows.h' = '60592fd21d02b2848b47d55539efae0ec55a4a712f21d4c65a21ef278c15416d'
    'wire.hpp' = 'adbc9910f3bb128793e69a2debed3a9aaf601a7b56cbe410a8ad4c38247b5d19'
    'windows_broker_fixture.cpp' = '1ce0532a4744cca00d7baae4d3b3e6f78d578b26a6241bc59eb7e66b8446dcce'
}
function Assert-PlainPath([string]$Path) {
    $current = Get-Item -LiteralPath $Path -Force
    if (($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Reparse source/path refused: $Path" }
    if (-not $current.PSIsContainer) { $current = $current.Directory }
    while ($null -ne $current) {
        if (($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Reparse ancestor refused: $Path" }
        $current = $current.Parent
    }
}
function Assert-Payload([string]$Root) {
    Assert-PlainPath $Root
    foreach ($name in $expected.Keys) {
        $path = Join-Path $Root $name
        $f = Get-Item -LiteralPath $path -Force
        if ($f.PSIsContainer -or $f.Name -cne $name -or $f.Length -le 0 -or $f.Length -gt 32768) { throw "Exact source or size mismatch: $name" }
        Assert-PlainPath $path
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected[$name]) { throw "SHA mismatch: $name" }
    }
}
function Assert-BatchSafe([string]$Path) {
    if ($Path -match '[^\x20-\x7e]|[%!&|^<>\"]') { throw 'Non-ASCII or shell metacharacter in trusted batch path.' }
}
Assert-Payload $PSScriptRoot
Assert-PlainPath (Join-Path $PSScriptRoot 'PAYLOAD.sha256')
$expectedManifest = @($expected.Keys | ForEach-Object { $expected[$_] + '  ' + $_ })
$actualManifest = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'PAYLOAD.sha256'))
if ($actualManifest.Count -ne $expectedManifest.Count -or (($actualManifest -join "`n") -cne ($expectedManifest -join "`n"))) { throw 'Exact manifest names/order/hash mismatch' }
Write-Output 'WINDOWS_BROKER_SOURCE_PREFLIGHT_PASS exact_six_payload=true'
$vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) { throw 'Official VS toolchain selector missing' }
Assert-PlainPath $vswhere
# Capture native stdout and code directly, no Select-Object pipeline or stale exit code.
$nativePreferencePresent = Test-Path variable:PSNativeCommandUseErrorActionPreference
if ($nativePreferencePresent) { $savedNativePreference = $PSNativeCommandUseErrorActionPreference; $PSNativeCommandUseErrorActionPreference = $false }
try {
    $installPaths = @(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
    $locatorExit = $LASTEXITCODE
} finally { if ($nativePreferencePresent) { $PSNativeCommandUseErrorActionPreference = $savedNativePreference } }
Write-Output "VS_LOCATOR exit=$locatorExit count=$($installPaths.Count)"
if ($locatorExit -ne 0 -or $installPaths.Count -ne 1 -or [string]::IsNullOrWhiteSpace($installPaths[0])) { throw 'MSVC x86-64 unavailable or ambiguous' }
$vsRoot = [IO.Path]::GetFullPath($installPaths[0].Trim())
if (-not (Test-Path -LiteralPath $vsRoot -PathType Container)) { throw 'VS root missing' }
Assert-PlainPath $vsRoot
$vsCommand = Join-Path $vsRoot 'Common7/Tools/VsDevCmd.bat'
if (-not (Test-Path -LiteralPath $vsCommand -PathType Leaf)) { throw 'VS developer environment missing' }
Assert-PlainPath $vsCommand
Assert-BatchSafe $vsCommand
$runnerTemp = [IO.Path]::GetFullPath($env:RUNNER_TEMP)
Assert-PlainPath $runnerTemp
$work = Join-Path $runnerTemp ('trenvoq-broker-ipc-proof-' + [guid]::NewGuid().ToString('N'))
Assert-BatchSafe $work
if (Test-Path -LiteralPath $work) { throw 'Fresh temporary directory collision' }
New-Item -ItemType Directory -Path $work | Out-Null
try {
    foreach ($name in $expected.Keys) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $work $name) }
    Assert-Payload $work
    $batch = Join-Path $work 'compile.cmd'
    $commands = @(
        '@echo off',
        ('call "' + $vsCommand + '" -no_logo -arch=x64 -host_arch=x64'),
        'if errorlevel 1 exit /b 2',
        'if /I not "%VSCMD_ARG_TGT_ARCH%"=="x64" exit /b 3',
        'if /I not "%VSCMD_ARG_HOST_ARCH%"=="x64" exit /b 4',
        'if not defined VCToolsInstallDir exit /b 5',
        'if not exist "%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" exit /b 6',
        ('cd /d "' + $work + '"'),
        'echo MSVC_X64_TOOL=%VCToolsInstallDir%bin\Hostx64\x64\cl.exe',
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /Bv /std:c++17 /EHsc /permissive- /W4 /WX /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 windows_broker_fixture.cpp /Fe:windows_broker_fixture.exe /link /INCREMENTAL:NO',
        'if errorlevel 1 exit /b 7',
        'exit /b 0'
    )
    [IO.File]::WriteAllLines($batch,$commands,[Text.Encoding]::ASCII)
    Push-Location -LiteralPath $work
    try { & $env:ComSpec /d /c compile.cmd; $compileExit = $LASTEXITCODE }
    finally { Pop-Location }
    if ($compileExit -ne 0) { throw "Strict MSVC x64 compilation failed: $compileExit" }
    Assert-Payload $work
    $exe = Join-Path $work 'windows_broker_fixture.exe'
    Assert-PlainPath $exe
    Write-Output "WINDOWS_BROKER_COMPILE_PASS sha256=$((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant())"
    $out = Join-Path $work 'fixture.stdout.log'; $err = Join-Path $work 'fixture.stderr.log'
    $p = Start-Process -FilePath $exe -WorkingDirectory $work -PassThru -NoNewWindow -RedirectStandardOutput $out -RedirectStandardError $err
    try {
        # Only the exact process returned by Start-Process; no name/PID lookup.
        if (-not $p.WaitForExit(90000)) { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(5000) }; throw 'Owned fixture deadline; private jobs closed with root process.' }
        $fixtureExit = $p.ExitCode
    } finally { $p.Dispose(); if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out }; if (Test-Path -LiteralPath $err) { Get-Content -LiteralPath $err } }
    $lines = @(Get-Content -LiteralPath $out)
    $required = @(
        'PASS W1 independent pinned child process handles / private jobs / inherited channels',
        'PASS W2 simultaneous requests exactly one lease',
        'PASS W3 foreign ticket / idle / recovery / duplicate dispatch denied',
        'PASS W8 nonadmitted key / malformed command denied',
        'PASS W4 W5 cross-client switch and confirmed cancellation callback',
        'PASS W6 W9 exact owner process exit / private job empty / no replay',
        'PASS race_counts starts=2 retires=2 dispatches=3 polls=1 cancels=1 quarantined=true',
        'PASS W7 API-first, confirmed nonowner exit does not disturb owner; cancel before dispatch and complete',
        'WINDOWS_HYBRID_BROKER_IPC_FIXTURE_PASS native_client_processes=true fake_worker=true no_model=true no_network=true no_product=true no_replay=true'
    )
    if ($fixtureExit -ne 0 -or $lines.Count -ne $required.Count -or (($lines -join "`n") -cne ($required -join "`n")) -or (Get-Item -LiteralPath $err).Length -ne 0) { throw "Unexpected Windows fixture markers/exit: $fixtureExit" }
    Assert-Payload $PSScriptRoot
    Write-Output 'WINDOWS_BROKER_NATIVE_QUALIFICATION_PASS diagnostic_only=true no_real_worker=true'
} finally {
    # Disposable runner owns cleanup; do not recursively delete any computed path.
    Write-Output 'Disposable runner cleanup deferred to runner.'
}
