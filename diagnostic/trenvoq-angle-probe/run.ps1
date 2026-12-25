# Source-only independent diagnostic. Requires explicit approval and an existing pinned archive.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$EditorZip)
$ErrorActionPreference='Stop'
if (!$IsWindows -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_ACTIONS -cne 'true' -or $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or $env:GITHUB_REF -cne 'refs/heads/work/trenvoq-v1600-angle-ui-probe-r5' -or $env:TQ_ANGLE_DIAGNOSTIC_APPROVED -cne '1') { throw 'Independent diagnostic guard refused.' }
$os=Get-CimInstance Win32_OperatingSystem
if ($os.BuildNumber -ne '20348' -or $os.Caption -notmatch 'Windows Server 2022') { throw 'Expected Windows Server 2022 build 20348.' }
$expected='c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
if ((Get-FileHash -LiteralPath $EditorZip -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected) { throw 'Official editor archive SHA256 mismatch.' }
$base=Join-Path $env:RUNNER_TEMP ('tq-angle-'+[Guid]::NewGuid().ToString('N'))
$project=Join-Path $base 'project'; $bin=Join-Path $base 'bin'; $proof=Join-Path $base 'frame.json'; $engineLog=Join-Path $base 'godot.log'
$p=$null; $syntax=$null
try {
    New-Item -ItemType Directory -Path $project,$bin | Out-Null
    foreach($f in @('project.godot','main.tscn','probe.gd')) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $project }
    Expand-Archive -LiteralPath $EditorZip -DestinationPath $bin
    $editor=@(Get-ChildItem -LiteralPath $bin -Recurse -File -Filter 'Godot_v4.7.1-stable_win64.exe')
    if ($editor.Count -ne 1) { throw 'Expected one exact official GUI executable.' }
    $editor=$editor[0].FullName
    Write-Output "OS $($os.Caption) $($os.Version), editor $( (Get-FileHash -LiteralPath $editor -Algorithm SHA256).Hash )"
    New-Item -ItemType File -Path (Join-Path (Split-Path $editor -Parent) '._sc_') | Out-Null
    Add-Type -Path (Join-Path $PSScriptRoot 'NativeProbe.cs')
    foreach($v in @($project,$proof,$engineLog)) { if ($v -match '["\r\n]') {throw 'Unsafe path encoding.'} }
    # Exact official 4.7.1 parse gate; this is not graphics evidence.
    $syntaxLog=Join-Path $base 'syntax.log'
    $syntaxArgs='--headless --path "{0}" --check-only --script res://probe.gd --log-file "{1}"' -f $project,$syntaxLog
    $syntax=Start-Process -FilePath $editor -ArgumentList $syntaxArgs -WorkingDirectory $project -PassThru
    if (!$syntax.WaitForExit(15000)) { $syntax.Kill(); throw 'Exact 4.7.1 syntax check timed out.' }
    if (Test-Path -LiteralPath $syntaxLog) { Get-Content -LiteralPath $syntaxLog -Tail 30 | Write-Output }
    if ($syntax.ExitCode -ne 0) {throw 'Exact 4.7.1 syntax check failed.'}
    Write-Output 'EXACT_OFFICIAL_4_7_1_SYNTAX_PASS'
    $argv='--path "{0}" --rendering-method gl_compatibility --rendering-driver opengl3_angle --verbose --log-file "{1}" -- "{2}"' -f $project,$engineLog,$proof
    $p=Start-Process -FilePath $editor -ArgumentList $argv -WorkingDirectory $project -PassThru
    Write-Output "OWN_GODOT_PID $($p.Id)"
    $deadline=[DateTime]::UtcNow.AddSeconds(35); $report=$null
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $proof) { try {$report=Get-Content -LiteralPath $proof -Raw | ConvertFrom-Json;break} catch {} }
        if ($p.HasExited) {break}
        Start-Sleep -Milliseconds 250
    }
    if ($null -eq $report) {throw 'ANGLE_STARTUP_BLOCKED: no valid first-frame evidence within 35s.'}
    Write-Output ('TQ_ANGLE_FRAME '+($report|ConvertTo-Json -Depth 12 -Compress))
    if ($report.status -cne 'ANGLE_VIEWPORT_READY' -or $report.driver -cne 'opengl3_angle' -or $report.method -cne 'gl_compatibility' -or $report.version_ok -ne $true -or $report.viewport_pixels_ok -ne $true -or $report.d3d11_renderer_string -ne $true -or [long]$report.pid -ne $p.Id -or $p.HasExited) {throw 'ANGLE_VIEWPORT_NOT_QUALIFIED'}
    $native=[TqStockAngleNativeProbe]::Observe([long]::Parse($report.hwnd_decimal),[uint32]$p.Id)
    # Keep one bounded JSON line per sample; preserve original summary schema and gate.
    foreach($edge in $native['edges']) {
        if ($edge.ContainsKey('hover_trace')) {
            foreach($sample in $edge['hover_trace']) {
                Write-Output ('TQ_ANGLE_HOVER_SAMPLE '+(@{edge=$edge['edge'];expected_point=$edge['point'];expected_cursor=$edge['expected_cursor'];expected_hit=$edge['expected_hit'];sample=$sample}|ConvertTo-Json -Depth 12 -Compress))
            }
            [void]$edge.Remove('hover_trace')
        }
    }
    Write-Output ('TQ_ANGLE_NATIVE '+($native|ConvertTo-Json -Depth 12 -Compress))
    if ($native['hwnd_verified'] -ne $true -or $native['desktop_pixels_ok'] -ne $true -or $native['four_hover_edges_ok'] -ne $true -or $native['status'] -cne 'STOCK_ANGLE_NATIVE_WINDOW_FRAME_AND_FOUR_HOVERS') {throw 'STOCK_ANGLE_NATIVE_EVIDENCE_INCOMPLETE'}
    Write-Output 'STOCK_ANGLE_NATIVE_DIAGNOSTIC_PASS_NOT_PRODUCT_QUALIFICATION'
} finally {
    if ($null -ne $syntax -and !$syntax.HasExited) { $syntax.Kill(); $syntax.WaitForExit() }
    if ($null -ne $p -and !$p.HasExited) {
        [void]$p.CloseMainWindow(); if (!$p.WaitForExit(5000)) { $p.Kill(); $p.WaitForExit() }
    }
    if (Test-Path -LiteralPath $engineLog) { Get-Content -LiteralPath $engineLog -Tail 200 | Write-Output }
    # Disposable runner temp only. Leave diagnostics in job console, no artifact upload.
}
