[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ARCH -cne 'X64' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or -not $env:RUNNER_TEMP -or $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-v2-p3e-real-link-20261225' -or $env:GITHUB_EVENT_NAME -cne 'push') { throw 'Unexpected real fixture runner/ref' }
$event = Get-Content -LiteralPath $env:GITHUB_EVENT_PATH -Raw | ConvertFrom-Json
if ($event.repository.private -ne $false -or ($null -ne $event.repository.visibility -and $event.repository.visibility -cne 'public')) { throw 'Public standard hosted runner only' }
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$expected = [ordered]@{
    'diagnostics/trenvoq-worker-retirement-windows-dev/loopback_endpoint_windows.hpp' = 'ca9c2ce04a7230a9e512e9c25b50bb9b41d70d614548d23d42abb84821b1630f'
    'diagnostics/trenvoq-worker-retirement-windows-dev/owned_core_worker_commandline.h' = 'dbb054cf6190a816c8f2626345cf16b2913f85a2d90cb19e6bba73e1389bf602'
    'diagnostics/trenvoq-worker-retirement-windows-dev/owned_core_worker_windows_p1.h' = '4a9fecfdd201d68d9f3908019ff99286b72247051f2f35d3e87014585cd46fad'
    'diagnostics/trenvoq-worker-retirement-windows-dev/retirement_policy.hpp' = '8c61fe50e931bfa5aa20875910cc71ded3d24844beca50cc2c80936a6a3818d6'
    'diagnostics/trenvoq-p2b-native-dev/journal_policy.hpp' = 'c108864832241fbd886d70970970dffb3b17136a881c1c0ae295d241b9c75dea'
    'diagnostics/trenvoq-p2b-native-dev/windows_epoch_fixture.cpp' = 'dd5726b7b150ef63deb27fad98617876c303b724c4da7b1f28e9ba654fd95070'
    'diagnostics/trenvoq-p3b-native-dev/tuple_policy.hpp' = '526cf3fcf518a09057c6639643dc6d2b74e7be3f7fa9fc5d0be2fca823bbc1d1'
    'diagnostics/trenvoq-p3b-native-dev/connected_peer_windows.hpp' = '00029ff50bacef15965354647d770206aaa8ce43100ef4958aeaf412ceaaaf44'
    'diagnostics/trenvoq-p3c-real-dev/http_stream.hpp' = 'fd61cd71e801d00fcd7ce6e7c40dfaaff02a237554027311f4ed9758e4150160'
    'diagnostics/trenvoq-p3c-real-dev/json_sse.hpp' = '29e8e8bb871e37c745ce46432268bf2c07476b3251325a9653cdc80d55a98931'
    'diagnostics/trenvoq-p3c-real-dev/http_stream_test.cpp' = 'a2a097d3653e69ee344d88c7edb7200041235e65c9ceff9e56cdab02c02fc613'
    'diagnostics/trenvoq-p3c-real-dev/asset_manifest.hpp' = '86410d84a2d36c87262f06b4562e8e4a7e3fe720f48a3bfa5fcecbd394cb24c6'
    'diagnostics/trenvoq-p3c-real-dev/windows_real_fixture.cpp' = '130bcf1d7d2e89df74f99b709be695c6c9a8245fa1d0c1b9c965dfa92b3f22a0'
    'diagnostics/trenvoq-p3c-real-dev/prepare_assets.py' = 'e1300028c8ad1036c09f5fd67873eb6ba827428626c3cfc902134c77d72ba878'
    'diagnostics/trenvoq-p3c-real-run-dev/bounded_process.cs' = 'c8a74a2ab793b46861cca5f8eef68eb41d94b6e0159c6a75c02279364f6fdf1c'
    'diagnostics/trenvoq-p3c-real-run-dev/asset-pins.json' = 'e5decec74247febdf4d51b31222498905e2a396d1276c1ded4acdd763fc9252d'
    'diagnostics/trenvoq-p3c-real-run-dev/probe_engine_archive.py' = '39df84061d815fdb156ba70a27d84e6c44e696bd49df63891a31cc5279916798'
    'diagnostics/trenvoq-p3c-real-run-dev/windows_real_fixture_trace.cpp' = '22555ce0a7e851b988e9f31b94aac776849fc8aa34817c395a973d964ae91640'
    'diagnostics/trenvoq-p3e-compile-dev/app_ticket_wire.hpp' = '9b50bd6f433ff7bcf814467c0bcb9050ebd98b3a76312d1c6c013a2d761c944e'
    'diagnostics/trenvoq-p3e-compile-dev/http_stream_app.hpp' = 'b46492c82bbaa7e691f64d60662ec4dced2b24288b5af1550c5434a25b629ffc'
    'diagnostics/trenvoq-p3e-compile-dev/json_sse_app.hpp' = 'a3c787bafa9f40f5f0102e1d5a69545e84312e287dd79b6e71732fa0f92aec48'
    'diagnostics/trenvoq-p3e-compile-dev/app_bridge.hpp' = '52869ac90a3270286be4f57c0af9684a7fe6250f7ba2d0bd09ebcf75bdb5145d'
    'diagnostics/trenvoq-p3e-compile-dev/full_ticket_journal.hpp' = '5946c38d54d10c07a1ff39d6bfe24af581c90b59933419bbdbc59da21d1dde92'
    'diagnostics/trenvoq-p3e-compile-dev/reconcile.hpp' = 'c9fa27670478d8e23b7f0261583e01d70e7b9c2b5fb89e6e7012e96e0fcb395b'
    'diagnostics/trenvoq-p3e-compile-dev/full_journal_windows.hpp' = '121792df8508617f8d4149014259c2158a0f46c387698bd80615e9fe1391177c'
    'diagnostics/trenvoq-p3e-compile-dev/windows_app_bridge_source_only.cpp' = 'd0d8f2e3ce94a14c803426c84ee7bcd5eab2296209db4efa3e38a4d9bc1e467f'
    'diagnostics/trenvoq-p3e-compile-dev/r2_reference_include.hpp' = '4d790c432057f1ebf8bad74120a55b3ef5bb7b72f958b1bd0288d92ddd740245'
    'diagnostics/trenvoq-p3e-compile-dev/response_policy.cpp' = '93ecdd32cad686ea30b9ac8462ec712cc05046a8a158b2f3a4451a81fbce97ee'
    'diagnostics/trenvoq-p3e-compile-dev/p3e_default_http_stream_test.cpp' = 'fd5b4d31b64e02f974fa286c485ff33180322d8da6102aee01e2eb1829aaec57'
    'diagnostics/trenvoq-p3e-compile-dev/compile-fixture.json' = '32e5219589003b85683bf6c15367951a50e14d015eb23c8164639853120a5dcc'
    'diagnostics/trenvoq-p3e-real-link-dev/captured_app_wires.hpp' = '4e461982fcdeea1ad0a7497d8cc95d1967d46844568d479bf89bf100669e094a'
    'diagnostics/trenvoq-p3e-real-link-dev/windows_p3e_real_link_fixture.cpp' = '8c30984a182fd1dcd04069702b7f7141ec9febe93600fa5edf498250e585efe4'
}
function Assert-PlainPath([string]$Path) {
    $p = Get-Item -LiteralPath $Path -Force
    if (($p.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Reparse path refused' }
    if (-not $p.PSIsContainer) { $p = $p.Directory }
    while ($null -ne $p) {
        if (($p.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Reparse ancestry refused' }
        $p = $p.Parent
    }
}
$expectedManifest = @($expected.Keys | ForEach-Object { $expected[$_] + '  ' + $_ })
$actualManifest = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot 'PAYLOAD.sha256'))
if ($actualManifest.Count -ne $expectedManifest.Count -or (($actualManifest -join [char]10) -cne ($expectedManifest -join [char]10))) { throw 'Exact payload manifest mismatch' }
foreach ($rel in $expected.Keys) {
    $path = Join-Path $root $rel
    Assert-PlainPath $path
    $f = Get-Item -LiteralPath $path -Force
    if ($f.PSIsContainer -or $f.Length -le 0 -or $f.Length -gt 32768 -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected[$rel]) { throw "Exact source mismatch: $rel" }
}
$evidence = Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) 'trenvoq-p3e-real-evidence'
if (-not (Test-Path -LiteralPath $evidence -PathType Container)) { throw 'Evidence folder missing' }
Assert-PlainPath $evidence
function Status([string]$Text) {
    if ($Text.Length -gt 512 -or $Text -match '[^ -~]') { throw 'Unsafe status line' }
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value $Text
    Write-Output $Text
}
$temp = [IO.Path]::GetFullPath($env:RUNNER_TEMP)
Assert-PlainPath $temp
$work = Join-Path $temp ('trenvoq-p3e-real-proof-' + [Guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $work) { throw 'Scratch collision' }
New-Item -ItemType Directory -Path $work | Out-Null
foreach ($d in @('inputs','p3real-assets','private-home','private-temp','private-appdata')) {
    New-Item -ItemType Directory -Path (Join-Path $work $d) | Out-Null
}
New-Item -ItemType Directory -Path (Join-Path $work 'p3real-assets/models') | Out-Null
Assert-PlainPath $work
$sourceNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($rel in $expected.Keys) {
    $leaf = [IO.Path]::GetFileName($rel)
    if (-not $sourceNames.Add($leaf)) { throw 'Duplicate source leaf' }
    $dest = Join-Path $work $leaf
    Copy-Item -LiteralPath (Join-Path $root $rel) -Destination $dest
    Assert-PlainPath $dest
    if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected[$rel]) { throw 'Scratch source hash mismatch' }
}
$fixtureRaw=[IO.File]::ReadAllBytes((Join-Path $work 'compile-fixture.json'))
if($fixtureRaw.Length -lt 2 -or $fixtureRaw[-1] -ne 10){throw 'Fixture LF invalid'}
[IO.File]::WriteAllBytes((Join-Path $work 'fixture-exact.json'),[byte[]]$fixtureRaw[0..($fixtureRaw.Length-2)])
Add-Type -Path (Join-Path $work 'bounded_process.cs')
$pins = Get-Content -LiteralPath (Join-Path $work 'asset-pins.json') -Raw | ConvertFrom-Json
if ($pins.engine.name -cne 'engine.zip' -or $pins.models.Count -ne 2 -or $pins.licenses.Count -ne 2 -or $pins.models[0].name -cne 'qwen3.gguf' -or $pins.models[1].name -cne 'hy-mt2.gguf' -or $pins.licenses[0].name -cne 'Qwen3-LICENSE.txt' -or $pins.licenses[1].name -cne 'Hy-MT2-LICENSE.txt') { throw 'Exact asset inventory mismatch' }
$drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($work))
function Require-Resources([int64]$MinDisk,[string]$Stage) {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    if ($null -eq $os.TotalVisibleMemorySize -or $null -eq $os.FreePhysicalMemory) { throw 'Runner memory unknown' }
    $total = [uint64]$os.TotalVisibleMemorySize * 1024
    $free = [uint64]$os.FreePhysicalMemory * 1024
    $disk = [int64]$drive.AvailableFreeSpace
    if ($total -lt 8GB -or $free -lt 4GB -or $disk -lt $MinDisk) { throw "Resource gate failed: $Stage" }
    Status "P3C_RESOURCES stage=$Stage physical=$total available=$free disk=$disk required_disk=$MinDisk"
}
function Minimal-Env([bool]$FixtureGate=$false) {
    $e = [System.Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($k in @('SystemRoot','WINDIR','SystemDrive','COMSPEC','ProgramFiles','ProgramFiles(x86)','ProgramW6432','ProgramData','PROCESSOR_ARCHITECTURE','NUMBER_OF_PROCESSORS')) {
        $v = [Environment]::GetEnvironmentVariable($k)
        if (-not [string]::IsNullOrWhiteSpace($v)) { $e[$k] = $v }
    }
    $e['PATH'] = (Join-Path $env:SystemRoot 'System32') + ';' + $env:SystemRoot
    $e['TEMP'] = Join-Path $work 'private-temp'
    $e['TMP'] = $e['TEMP']
    $e['HOME'] = Join-Path $work 'private-home'
    $e['USERPROFILE'] = $e['HOME']
    $e['APPDATA'] = Join-Path $work 'private-appdata'
    $e['LOCALAPPDATA'] = $e['APPDATA']
    $e['PYTHONDONTWRITEBYTECODE'] = '1'
    $e['PYTHONNOUSERSITE'] = '1'
    if ($FixtureGate) {
        $e['GITHUB_ACTIONS'] = 'true'
        $e['RUNNER_ARCH'] = 'X64'
        $e['RUNNER_TEMP'] = $temp
        $e['P3C_APPROVED_REAL_FIXTURE'] = '1'
    }
    return ,$e
}
$envMin = Minimal-Env
$envPrep = Minimal-Env $true
function Run-Exact([string]$Exe,[string[]]$Arguments,[int]$Timeout,[int]$Cap,
                   [System.Collections.Generic.Dictionary[string,string]]$Environment,
                   [string]$Working=$work,[string]$Monitor='',[int64]$MaxBytes=0,[int64]$Reserve=0) {
    Assert-PlainPath $Exe
    return [P3BoundedProcess]::Run($Exe,$Arguments,$Environment,$Working,$Timeout,$Cap,$Monitor,$MaxBytes,$Reserve)
}
function Verify-Pin([string]$Path,$Pin) {
    Assert-PlainPath $Path
    $f = Get-Item -LiteralPath $Path -Force
    if ($f.PSIsContainer -or $f.Length -ne [int64]$Pin.bytes -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() -cne [string]$Pin.sha256) { throw "Asset mismatch: $($Pin.name)" }
}
$curl = Join-Path $env:SystemRoot 'System32/curl.exe'
Assert-PlainPath $curl
$py = (Get-Command python.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
Assert-PlainPath $py
function Download-Pin($Pin,[string]$Folder,[int]$Seconds,[int64]$Reserve) {
    if ($Pin.name -cnotmatch '^[A-Za-z0-9._-]{1,128}$' -or $Pin.sha256 -cnotmatch '^[0-9a-f]{64}$' -or [int64]$Pin.bytes -le 0) { throw 'Invalid pinned asset' }
    $url = [Uri]$Pin.url
    if ($url.Scheme -cne 'https' -or $url.Host -cnotin @('github.com','huggingface.co') -or $url.UserInfo -or $url.Fragment) { throw 'Invalid official URL' }
    $dest = Join-Path $Folder $Pin.name
    $part = $dest + '.partial'
    if ((Test-Path -LiteralPath $dest) -or (Test-Path -LiteralPath $part)) { throw 'Fresh transfer path required' }
    Assert-PlainPath $Folder
    $args = @('--disable','--location','--max-redirs','5','--proto','=https','--proto-redir','=https','--fail','--silent','--retry','0','--connect-timeout','30','--max-time',[string]$Seconds,'--max-filesize',[string]$Pin.bytes,'--output',$part,[string]$Pin.url)
    $r = Run-Exact $curl $args (($Seconds+10)*1000) 4096 $envMin $work $part ([int64]$Pin.bytes) $Reserve
    if ($r.ExitCode -ne 0) { throw "Pinned transfer failed: $($Pin.name) exit=$($r.ExitCode)" }
    Verify-Pin $part $Pin
    Move-Item -LiteralPath $part -Destination $dest
    Verify-Pin $dest $Pin
    Status "P3C_ASSET_VERIFIED name=$($Pin.name) bytes=$($Pin.bytes) sha256=$($Pin.sha256)"
}
function Assert-BatchSafe([string]$Path) {
    if ($Path -match '[^ -~]|[%!&|^<>"]') { throw 'Non-ASCII or shell metacharacter in trusted batch path' }
}
function Save-Bounded([string]$Name,[string]$Value) {
    $path = Join-Path $evidence $Name
    if ([Text.Encoding]::UTF8.GetByteCount($Value) -gt 65536) { throw 'Evidence cap' }
    [IO.File]::WriteAllText($path,$Value,[Text.UTF8Encoding]::new($false))
}
function Save-CompileEvidence([string]$Name,[string]$Value) {
    $safe = [System.Collections.Generic.List[string]]::new()
    $bytes = [Text.Encoding]::UTF8.GetBytes($Value)
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $safe.Add("raw_bytes=$($bytes.Length) sha256=$hash")
    foreach ($line in @($Value -split '\r?\n')) {
        if ($line -ceq 'P3C_PORTABLE_HTTP_PASS split_vectors=256 bad_http=13 bad_sse=14 json_controls=2 redirect_control=1 no_windows=true' -or $line -ceq 'P3E_ACTUAL_CAPTURE_RESPONSE_PASS exact_payload=true original_unbounded_refused=true split_cases=3319 completion_budgets=128,256,2048 many_event_fragment_cases=12 body_over_1MiB=true 4MiB_overflow_refused=true cancel_cases=6 negative=11 actual_model=false') { $safe.Add($line) }
        elseif ($line -match '^(?:.*[\\/])?([A-Za-z0-9._-]{1,128})\(([0-9]{1,8})(?:,[0-9]{1,8})?\)\s*:\s*(fatal error|error|warning)\s+([A-Za-z]+[0-9]+)\s*:') {
            # Source location and diagnostic code only, never source excerpts
            # or compiler-expanded request/body/key text.
            $safe.Add("compiler_file=$($Matches[1]) line=$($Matches[2]) type=$($Matches[3]) code=$($Matches[4])")
        } elseif ($line -match '(?i)\b(?:fatal error|error|warning)\s+(LNK[0-9]+|D[0-9]+)\s*:') {
            $safe.Add("compiler_code=$($Matches[1])")
        } elseif ($line -match '(?i)Microsoft.*Compiler Version ([0-9.]+)') {
            $safe.Add("compiler_version=$($Matches[1])")
        }
    }
    Save-Bounded $Name ($safe -join [char]10)
    foreach($line in $safe){
        if($line.Length -gt 512 -or $line -match '[^ -~]'){throw 'Unsafe compiler evidence'}
        Write-Host $line
    }
}
function Compile-Fixture([bool]$EnableReal) {
    $vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vs = Run-Exact $vswhere @('-latest','-products','*','-requires','Microsoft.VisualStudio.Component.VC.Tools.x86.x64','-property','installationPath') 15000 8192 $envMin
    $paths = @($vs.Stdout -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($vs.ExitCode -ne 0 -or $paths.Count -ne 1) { throw 'MSVC locator mismatch' }
    $vsCommand = Join-Path $paths[0].Trim() 'Common7/Tools/VsDevCmd.bat'
    Assert-PlainPath $vsCommand
    Assert-BatchSafe $work
    Assert-BatchSafe $vsCommand
    $mode = if ($EnableReal) { 'true' } else { 'false' }
    $switch = if ($EnableReal) { ' /DTRENVOQ_P3C_REAL_ASSETS=1' } else { '' }
    $exeName = if ($EnableReal) { 'windows_p3e_real_link.exe' } else { 'windows_p3e_real_link_disabled.exe' }
    $batch = Join-Path $work ('compile-' + $mode + '.cmd')
    $commands = @(
        '@echo off',
        ('call "' + $vsCommand + '" -no_logo -arch=x64 -host_arch=x64'),
        'if errorlevel 1 exit /b 2',
        'if /I not "%VSCMD_ARG_TGT_ARCH%"=="x64" exit /b 3',
        'if /I not "%VSCMD_ARG_HOST_ARCH%"=="x64" exit /b 4',
        'if not defined VCToolsInstallDir exit /b 5',
        'if not exist "%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" exit /b 6',
        ('cd /d "' + $work + '"'),
        ('"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /Bv /std:c++17 /EHsc /permissive- /W4 /WX /utf-8 /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00' + $switch + ' windows_p3e_real_link_fixture.cpp /Fe:' + $exeName + ' /link /INCREMENTAL:NO Ws2_32.lib Iphlpapi.lib Bcrypt.lib Psapi.lib'),
        'if errorlevel 1 exit /b 7',
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /std:c++17 /EHsc /permissive- /W4 /WX /utf-8 http_stream_test.cpp /Fe:http_stream_test.exe /link /INCREMENTAL:NO',
        'if errorlevel 1 exit /b 8',
        'http_stream_test.exe',
        'if errorlevel 1 exit /b 9',
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /std:c++17 /EHsc /permissive- /W4 /WX /utf-8 p3e_default_http_stream_test.cpp /Fe:p3e-default-parser.exe /link /INCREMENTAL:NO',
        'if errorlevel 1 exit /b 10',
        'p3e-default-parser.exe',
        'if errorlevel 1 exit /b 11',
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /std:c++17 /EHsc /permissive- /W4 /WX /utf-8 response_policy.cpp /Fe:p3e-response-policy.exe /link /INCREMENTAL:NO',
        'if errorlevel 1 exit /b 12',
        'p3e-response-policy.exe fixture-exact.json',
        'if errorlevel 1 exit /b 13',
        'exit /b 0'
    )
    [IO.File]::WriteAllLines($batch,$commands,[Text.Encoding]::ASCII)
    $compile = Run-Exact $env:ComSpec @('/d','/c',[IO.Path]::GetFileName($batch)) 120000 32768 $envMin
    Save-CompileEvidence ('compile-' + $mode + '.stdout.log') $compile.Stdout
    Save-CompileEvidence ('compile-' + $mode + '.stderr.log') $compile.Stderr
    $policy = @($compile.Stdout -split '\r?\n' | Where-Object { $_ -ceq 'P3C_PORTABLE_HTTP_PASS split_vectors=256 bad_http=13 bad_sse=14 json_controls=2 redirect_control=1 no_windows=true' })
    $responsePolicy=@($compile.Stdout -split '\r?\n' | Where-Object { $_ -ceq 'P3E_ACTUAL_CAPTURE_RESPONSE_PASS exact_payload=true original_unbounded_refused=true split_cases=3319 completion_budgets=128,256,2048 many_event_fragment_cases=12 body_over_1MiB=true 4MiB_overflow_refused=true cancel_cases=6 negative=11 actual_model=false' })
    if ($compile.ExitCode -ne 0 -or $policy.Count -ne 2 -or $responsePolicy.Count -ne 1) { throw 'Strict P3e link compile/policy failed' }
    $exe = Join-Path $work $exeName
    Assert-PlainPath $exe
    $exeHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    Status "P3E_LINK_COMPILE_PASS enabled=$mode sha256=$exeHash parser_default=2 response_policy=1" | Write-Host
    return $exe
}
try {
    Require-Resources 4GB 'before_download'
    $disabledExe = Compile-Fixture $false
    $disabled = Run-Exact $disabledExe @('--approved-p3e-real-fixture') 10000 4096 $envMin
    if ($disabled.ExitCode -ne 0 -or $disabled.Stdout.Trim() -cne 'P3E_REAL_LINK_DISABLED default_off=true model=false wire_pins=4' -or $disabled.Stderr.Length -ne 0) { throw 'P3e link disabled wire-pin gate failed before any transfer' }
    Status 'P3E_LINK_DISABLED_GATE_PASS no_model=true no_transfer_yet=true exact_wire_pins=4'
    $curlVersion = Run-Exact $curl @('--disable','--version') 10000 4096 $envMin
    if ($curlVersion.ExitCode -ne 0 -or $curlVersion.Stdout -notmatch '^curl ([0-9]+\.[0-9]+\.[0-9]+)') { throw 'Official curl version unavailable' }
    if ([version]$Matches[1] -lt [version]'8.4.0') { throw 'Curl lacks strict streaming max-filesize behavior' }
    $inputs = Join-Path $work 'inputs'
    Download-Pin $pins.engine $inputs 120 1GB
    foreach ($lic in $pins.licenses) { Download-Pin $lic $inputs 60 1GB }
    $probe = Run-Exact $py @('-I','-B',(Join-Path $work 'probe_engine_archive.py'),$work) 60000 4096 $envPrep
    if ($probe.ExitCode -ne 0 -or $probe.Stdout.Trim() -cnotmatch '^P3C_ENGINE_PROBE_ARCHIVE_PASS files=[0-9]{1,3} exact_archive=true$' -or $probe.Stderr.Length -ne 0) { throw 'Early engine extraction probe failed' }
    Status ($probe.Stdout.Trim())
    $engineProbe = Join-Path $work 'engine-probe'
    $engineVersion = Run-Exact (Join-Path $engineProbe 'llama-server.exe') @('--version') 15000 8192 $envMin $engineProbe
    $versionText = $engineVersion.Stdout + $engineVersion.Stderr
    if ($engineVersion.ExitCode -ne 0 -or $versionText -notmatch '(?i)build\s+13368' -or $versionText -notmatch '(?i)7b923e60a') { throw 'Exact Windows engine version probe failed before models' }
    Status 'P3C_WINDOWS_ENGINE_VERSION_PASS build=13368 commit=7b923e60a'
    $modelDir = Join-Path $work 'p3real-assets/models'
    $remaining = [int64]$pins.models[0].bytes + [int64]$pins.models[1].bytes
    $reserve = 1GB + 256MB
    Require-Resources ($remaining + $reserve) 'after_engine_extract_before_models'
    foreach ($model in $pins.models) {
        Require-Resources ($remaining + $reserve) ('before_' + $model.name)
        Download-Pin $model $modelDir 600 $reserve
        $remaining -= [int64]$model.bytes
    }
    $prep = Run-Exact $py @('-I','-B',(Join-Path $work 'prepare_assets.py'),$work) 180000 4096 $envPrep
    if ($prep.ExitCode -ne 0 -or $prep.Stdout.Trim() -cnotmatch '^P3C_ASSETS_PREPARED exact_archive=true exact_models=2 manifest_sha256=([0-9a-f]{64}) engine_files=([0-9]{1,3}) no_download=true$' -or $prep.Stderr.Length -ne 0) { throw 'Exact inherited asset preparation failed' }
    $reportedManifestHash = $Matches[1]
    $reportedFileCount = [int]$Matches[2]
    $generated = Join-Path $work 'real_asset_manifest.hpp'
    Assert-PlainPath $generated
    $generatedHash = (Get-FileHash -LiteralPath $generated -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($generatedHash -cne $reportedManifestHash) { throw 'Generated manifest hash mismatch' }
    $inventory = @(Get-Content -LiteralPath (Join-Path $work 'engine-probe-inventory.json') -Raw | ConvertFrom-Json)
    if ($inventory.Count -ne $reportedFileCount -or $inventory.Count -lt 1 -or $inventory.Count -gt 128) { throw 'Engine probe inventory count mismatch' }
    $engine = Join-Path $work 'p3real-assets/engine'
    $files = @(Get-ChildItem -LiteralPath $engine -Force)
    if ($files.Count -ne $inventory.Count -or @(Compare-Object -ReferenceObject @($inventory | ForEach-Object {$_.name}) -DifferenceObject @($files | ForEach-Object {$_.Name}) -CaseSensitive).Count -ne 0) { throw 'Final engine inventory name/count mismatch' }
    $expectedLines = @('#pragma once','#include <array>','#include <cstdint>','namespace p3c_assets {','struct AssetSpec {const wchar_t* name;std::uint64_t size;const char* sha256;};','inline constexpr bool enabled=true;',('inline constexpr std::array<AssetSpec,' + $inventory.Count + '> engine={{'))
    foreach ($entry in $inventory) {
        if ($entry.name -cnotmatch '^[A-Za-z0-9._-]{1,128}$' -or $entry.sha256 -cnotmatch '^[0-9a-f]{64}$' -or [int64]$entry.bytes -le 0) { throw 'Bad engine inventory item' }
        Verify-Pin (Join-Path $engine $entry.name) $entry
        $expectedLines += ('    {L"' + $entry.name + '",' + $entry.bytes + 'ull,"' + $entry.sha256 + '"},')
    }
    $expectedLines += @('}};','} // namespace p3c_assets','')
    if ((Get-Content -LiteralPath $generated -Raw) -cne ($expectedLines -join [char]10)) { throw 'Generated manifest does not equal independent early engine inventory' }
    Status "P3C_REAL_MANIFEST_PASS sha256=$generatedHash files=$reportedFileCount"
    Save-Bounded 'engine-manifest.sha256.txt' $generatedHash
    Require-Resources 1GB 'after_assets_before_compile'
    $realExe = Compile-Fixture $true
    $exe = $realExe
    if ((Get-FileHash -LiteralPath $generated -Algorithm SHA256).Hash.ToLowerInvariant() -cne $generatedHash) { throw 'Manifest changed after compile' }
    Require-Resources 1GB 'before_native_model_fixture'
    $noFlag = Run-Exact $exe @('--not-approved') 10000 4096 $envMin
    if($noFlag.ExitCode -ne 0 -or $noFlag.Stdout.Trim() -cne 'P3E_REAL_LINK_DISABLED no_flag=true model=false' -or $noFlag.Stderr.Length -ne 0){throw 'Enabled binary no-flag gate failed'}
    $noEnv = Run-Exact $exe @('--approved-p3e-real-fixture') 10000 4096 $envMin
    if($noEnv.ExitCode -ne 2 -or $noEnv.Stdout.Length -ne 0 -or $noEnv.Stderr.Length -ne 0){throw 'Enabled binary no-env gate failed'}
    Status 'P3E_LINK_ENABLED_ADMISSION_PASS no_flag_refused=true no_env_refused=true'
    $envReal=Minimal-Env
    $envReal['P3E_APPROVED_REAL_FIXTURE']='1'
    $native = Run-Exact $exe @('--approved-p3e-real-fixture') 900000 16384 $envReal
    $lines=@($native.Stdout -split '\r?\n' | Where-Object { $_ -ne '' })
    $binds=@(
        'P3E_REAL_BIND role=A1 wire_sha256=d1a49ee1fc8ef3d18abdda8098848985edfcb8c9ee740013d1d25a19fc186827 body_sha256=1ce0655ffae403639cf0cea84f79607d511c815d382860d6556246ef6ecb6d8c epoch=2 generation=3 ticket=4',
        'P3E_REAL_BIND role=B wire_sha256=a74452bb915aabd0583c288df21e6f004565d1d1427a88026da5c24dd412fa63 body_sha256=6548e6a5b78bf4b1d7fc91d98dcaef07731dd845833da2f0a5efa19f2a32cc3c epoch=9 generation=10 ticket=11',
        'P3E_REAL_BIND role=A2 wire_sha256=91efb3b57162005005fe9cf543dab96d9378416e1dcf0f54daee15fd9506a261 body_sha256=1ce0655ffae403639cf0cea84f79607d511c815d382860d6556246ef6ecb6d8c epoch=16 generation=17 ticket=18',
        'P3E_REAL_BIND role=cancel wire_sha256=b24daedb4cb29197a7ca7aa1f6cb364deffe19304c02aa40613ad50051cefb68 body_sha256=1ce0655ffae403639cf0cea84f79607d511c815d382860d6556246ef6ecb6d8c epoch=23 generation=24 ticket=25'
    )
    $roles=@('A1','B','A2')
    $receiptPattern='^P3E_REAL_RECEIPT role=(A1|B|A2) sse_sha256=([0-9a-f]{64}) startup_ms=([0-9]{1,10}) bridge_ms=([0-9]{1,10}) retire_commit_ms=([0-9]{1,10}) prompt_tokens=([0-9]{1,5}) completion_tokens=([0-9]{1,3}) visible_bytes=([0-9]{1,7}) root_ws=([0-9]{1,15}) root_private=([0-9]{1,15}) samples=([0-9]{1,9}) minimum_host_available=([0-9]{1,15})$'
    $reopen='P3E_REAL_REOPEN completed=3 full_identity=true replay_denied=3 changed_root_body_denied=true no_launch=true'
    $cancelPattern='^P3E_REAL_CANCEL after_send=true receipt=false exact_owned_retire=true dirty=true cleanup_ms=[0-9]{1,10}$'
    $dirty='P3E_REAL_DIRTY_REOPEN full_identity=true consumed=true fresh_denied=true replay_denied=true no_fifth=true endpoint_clear=true'
    $finalMarker='P3E_REAL_LINK_WINDOWS_PASS actual_model=true app_wire=true owned=true product=false ipc_auth=false quality=false whole_4g=false'
    $valid=0
    for($i=0;$i -lt $lines.Count;$i++){
        $line=$lines[$i];$ok=$false
        if($i -in @(0,2,4)){
            $ok=$line -ceq $binds[[int]($i/2)]
        }elseif($i -in @(1,3,5)){
            if($line -cmatch $receiptPattern){
                $ok=$Matches[1] -ceq $roles[[int](($i-1)/2)] -and [uint64]$Matches[6] -le 4096 -and [uint64]$Matches[7] -ge 1 -and [uint64]$Matches[7] -le 128 -and [uint64]$Matches[8] -ge 1 -and [uint64]$Matches[8] -le 4194304 -and [uint64]$Matches[9] -ge 1 -and [uint64]$Matches[10] -ge 1 -and [uint64]$Matches[11] -ge 1 -and [uint64]$Matches[12] -ge 1
            }
        }elseif($i -eq 6){$ok=$line -ceq $reopen}
        elseif($i -eq 7){$ok=$line -ceq $binds[3]}
        elseif($i -eq 8){$ok=$line -cmatch $cancelPattern}
        elseif($i -eq 9){$ok=$line -ceq $dirty}
        elseif($i -eq 10){$ok=$line -ceq $finalMarker}
        if(-not $ok){break}
        Status $line
        $valid++
    }
    if($native.ExitCode -ne 0 -or $lines.Count -ne 11 -or $valid -ne 11 -or $native.Stderr.Length -ne 0){
        $allowed=@('CNG SHA256 init','actual bounded same-socket chat','actual completed operation cannot replay after restart','app actual retire dual clean receipt','app authenticated one idle slot','app cancellation after send boundary','app cancellation remains dirty','app cancelled receipt denied','app changed body admitted structurally','app complete receipt metrics','app completed replay denied','app dirty restart no fifth','app dirty restart retained','app exact changed body control','app exact clean restart','app exact consumed restart','app exact engine launch','app exact owned cleanup','app exact retirement after receipt','app exact same root health','app exact wire body pins','app explicit finite limits','app fresh control admitted','app fresh pair provisioned','app fresh synthetic control','app full bind before launch','app full identity bound','app host resource gate','app prelaunch clear pair','app reopen initial pair','app returned raw SSE reverified','app same saved message changed root body denied','app scratch root','app scratch root pinned','app synthetic identities distinct','app unauthenticated slots denied','app wire admission','asset exact SHA256','asset exact size','asset hash bytes','asset plain pinned handle','asset read','asset rewind','authenticated one idle slot','available before next model','body digest','body digest nonzero','body digest result','clean diagnostic restart','diagnostic host resource gate','durable clean after three real retirements','durable model generation intent','durable real diagnostic epoch','durable real generation retired','enumerate exact asset directory','ephemeral bind','ephemeral fixture key','ephemeral key file','exact engine leaf present','exact ephemeral key file','exact flat asset directory inventory','exact real R3 retirement','exact real engine launch','fixture directory','fresh authorized diagnostic journal','fresh clear','hold ephemeral key file','no new worker after restart probe','pinned engine inventory identity','plain retained directory','real asset manifest not enabled','root memory evidence','same generation before retirement','self image','unauthenticated slots denied','verified same-root health deadline')
        $traceAllowed=@('chat_connect','chat_content_type','chat_eof','chat_http_framing','chat_http_incomplete','chat_http_truncated','chat_receive','chat_send','chat_sse_finish','chat_sse_identity','chat_sse_incomplete','chat_sse_protocol','chat_sse_usage','chat_status','chat_visible_empty','complete_journal','consume_journal','get_connect_or_peer','get_eof','get_http_framing','get_http_truncated','get_receive','get_send','health_deadline','health_json','health_root_or_listener','health_status','postconsume_identity','postconsume_peer','preconsume_peer','prepare_journal','retire')
        foreach($err in @($native.Stderr -split '\r?\n' | Where-Object { $_ -ne '' })){
            if($err -cmatch '^P3C_TRACE ([a-z_]{1,48})$' -and $Matches[1] -cin $traceAllowed){Status $err}
            elseif($err -cmatch '^P3E_LINK_FAIL (.{1,128})$' -and $Matches[1] -cin $allowed){Status $err}
            elseif($err -cmatch '^P3E_LINK_PHASE role=(A1|B|A2|cancel) full=[0-5] low=[0-9]$' -or $err -ceq 'P3E_LINK_CLEANUP_UNCERTAIN'){Status $err}
        }
        Status "P3E_LINK_FAILURE_REDACTED exit=$($native.ExitCode) valid_lines=$valid"
        throw 'P3e native link failed; no retry or next model permitted'
    }
    Status 'WINDOWS_P3E_REAL_LINK_QUALIFICATION_PASS actual_model=true app_wire=true no_product=true no_quality_claim=true'
} catch {
    Status 'P3E_LINK_QUALIFICATION_FAILED'
    throw
} finally {
    # Never collect the scratch tree. Evidence directory is separate with
    # only fixed sanitized statuses and bounded compiler logs/public digests.
    Status 'P3E_LINK_QUALIFICATION_FINISHED'
}
