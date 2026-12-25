[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ARCH -cne 'X64' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or -not $env:RUNNER_TEMP -or $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-v2-p3c-real-run-r2-20261225' -or $env:GITHUB_EVENT_NAME -cne 'push') { throw 'Unexpected real fixture runner/ref' }
$event = Get-Content -LiteralPath $env:GITHUB_EVENT_PATH -Raw | ConvertFrom-Json
if ($event.repository.private -ne $false -or ($null -ne $event.repository.visibility -and $event.repository.visibility -cne 'public')) { throw 'Public standard hosted runner only' }
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$expected = [ordered]@{
    'diagnostics/trenvoq-p3c-real-run-dev/bounded_process.cs' = 'c8a74a2ab793b46861cca5f8eef68eb41d94b6e0159c6a75c02279364f6fdf1c'
    'diagnostics/trenvoq-p3c-real-run-dev/asset-pins.json' = 'e5decec74247febdf4d51b31222498905e2a396d1276c1ded4acdd763fc9252d'
    'diagnostics/trenvoq-p3c-real-run-dev/probe_engine_archive.py' = '39df84061d815fdb156ba70a27d84e6c44e696bd49df63891a31cc5279916798'
    'diagnostics/trenvoq-p3c-real-run-dev/windows_real_fixture_trace.cpp' = '22555ce0a7e851b988e9f31b94aac776849fc8aa34817c395a973d964ae91640'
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
$evidence = Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) 'trenvoq-p3c-real-evidence'
if (-not (Test-Path -LiteralPath $evidence -PathType Container)) { throw 'Evidence folder missing' }
Assert-PlainPath $evidence
function Status([string]$Text) {
    if ($Text.Length -gt 512 -or $Text -match '[^ -~]') { throw 'Unsafe status line' }
    Add-Content -LiteralPath (Join-Path $evidence 'status.txt') -Value $Text
    Write-Output $Text
}
$temp = [IO.Path]::GetFullPath($env:RUNNER_TEMP)
Assert-PlainPath $temp
$work = Join-Path $temp ('trenvoq-p3c-proof-' + [Guid]::NewGuid().ToString('N'))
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
        if ($line -ceq 'P3C_PORTABLE_HTTP_PASS split_vectors=256 bad_http=13 bad_sse=14 json_controls=2 redirect_control=1 no_windows=true') { $safe.Add($line) }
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
    $exeName = if ($EnableReal) { 'windows_real_fixture.exe' } else { 'windows_real_fixture_disabled.exe' }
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
        ('"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /Bv /std:c++17 /EHsc /permissive- /W4 /WX /DUNICODE /D_UNICODE /D_WIN32_WINNT=0x0A00' + $switch + ' windows_real_fixture_trace.cpp /Fe:' + $exeName + ' /link /INCREMENTAL:NO Ws2_32.lib Iphlpapi.lib Bcrypt.lib Psapi.lib'),
        'if errorlevel 1 exit /b 7',
        '"%VCToolsInstallDir%bin\Hostx64\x64\cl.exe" /nologo /std:c++17 /EHsc /permissive- /W4 /WX http_stream_test.cpp /Fe:http_stream_test.exe /link /INCREMENTAL:NO',
        'if errorlevel 1 exit /b 8',
        'http_stream_test.exe',
        'if errorlevel 1 exit /b 9',
        'exit /b 0'
    )
    [IO.File]::WriteAllLines($batch,$commands,[Text.Encoding]::ASCII)
    $compile = Run-Exact $env:ComSpec @('/d','/c',[IO.Path]::GetFileName($batch)) 120000 32768 $envMin
    Save-CompileEvidence ('compile-' + $mode + '.stdout.log') $compile.Stdout
    Save-CompileEvidence ('compile-' + $mode + '.stderr.log') $compile.Stderr
    $policy = @($compile.Stdout -split '\r?\n' | Where-Object { $_ -ceq 'P3C_PORTABLE_HTTP_PASS split_vectors=256 bad_http=13 bad_sse=14 json_controls=2 redirect_control=1 no_windows=true' })
    if ($compile.ExitCode -ne 0 -or $policy.Count -ne 1) { throw 'Strict trace compile/policy failed' }
    $exe = Join-Path $work $exeName
    Assert-PlainPath $exe
    $exeHash = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
    Status "P3C_TRACE_COMPILE_PASS enabled=$mode sha256=$exeHash" | Write-Host
    return $exe
}
try {
    Require-Resources 4GB 'before_download'
    $disabledExe = Compile-Fixture $false
    $disabled = Run-Exact $disabledExe @('--approved-real-fixture') 10000 4096 $envMin
    if ($disabled.ExitCode -ne 0 -or $disabled.Stdout.Trim() -cne 'P3C_REAL_DISABLED default_off=true model=false' -or $disabled.Stderr.Length -ne 0) { throw 'Trace revision failed disabled gate before any transfer' }
    Status 'P3C_TRACE_DISABLED_GATE_PASS no_model=true no_transfer_yet=true'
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
    $native = Run-Exact $exe @('--approved-real-fixture') 900000 16384 $envMin
    $lines = @($native.Stdout -split '\r?\n' | Where-Object { $_ -ne '' })
    $roles = @('A1','B','A2')
    $pattern = '^P3C_REAL_GENERATION role=(A1|B|A2) startup_ms=([0-9]{1,10}) ttft_ms=([0-9]{1,10}) response_ms=([0-9]{1,10}) retire_ms=([0-9]{1,10}) prompt_tokens=([0-9]{1,5}) completion_tokens=([0-9]{1,3}) visible_bytes=([0-9]{1,7}) sampled_root_ws_bytes=([0-9]{1,15}) sampled_root_private_bytes=([0-9]{1,15}) samples=([0-9]{1,9}) minimum_host_available_bytes=([0-9]{1,15})$'
    $safe = [System.Collections.Generic.List[string]]::new()
    $i = 0
    foreach ($line in $lines) {
        if ($i -lt 3 -and $line -cmatch $pattern -and $Matches[1] -ceq $roles[$i] -and [uint64]$Matches[3] -le [uint64]$Matches[4] -and [uint64]$Matches[7] -ge 1 -and [uint64]$Matches[7] -le 64 -and [uint64]$Matches[8] -ge 1 -and [uint64]$Matches[9] -ge 1 -and [uint64]$Matches[10] -ge 1 -and [uint64]$Matches[11] -ge 1) {
            $safe.Add($line)
            $i++
        } else { break }
    }
    foreach ($line in $safe) { Status $line }
    $finalMarker = 'P3C_REAL_WINDOWS_PASS sequential=true replay_denied=true product=false quality=false whole_4g=false'
    if ($native.ExitCode -ne 0 -or $lines.Count -ne 4 -or $i -ne 3 -or $lines[3] -cne $finalMarker -or $native.Stderr.Length -ne 0) {
        $allowed = @('diagnostic host resource gate','available before next model','asset plain pinned handle','asset exact size','asset exact SHA256','exact flat asset directory inventory','exact real engine launch','verified same-root health deadline','unauthenticated slots denied','authenticated one idle slot','actual bounded same-socket chat','exact real R3 retirement','durable real generation retired','root memory evidence','durable clean after three real retirements','clean diagnostic restart','actual completed operation cannot replay after restart','no new worker after restart probe','real asset manifest not enabled','ephemeral fixture key','ephemeral key file','exact ephemeral key file','same generation before retirement')
        $traceAllowed = @('get_connect_or_peer','get_send','get_receive','get_http_truncated','get_http_framing','get_eof','health_root_or_listener','health_json','health_status','health_deadline','prepare_journal','chat_connect','preconsume_peer','consume_journal','postconsume_identity','postconsume_peer','chat_send','chat_receive','chat_http_truncated','chat_http_framing','chat_status','chat_content_type','chat_sse_identity','chat_sse_usage','chat_sse_finish','chat_sse_protocol','chat_http_incomplete','chat_sse_incomplete','chat_visible_empty','chat_eof','complete_journal','retire')
        foreach ($err in @($native.Stderr -split '\r?\n' | Where-Object { $_ -ne '' })) {
            if ($err -cmatch '^P3C_TRACE ([a-z_]{1,48})$' -and $Matches[1] -cin $traceAllowed) { Status $err }
            elseif ($err -cmatch '^P3C_FAIL (.{1,128})$' -and $Matches[1] -cin $allowed) { Status $err }
        }
        Status "P3C_NATIVE_FAILURE_REDACTED exit=$($native.ExitCode) valid_generations=$i"
        throw 'Real native gate failed; no retry or next model permitted'
    }
    Status $finalMarker
    Status 'WINDOWS_P3C_REAL_QUALIFICATION_PASS actual_model=true diagnostic_only=true no_product=true no_quality_claim=true'
} catch {
    Status 'P3C_REAL_QUALIFICATION_FAILED'
    throw
} finally {
    # Never collect the scratch tree. Evidence directory is separate with
    # only fixed sanitized statuses and bounded compiler logs/public digests.
    Status 'P3C_REAL_QUALIFICATION_FINISHED'
}
