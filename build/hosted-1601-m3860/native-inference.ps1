[CmdletBinding()]
param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Install,[Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$Profile)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$msg){if(!$ok){throw $msg}}
function Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function PlainFile([string]$p){[IO.File]::Exists($p) -and !((Get-Item -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)}
function Full([string]$p){[IO.Path]::GetFullPath($p).TrimEnd('\')}
function NoLinks([string]$p){
    $item=Get-Item -LiteralPath $p -Force
    Need (!(($item.Attributes) -band [IO.FileAttributes]::ReparsePoint)) 'Linked owned root refused.'
    if($item.PSIsContainer){
        # Check each entry before descending: no traversal into junctions.
        foreach($child in (Get-ChildItem -LiteralPath $p -Force)){
            Need (!(($child.Attributes) -band [IO.FileAttributes]::ReparsePoint)) 'Linked owned entry refused.'
            if($child.PSIsContainer){NoLinks $child.FullName}
        }
    }
}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-inference-m3860') 'Exact disposable Windows runner required.'
Need (!$env:UPDATE_KEY_B64 -and !$env:AURORAFOX_PROMOTION_API_TOKEN) 'Secret environment refused.'
Need ((Full $Root) -ieq (Full (Join-Path $env:RUNNER_TEMP 'tq-full-prior-m3750'))) 'Unexpected diagnostics root.'
Need ((Full $Source) -ieq (Full (Join-Path $env:GITHUB_WORKSPACE 'm3860-product'))) 'Unexpected exact source root.'
Need ((Full $Profile) -ieq (Full (Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::ApplicationData)) 'Godot/app_userdata/AuroraFox'))) 'Unexpected profile.'
Need (!(Test-Path -LiteralPath $Profile)) 'Nonfresh profile.'
foreach($p in @($Root,$Source,$Install)){Need (!((Get-Item -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Linked input root.'}
foreach($p in @((Split-Path -Parent $Profile),(Split-Path -Parent (Split-Path -Parent $Profile)))){
    if(Test-Path -LiteralPath $p){Need (!((Get-Item -LiteralPath $p).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Linked profile parent.'}
}
Need ((& git -C $Source rev-parse HEAD) -ceq '294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8' -and (& git -C $Source rev-parse 'HEAD^{tree}') -ceq '229c416193ec160dce72908862f362202f6852e6') 'Wrong exact product source.'
Need (@(& git -C $Source status --porcelain --untracked-files=all).Count -eq 0) 'Source not pristine.'
$agent=Join-Path $Source 'scripts/agent_core.gd'
$patch=Join-Path $PSScriptRoot 'agent_core.candidate.gd'
$fixture=Join-Path $PSScriptRoot 'm3860_native_inference.gd'
Need ((& git -C $Source hash-object $agent) -ceq '918a77c29d62c4b7d86a98c63f96f62a0415e7d4') 'Unexpected base AgentCore.'
Need ((Sha $patch) -ceq '2e5765241b24fe24e6f19e25b896fc5805bb2b09b474621656fa299e7e57b17d' -and (Sha $fixture) -ceq '4af08c3f1ce64740b6f77511072bf99a615b489766b8dbeb767b17738d7e6a25') 'Fixture or corrected source hash mismatch.'
Copy-Item -LiteralPath $patch -Destination $agent
Need ((Sha $agent) -ceq (Sha $patch)) 'Candidate copy mismatch.'
$changed=@(& git -C $Source diff --name-only)
Need ($changed.Count -eq 1 -and $changed[0] -ceq 'scripts/agent_core.gd') 'Unexpected source changes.'
$owned=Join-Path $Root 'm3860-editor'
Need (!(Test-Path -LiteralPath $owned)) 'Owned editor collision.'
$null=New-Item -ItemType Directory -Path $owned
$zip=Join-Path $owned 'editor.zip'
& curl.exe --fail --location --silent --show-error --retry 2 --max-time 300 --proto '=https' --proto-redir '=https' --output $zip 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_win64.exe.zip'
Need ($LASTEXITCODE -eq 0 -and (Sha $zip) -ceq 'c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1') 'Pinned editor download mismatch.'
$editorRoot=Join-Path $owned 'editor'
Expand-Archive -LiteralPath $zip -DestinationPath $editorRoot
NoLinks $editorRoot
$editors=@(Get-ChildItem -LiteralPath $editorRoot -Recurse -File -Filter 'Godot_v4.7.1-stable_win64_console.exe')
Need ($editors.Count -eq 1) 'Exact editor not found.'
$editor=$editors[0].FullName
$cache=Join-Path $Source '.godot'
Need (!(Test-Path -LiteralPath $cache)) 'Fresh editor cache required.'
$engineSource=Join-Path $Install 'core_runtime/engine'
NoLinks $engineSource
$engineParent=Join-Path (Split-Path -Parent $editor) 'core_runtime'
Need (!(Test-Path -LiteralPath $engineParent)) 'Engine destination collision.'
$null=New-Item -ItemType Directory -Path $engineParent
$engineRoot=Join-Path $engineParent 'engine'
Copy-Item -LiteralPath $engineSource -Destination $engineRoot -Recurse
NoLinks $engineRoot
$sourceFiles=@(Get-ChildItem -LiteralPath $engineSource -File -Recurse -Force)
$copiedFiles=@(Get-ChildItem -LiteralPath $engineRoot -File -Recurse -Force)
Need ($sourceFiles.Count -eq $copiedFiles.Count) 'Copied engine inventory count mismatch.'
foreach($f in $sourceFiles){
    $rel=[IO.Path]::GetRelativePath($engineSource,$f.FullName)
    $dst=Join-Path $engineRoot $rel
    Need ((PlainFile $dst) -and (Get-Item -LiteralPath $dst).Length -eq $f.Length -and (Sha $dst) -ceq (Sha $f.FullName)) 'Copied engine inventory hash mismatch.'
}
Write-Host ('M3860_COPIED_ENGINE_INVENTORY_EXACT count='+$sourceFiles.Count)
$engine=Join-Path $engineRoot 'llama-server.exe'
$model=Join-Path $engineRoot 'aurorafox-core.gguf'
function CheckAssets {
    Need ((PlainFile $engine) -and (PlainFile $model) -and (Sha $engine) -ceq '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2' -and (Sha $model) -ceq 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5') 'Exact copied engine/model mismatch.'
}
CheckAssets
$executables=@(Get-ChildItem -LiteralPath $editorRoot -Recurse -File -Filter '*.exe' | ForEach-Object FullName)
Need ($executables -contains $editor -and $executables -contains $engine) 'Executable inventory incomplete.'
$rules=[Collections.Generic.List[string]]::new()
$addresses=@('0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff')
function PortFree {Need (@(Get-NetTCPConnection -LocalPort 8766 -State Listen -ErrorAction SilentlyContinue).Count -eq 0) 'Local engine port occupied.'}
function CheckNoWorkers {
    $live=@(Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -and $executables -contains $_.ExecutablePath })
    Need ($live.Count -eq 0) 'Owned executable still running; preserve firewall and fail.'
}
function ResetProfile {
    # Only the fresh path admitted before any executable launch.
    if(Test-Path -LiteralPath $Profile){
        NoLinks $Profile
        Remove-Item -LiteralPath $Profile -Recurse -Force
        Need (!(Test-Path -LiteralPath $Profile)) 'Owned profile not removed.'
    }
}
function RunEditor([string]$case,[string[]]$args2,[int]$seconds){
    PortFree; CheckNoWorkers
    $log=Join-Path $owned ($case+'.log')
    Need (!(Test-Path -LiteralPath $log)) 'Log collision.'
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$editor; $psi.WorkingDirectory=$Source; $psi.UseShellExecute=$false
    foreach($a in @('--headless','--path',$Source,'--log-file',$log)+$args2){$psi.ArgumentList.Add($a)}
    $proc=[Diagnostics.Process]::Start($psi)
    try{
        if(!$proc.WaitForExit($seconds*1000)){
            $proc.Kill($true); $null=$proc.WaitForExit(15000)
            throw 'Owned editor deadline exceeded.'
        }
        $rc=$proc.ExitCode
    }finally{$proc.Dispose()}
    Start-Sleep -Seconds 2
    CheckNoWorkers; PortFree
    Need ((PlainFile $log) -and (Get-Item -LiteralPath $log).Length -lt 16777216) 'Missing/oversize diagnostic log.'
    $phase=if($case -ceq 'import-cold'){'cold'}else{'strict'}
    $gate=@(& python (Join-Path $PSScriptRoot 'import_gate.py') $phase $log)
    Need ($LASTEXITCODE -eq 0 -and $gate.Count -eq 1 -and $gate[0] -cin @('M3870_IMPORT_GATE clean','M3870_IMPORT_GATE known_cold_scan_only')) 'Editor/script parse/runtime errors; no raw output.'
    if($phase -ceq 'strict'){Need ($gate[0] -ceq 'M3870_IMPORT_GATE clean') 'Strict import gate refused.'}
    if($case -cin @('import-cold','import-strict')){
        Need ($rc -eq 0) 'Editor import failed.'
        Write-Host ($case+' '+$gate[0]); return
    }
    if($case -ceq 'caption'){
        $lines=@(Get-Content -LiteralPath $log | Where-Object {$_ -ceq 'TRENVOQ_CAPTION_STARTUP_SMOKE_OK wide=true narrow=true hidden_detected=true native_frame_observable=false'})
        Need ($rc -eq 0 -and $lines.Count -eq 1) 'Post-import caption smoke failed.'
        Write-Host $lines[0]; return
    }
    if($case -eq 'preflight'){
        $lines=@(Get-Content -LiteralPath $log | Where-Object {$_ -ceq 'M3860_PREFLIGHT routes=3/3 model_calls=0 tool_calls=0 ok=true'})
        Need ($rc -eq 0 -and $lines.Count -eq 1) 'Native route preflight failed.'
        Write-Host $lines[0]; return
    }
    $lines=@(Get-Content -LiteralPath $log | Where-Object {$_.StartsWith('M3860_RECEIPT ')})
    if($lines.Count -eq 0){
        $refusal=@(Get-Content -LiteralPath $log | Where-Object {$_ -cmatch '^M3860_REFUSAL [a-z_]+$'})
        if($refusal.Count -eq 1){Write-Host $refusal[0]}
        Write-Host ('M3860_CASE_NO_RECEIPT case='+$case+' exit='+$rc)
        return $false
    }
    Need ($lines.Count -eq 1 -and $lines[0].Length -lt 12000) 'Duplicate/oversize receipt.'
    $m=$lines[0].Substring(14)|ConvertFrom-Json
    Need ($m.case -ceq $case -and $m.origin -cin @('aurora_core_desktop','aurora_core_native','none','unknown') -and $m.outcome -cin @('answered','failed','empty_response','not_run','unknown') -and $m.error_class -cin @('none','progress_timeout','deadline_or_timeout','cancelled','http','protocol','empty','model_unavailable','other') -and $m.tool_calls -eq 0 -and $m.elapsed_ms -ge 0 -and $m.elapsed_ms -lt 200000 -and ([string]$m.answer).Length -le 1500) 'Invalid receipt.'
    # Serialize only the controlled synthetic receipt. JSON encoding prevents workflow commands.
    Write-Host ('M3860_NATIVE_CASE '+(ConvertTo-Json -InputObject $m -Compress -Depth 4))
    return ($rc -eq 0 -and $m.generated -eq $true -and $m.model_exact -eq $true -and $m.route_direct -eq $true -and $m.sequence -eq 1 -and $m.origin -ceq 'aurora_core_desktop')
}
try{
    Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles not enabled.'
    PortFree; CheckNoWorkers
    foreach($program in $executables){
        $name='TQBenchM3860-'+[Guid]::NewGuid().ToString('N')
        New-NetFirewallRule -DisplayName $name -Direction Outbound -Program $program -Action Block -Profile Any -RemoteAddress $addresses | Out-Null
        $rules.Add($name)
        $read=Get-NetFirewallRule -PolicyStore ActiveStore -DisplayName $name
        Need ($read.Enabled -eq 'True' -and $read.Action -eq 'Block' -and $read.Direction -eq 'Outbound' -and [string]::Equals(($read|Get-NetFirewallApplicationFilter).Program,$program,[StringComparison]::OrdinalIgnoreCase)) 'Firewall executable readback mismatch.'
        $addr=@(($read|Get-NetFirewallAddressFilter).RemoteAddress)
        $addrFile=Join-Path $owned 'firewall.json'
        ConvertTo-Json -InputObject $addr -Compress | Set-Content -LiteralPath $addrFile -Encoding utf8
        python (Join-Path $PSScriptRoot '../hosted-1601-full-m3750/firewall_verify.py') $addrFile
        Need ($LASTEXITCODE -eq 0) 'Firewall remote address verification failed.'
    }
    Write-Host ('M3860_ALL_EDITOR_ENGINE_EXECUTABLES_FIREWALLED count='+$rules.Count)
    # Cold pass may reproduce exactly the observed M3860 transient. A later fresh-process
    # strict scan and real caption/preflight gates are mandatory; cold pass is not acceptance.
    RunEditor 'import-cold' @('--editor','--import','--quit') 240
    ResetProfile
    RunEditor 'import-strict' @('--editor','--import','--quit') 240
    ResetProfile
    RunEditor 'caption' @('--script','tests/desktop_caption_startup_smoke.gd') 120
    ResetProfile
    RunEditor 'preflight' @('--script',$fixture,'--','--preflight') 45
    ResetProfile
    $env:TQ_M3860_NATIVE_ADMITTED='1';$env:TQ_M3860_EXPECTED_PROFILE=$Profile
    $passed=0
    foreach($case in @('P26-T002-001','P26-T005-001','P26-T009-001')){
        if(RunEditor $case @('--script',$fixture,'--',$case) 210){$passed++}
        ResetProfile
    }
    CheckAssets
    Need ((Sha $agent) -ceq (Sha $patch)) 'Candidate changed during diagnostic.'
    $finalChanges=@(& git -C $Source diff --name-only)
    Need ($finalChanges.Count -eq 1 -and $finalChanges[0] -ceq 'scripts/agent_core.gd') 'Tracked source changed during diagnostic.'
    Write-Host ('M3860_NATIVE_GENERATION_SUMMARY generated='+$passed+'/3 no_gui_no_release')
    Need ($passed -eq 3) 'One or more actual model responses failed.'
}finally{
    Remove-Item Env:TQ_M3860_NATIVE_ADMITTED -ErrorAction SilentlyContinue
    Remove-Item Env:TQ_M3860_EXPECTED_PROFILE -ErrorAction SilentlyContinue
    # If an owned child survives, keep firewall rules until disposable runner destruction.
    CheckNoWorkers; PortFree
    ResetProfile
    foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop; Need (@(Get-NetFirewallRule -PolicyStore ActiveStore -DisplayName $name -ErrorAction SilentlyContinue).Count -eq 0) 'Firewall cleanup not confirmed.'}
    Write-Host 'M3860_OWNED_PROFILE_AND_FIREWALL_CLEANUP_OK'
}
