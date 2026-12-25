$ErrorActionPreference='Stop'
if ($env:OS -cne 'Windows_NT' -or $env:RUNNER_ARCH -cne 'X64' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-v2-p3e-compile-only-r2-20261225') { throw 'Unexpected runner/ref' }
$work=$PSScriptRoot
Add-Type -Path (Join-Path $work 'bounded_process.cs')
$envMin=[Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($k in @('SystemRoot','windir','ComSpec','ProgramFiles','ProgramFiles(x86)','ProgramW6432','SystemDrive','ProgramData','OS','PROCESSOR_ARCHITECTURE','NUMBER_OF_PROCESSORS','PATHEXT')) {
    $v=[Environment]::GetEnvironmentVariable($k)
    if($v){$envMin[$k]=$v}
}
$tmp=Join-Path $work 'tmp'
New-Item -ItemType Directory -Path $tmp | Out-Null
$envMin['TEMP']=$tmp;$envMin['TMP']=$tmp;$envMin['USERPROFILE']=$tmp;$envMin['HOME']=$tmp;$envMin['APPDATA']=$tmp;$envMin['LOCALAPPDATA']=$tmp
$envMin['PATH']="$env:SystemRoot\System32;$env:SystemRoot"
function Run-Exact([string]$exe,[string[]]$arguments,[int]$ms,[int]$cap) {
    if($null -eq $arguments){$arguments=[string[]]::new(0)}
    return [P3BoundedProcess]::Run($exe,$arguments,$envMin,$work,$ms,$cap,'',0,0)
}
$vswhere=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs=Run-Exact $vswhere @('-latest','-products','*','-requires','Microsoft.VisualStudio.Component.VC.Tools.x86.x64','-property','installationPath') 10000 4096
$paths=@($vs.Stdout -split '\r?\n' | Where-Object { $_ -ne '' })
if($vs.ExitCode -ne 0 -or $paths.Count -ne 1 -or $vs.Stderr.Length -ne 0){throw 'MSVC locator mismatch'}
$vc=Join-Path $paths[0] 'VC/Auxiliary/Build/vcvars64.bat'
foreach($p in @($work,$vc)){if($p -match '[^ -~]|[%!&|^<>"]'){throw 'Invalid batch path'}}
if(-not (Test-Path -LiteralPath $vc -PathType Leaf)){throw 'Missing MSVC setup'}
$fixture=Join-Path $work 'compile-fixture.json'
$raw=[IO.File]::ReadAllBytes($fixture)
if($raw.Length -lt 2 -or $raw[-1] -ne 10){throw 'Fixture LF invalid'}
[IO.File]::WriteAllBytes((Join-Path $work 'fixture-exact.json'),[byte[]]$raw[0..($raw.Length-2)])
$flags='/nologo /std:c++17 /EHsc /permissive- /W4 /WX /utf-8 /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00'
$batch=Join-Path $work 'compile.cmd'
$commands=@(
    '@echo off',
    ('call "'+$vc+'" >nul'),
    'if errorlevel 1 exit /b 2',
    ('cd /d "'+$work+'"'),
    ('"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /Bv '+$flags+' windows_compile_disabled_gate.cpp /Fe:disabled.exe /link /INCREMENTAL:NO Ws2_32.lib Iphlpapi.lib Bcrypt.lib Psapi.lib'),
    'if errorlevel 1 exit /b 3',
    ('"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" '+$flags+' response_policy.cpp /Fe:response.exe /link /INCREMENTAL:NO'),
    'if errorlevel 1 exit /b 4',
    ('"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" '+$flags+' http_stream_test.cpp /Fe:r2-parser.exe /link /INCREMENTAL:NO'),
    'if errorlevel 1 exit /b 5',
    ('"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" '+$flags+' p3e_default_http_stream_test.cpp /Fe:p3e-parser.exe /link /INCREMENTAL:NO'),
    'if errorlevel 1 exit /b 6',
    'exit /b 0'
)
[IO.File]::WriteAllLines($batch,$commands,[Text.Encoding]::ASCII)
$compile=Run-Exact $env:ComSpec @('/d','/c','compile.cmd') 180000 32768
foreach($stream in @($compile.Stdout,$compile.Stderr)){
    foreach($line in @($stream -split '\r?\n')){
        if($line -match '^(?:.*[\\/])?([A-Za-z0-9._-]{1,128})\(([0-9]{1,8})(?:,[0-9]{1,8})?\)\s*:\s*(fatal error|error|warning)\s+([A-Za-z]+[0-9]+)\s*:'){
            Write-Output "compiler_file=$($Matches[1]) line=$($Matches[2]) type=$($Matches[3]) code=$($Matches[4])"
        }elseif($line -match '(?i)\b(?:fatal error|error|warning)\s+(LNK[0-9]+|D[0-9]+)\s*:'){
            Write-Output "compiler_code=$($Matches[1])"
        }elseif($line -match '(?i)Microsoft.*Compiler Version ([0-9.]+)'){
            Write-Output "compiler_version=$($Matches[1])"
        }
    }
}
if($compile.ExitCode -ne 0){throw "Strict MSVC compile failed exit=$($compile.ExitCode)"}
function Require-Test([string]$name,[string[]]$arguments,[string]$expected){
    $exe=Join-Path $work $name
    $r=Run-Exact $exe $arguments 20000 4096
    if($r.ExitCode -ne 0 -or $r.Stderr.Length -ne 0 -or $r.Stdout.Trim() -cne $expected){throw "Portable policy/disabled test failed: $name"}
    Write-Output $expected
    $hash=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Output "P3E_COMPILED name=$name sha256=$hash"
}
Require-Test 'disabled.exe' @('--compile-disabled') 'P3E_WINDOWS_COMPILE_DISABLED_PASS model=false sockets=false native_disk=false full_identity_policy=true'
Require-Test 'response.exe' @('fixture-exact.json') 'P3E_ACTUAL_CAPTURE_RESPONSE_PASS exact_payload=true original_unbounded_refused=true split_cases=3319 completion_budgets=128,256,2048 many_event_fragment_cases=12 body_over_1MiB=true 4MiB_overflow_refused=true cancel_cases=6 negative=11 actual_model=false'
$parser='P3C_PORTABLE_HTTP_PASS split_vectors=256 bad_http=13 bad_sse=14 json_controls=2 redirect_control=1 no_windows=true'
Require-Test -name 'r2-parser.exe' -arguments ([string[]]::new(0)) -expected $parser
Require-Test -name 'p3e-parser.exe' -arguments ([string[]]::new(0)) -expected $parser
Write-Output 'WINDOWS_P3E_COMPILE_ONLY_PASS real_disabled=true no_model=true no_sockets=true no_download=true no_artifact=true'
