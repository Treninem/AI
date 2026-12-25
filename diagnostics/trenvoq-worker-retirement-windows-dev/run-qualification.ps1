[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ARCH -cne 'X64' -or -not $env:RUNNER_TEMP) { throw 'Dedicated disposable Windows x64 Actions runner only; never owner PC.' }
if ([IO.Path]::GetFileName($PSScriptRoot) -cne 'trenvoq-worker-retirement-windows-dev') { throw 'Exact payload directory name required.' }
$expected = [ordered]@{
    'loopback_endpoint_windows.hpp' = 'ca9c2ce04a7230a9e512e9c25b50bb9b41d70d614548d23d42abb84821b1630f'
    'owned_core_worker_commandline.h' = 'dbb054cf6190a816c8f2626345cf16b2913f85a2d90cb19e6bba73e1389bf602'
    'owned_core_worker_windows_p1.h' = '4a9fecfdd201d68d9f3908019ff99286b72247051f2f35d3e87014585cd46fad'
    'retirement_policy.hpp' = '8c61fe50e931bfa5aa20875910cc71ded3d24844beca50cc2c80936a6a3818d6'
    'retirement_policy_test.cpp' = '2ec477d85763c203294f6c7d98cf3c42494d6dbe1a5a2f61f0e65a30f1065a97'
    'windows_worker_retirement_fixture.cpp' = '77697ab95de9bbdea1a4280a7e98d1f91bec6b2b0ccd04b0b4a1361c3f577c6b'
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
$evidence = Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) 'trenvoq-p1-evidence'
if (-not (Test-Path -LiteralPath $evidence -PathType Container)) { throw 'Evidence folder missing' }
Assert-PlainPath $evidence
Assert-Payload $PSScriptRoot
Assert-PlainPath (Join-Path $PSScriptRoot 'PAYLOAD.sha256')
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'PAYLOAD.sha256') -Destination (Join-Path $evidence 'PAYLOAD.sha256')
$expectedManifest = @($expected.Keys | ForEach-Object { $expected[$_] + '  ' + $_ })
$actualManifest = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'PAYLOAD.sha256'))
if ($actualManifest.Count -ne $expectedManifest.Count -or (($actualManifest -join "`n") -cne ($expectedManifest -join "`n"))) { throw 'Exact manifest names/order/hash mismatch' }
Write-Output 'WINDOWS_P1_SOURCE_PREFLIGHT_PASS exact_six_payload=true'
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
$work = Join-Path $runnerTemp ('trenvoq-worker-retirement-proof-' + [guid]::NewGuid().ToString('N'))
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
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /Bv /std:c++17 /EHsc /permissive- /W4 /WX /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00 windows_worker_retirement_fixture.cpp /Fe:windows_worker_retirement_fixture.exe /link /INCREMENTAL:NO Ws2_32.lib Iphlpapi.lib',
        'if errorlevel 1 exit /b 7',
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /std:c++17 /EHsc /permissive- /W4 /WX retirement_policy_test.cpp /Fe:retirement_policy_test.exe /link /INCREMENTAL:NO',
        'if errorlevel 1 exit /b 8',
        'retirement_policy_test.exe',
        'if errorlevel 1 exit /b 9',
        'exit /b 0'
    )
    [IO.File]::WriteAllLines($batch,$commands,[Text.Encoding]::ASCII)
    $compileOut = Join-Path $work 'compile.stdout.log'
    $compileErr = Join-Path $work 'compile.stderr.log'
    $compiler = Start-Process -FilePath $env:ComSpec -ArgumentList @('/d','/c','compile.cmd') -WorkingDirectory $work -PassThru -NoNewWindow -RedirectStandardOutput $compileOut -RedirectStandardError $compileErr
    try {
        if (-not $compiler.WaitForExit(120000)) { if (-not $compiler.HasExited) { $compiler.Kill(); [void]$compiler.WaitForExit(5000) }; throw 'Owned compile deadline' }
        $compileExit = $compiler.ExitCode
    } finally { $compiler.Dispose(); if (Test-Path -LiteralPath $compileOut) { Get-Content -LiteralPath $compileOut }; if (Test-Path -LiteralPath $compileErr) { Get-Content -LiteralPath $compileErr } }
    if ($compileExit -ne 0) { throw "Strict MSVC x64 compilation failed: $compileExit" }
    $policyMarker = @(Get-Content -LiteralPath $compileOut | Where-Object { $_ -ceq 'P1_PORTABLE_POLICY_PASS combinations=128 explicit=4 windows_api_used=false no_process=true' })
    if ($policyMarker.Count -ne 1) { throw 'Missing exact portable-policy marker' }
    $r3PolicyMarker = @(Get-Content -LiteralPath $compileOut | Where-Object { $_ -ceq 'P1_R3_RETIREMENT_POLICY_PASS phases=512 changed=1 explicit=6 no_admission_change=true windows_api_used=false' })
    if ($r3PolicyMarker.Count -ne 1) { throw 'Missing exact R3 retirement-policy marker' }
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value 'P1_MSVC_COMPILE_AND_POLICY_PASS'
    Assert-Payload $work
    $exe = Join-Path $work 'windows_worker_retirement_fixture.exe'
    Assert-PlainPath $exe
    Write-Output "WINDOWS_P1_COMPILE_PASS sha256=$((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant())"
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value "P1_COMPILE_SHA256=$((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant())"
    $out = Join-Path $work 'fixture.stdout.log'; $err = Join-Path $work 'fixture.stderr.log'
    $p = Start-Process -FilePath $exe -WorkingDirectory $work -PassThru -NoNewWindow -RedirectStandardOutput $out -RedirectStandardError $err
    try {
        # Only the exact process returned by Start-Process; no name/PID lookup.
        if (-not $p.WaitForExit(90000)) { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(5000) }; throw 'Owned fixture deadline; private jobs closed with root process.' }
        $fixtureExit = $p.ExitCode
    } finally { $p.Dispose(); if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out }; if (Test-Path -LiteralPath $err) { Get-Content -LiteralPath $err } }
    $lines = @(Get-Content -LiteralPath $out)
    $required = @(
        'PASS P1A root exited while private job active and own descendant listener held',
        'PASS P1B stale receipt denied, timeout pending, second launch refused while descendant alive',
        'PASS P1C exact private job terminated, root exited, ActiveProcesses=0 and endpoint clear/bind before receipt',
        'PASS P1D same port second activation after confirmed retirement; new worker retired',
        'PASS P1E foreign endpoint rebind and prelaunch collision quarantine; unrelated peer survives',
        'PASS P1F independent restart process refuses synthetic unresolved prior epoch, no new start',
        'PASS P1G destructor cleanup observation: descendant listener gone, no second activation',
        'WINDOWS_P1_WORKER_RETIREMENT_PASS benign_children=true native_job=true loopback_only=true no_model=true no_product=true durable_restart=false same_socket_transport=false'
    )
    if ($lines.Count -ne ($required.Count + 1) -or $lines[3] -cnotmatch '^P1_R3_NATIVE_OWNED_DRAIN_POLLS=[0-9]{1,6}$') { throw 'Expected exact R3 native observation after P1C' }
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value $lines[3]
    $lines = @($lines[0..2] + $lines[4..($lines.Count-1)])
    if ($fixtureExit -ne 0 -or $lines.Count -ne $required.Count -or (($lines -join "`n") -cne ($required -join "`n")) -or (Get-Item -LiteralPath $err).Length -ne 0) { throw "Unexpected Windows fixture markers/exit: $fixtureExit" }
    Assert-Payload $PSScriptRoot
    Write-Output 'WINDOWS_P1_NATIVE_QUALIFICATION_PASS diagnostic_only=true benign_worker_only=true no_model=true'
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value 'P1_NATIVE_QUALIFICATION_PASS'
} catch {
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value 'P1_QUALIFICATION_FAILED'
    throw
} finally {
    # Bounded exact four generated log filenames, no binary or recursive collection.
    foreach ($name in @('compile.stdout.log','compile.stderr.log','fixture.stdout.log','fixture.stderr.log')) {
        $log = Join-Path $work $name
        if (Test-Path -LiteralPath $log -PathType Leaf) {
            Assert-PlainPath $log
            $f = Get-Item -LiteralPath $log
            if ($f.Length -le 65536) { Copy-Item -LiteralPath $log -Destination (Join-Path $evidence $name) }
            else { Set-Content -LiteralPath (Join-Path $evidence ($name + '.omitted.txt')) -Value 'Oversized diagnostic log omitted; see job log.' }
        }
    }
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value 'P1_QUALIFICATION_FINISHED'
    # Disposable runner owns cleanup; do not recursively delete computed paths.
    Write-Output 'Disposable runner cleanup deferred to runner.'
}
