[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'Dedicated disposable native Windows Actions runner only.' }
$expected = @('owned_core_http_contract_smoke.cpp','owned_core_http_windows_smoke.cpp')
foreach ($file in $expected) { if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $file) -PathType Leaf)) { throw "missing exact fixture $file" } }
$vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) { throw 'Official VS toolchain selector missing' }
$vs = (& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
if ([string]::IsNullOrWhiteSpace($vs)) { throw 'MSVC x86-64 unavailable' }
$vsCommand = Join-Path $vs 'Common7/Tools/VsDevCmd.bat'
if (-not (Test-Path -LiteralPath $vsCommand -PathType Leaf)) { throw 'VS developer environment missing' }
$work = Join-Path $env:RUNNER_TEMP ('trenvoq-owned-http-proof-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    $bat = Join-Path $work 'compile.cmd'
    $commands = @(
        '@echo off',
        ('call "' + $vsCommand + '" -no_logo -arch=x64'),
        'if errorlevel 1 exit /b 2',
        ('cd /d "' + $work + '"'),
        ('cl /nologo /std:c++17 /EHsc /W4 /WX /utf-8 "' + (Join-Path $PSScriptRoot $expected[0]) + '" /Fe:httpcontract.exe'),
        'if errorlevel 1 exit /b 3',
        'httpcontract.exe',
        'if errorlevel 1 exit /b 4',
        ('cl /nologo /std:c++17 /EHsc /W4 /WX /utf-8 "' + (Join-Path $PSScriptRoot $expected[1]) + '" /Fe:httpworker.exe /link iphlpapi.lib ws2_32.lib'),
        'if errorlevel 1 exit /b 5',
        'httpworker.exe',
        'if errorlevel 1 exit /b 6',
        'exit /b 0'
    )
    [IO.File]::WriteAllLines($bat,$commands,[Text.Encoding]::ASCII)
    & $env:ComSpec /d /c $bat
    if ($LASTEXITCODE -ne 0) { throw "Windows owned HTTP fixture failed ($LASTEXITCODE)" }
    Write-Output 'TRENVOQ_WINDOWS_OWNED_HTTP_FIXTURE_PASS'
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
