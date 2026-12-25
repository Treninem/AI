# Source-only proposal. Future execution requires exact reviewed scope and disposable hosted runner.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
if (!$IsWindows -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-knowledge-native-generation-probe-r4' -or $env:TQ_KNOWLEDGE_NATIVE_DIAGNOSTIC_APPROVED -cne '1') { throw 'Independent native fixture scope refused.' }
$os=Get-CimInstance Win32_OperatingSystem
if ([string]$os.BuildNumber -cne '20348' -or [string]$os.Caption -notmatch 'Windows Server 2022') {throw 'Expected Windows Server 2022 build20348.'}
# Fixed hosted tool-cache shape only; PATH shims/aliases are not candidates.
$toolCacheRaw=[string]$env:RUNNER_TOOL_CACHE
if ([string]::IsNullOrWhiteSpace($toolCacheRaw) -or ![IO.Path]::IsPathFullyQualified($toolCacheRaw)) {throw 'Hosted tool cache path unavailable.'}
$toolCache=[IO.Path]::GetFullPath($toolCacheRaw).TrimEnd([char]92)
if ($toolCache -notmatch '^[A-Za-z]:\\hostedtoolcache\\windows$') {throw 'Unexpected hosted Windows tool cache root.'}
$cacheItem=Get-Item -LiteralPath $toolCache -ErrorAction Stop
if (!($cacheItem -is [IO.DirectoryInfo])) {throw 'Hosted tool cache not directory.'}
$ancestor=$cacheItem
while ($null -ne $ancestor) {
    if (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Tool cache reparse ancestry.'}
    $ancestor=$ancestor.Parent
}
$applications=@(Get-Command python.exe -CommandType Application -All -ErrorAction Stop)
if ($applications.Count -lt 1 -or $applications.Count -gt 16) {throw 'Unexpected bounded Python application count.'}
$resolved=@($applications | ForEach-Object {
    $source=[string]$_.Source
    if ([string]::IsNullOrWhiteSpace($source) -or ![IO.Path]::IsPathFullyQualified($source)) {throw 'Python application path refused.'}
    [IO.Path]::GetFullPath($source)
} | Sort-Object -Unique)
$pattern='^'+[regex]::Escape($toolCache)+'\\Python\\(3)\.((?:11|12|13|14))\.([0-9]+)\\x64\\python\.exe$'
$pythonCandidates=@()
foreach ($candidate in $resolved) {
    $match=[regex]::Match($candidate,$pattern,[System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($match.Success) {
        $pythonCandidates+=@([pscustomobject]@{Path=[string]$candidate;Minor=[int]$match.Groups[2].Value;Version=($match.Groups[1].Value+'.'+$match.Groups[2].Value+'.'+$match.Groups[3].Value)})
    }
}
$chosen=$null
foreach ($minor in @(12,13,11,14)) {
    $pool=@($pythonCandidates | Where-Object {$_.Minor -eq $minor})
    if ($pool.Count -gt 1) {throw 'Ambiguous preinstalled Python minor; no arbitrary first path.'}
    if ($pool.Count -eq 1) {$chosen=$pool[0];break}
}
if ($null -eq $chosen) {throw 'No supported preinstalled hosted x64 Python path; no install/download.'}
$python=[string]$chosen.Path
$pythonItem=Get-Item -LiteralPath $python -ErrorAction Stop
if (!($pythonItem -is [IO.FileInfo]) -or $pythonItem.Name -cne 'python.exe' -or ($pythonItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Python executable not regular.'}
$ancestor=$pythonItem.Directory
while ($null -ne $ancestor) {
    if (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw 'Python reparse ancestor.'}
    $ancestor=$ancestor.Parent
}
# Read PE headers before execution; reject shims/non-x64 executable shape.
$stream=[IO.File]::Open($python,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
try {
    $reader=[IO.BinaryReader]::new($stream)
    try {
        if ($stream.Length -lt 256 -or $reader.ReadUInt16() -ne 0x5A4D) {throw 'Python MZ header refused.'}
        $stream.Position=0x3C
        $pe=[long]$reader.ReadUInt32()
        if ($pe -lt 64 -or $pe -gt [Math]::Min([long]1048576,[long]($stream.Length-26))) {throw 'Python PE offset refused.'}
        $stream.Position=$pe
        if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) {throw 'Python PE machine is not x64.'}
        $stream.Position=$pe+24
        if ($reader.ReadUInt16() -ne 0x20B) {throw 'Python PE32+ optional header refused.'}
    } finally {$reader.Dispose()}
} finally {$stream.Dispose()}
Write-Output "WINDOWS_NATIVE_FIXTURE_OS $($os.Caption) $($os.Version)"
$runtimeRows=@(& $python -B -E -S -c "import json,sys,struct; print(json.dumps({'exe':sys.executable,'version':'.'.join(map(str,sys.version_info[:3])),'platform':sys.platform,'bits':struct.calcsize('P')*8,'build':sys.getwindowsversion().build},separators=(',',':')))")
$runtimeExit=$LASTEXITCODE
if ($runtimeExit -ne 0 -or $runtimeRows.Count -ne 1 -or $runtimeRows[0] -isnot [string] -or [string]::IsNullOrWhiteSpace($runtimeRows[0])) {throw 'Python single-line ABI preflight failed.'}
$runtime=$runtimeRows[0].Trim() | ConvertFrom-Json
if ([string]$runtime.platform -cne 'win32' -or [int]$runtime.bits -ne 64 -or [int]$runtime.build -ne 20348 -or [string]$runtime.version -cne [string]$chosen.Version -or [IO.Path]::GetFullPath([string]$runtime.exe) -ine $python) {throw 'Python runtime identity/ABI mismatch.'}
$pythonSha=(Get-FileHash -LiteralPath $python -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Output "KN_PYTHON_SCALAR_PASS path=$python version=$($runtime.version) sha256=$pythonSha candidates=$($resolved.Count)"
& $python -B -E -S (Join-Path $PSScriptRoot 'qualify.py') --preflight
if ($LASTEXITCODE -ne 0) {throw 'Source/wire preflight refused.'}
& $python -B -E -S (Join-Path $PSScriptRoot 'qualify.py') --native
if ($LASTEXITCODE -ne 0) {throw 'Native fixture failed or blocked; no product qualification.'}
Write-Output 'NATIVE_PROCESS_VISIBILITY_CASES_COMPLETED_NOT_PRODUCT_OR_POWER_LOSS_QUALIFICATION'
# Owned fixture files remain in disposable runner temp; no upload/cache/cleanup.
