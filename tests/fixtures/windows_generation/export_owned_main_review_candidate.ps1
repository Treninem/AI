# The bounded wrapper uses Start-Process, which joins ArgumentList with spaces.
function Get-ExactOwnedMainExportArguments([string[]]$Base,[string]$Result) {
    $q=[char]34
    return $Base+@('--export-debug',($q+'Windows Desktop'+$q),($q+$Result+$q))
}
# Imported ONLY by the protected disposable Windows integration fixture.
function Export-ExactOwnedMainCandidate([string]$Repository,[string]$Work,[string]$PinnedEditor,
        [string]$OwnedTemplate,[string]$ExpectedCommit) {
    if($env:GITHUB_ACTIONS -cne 'true' -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or
       $ExpectedCommit -cnotmatch '^[0-9a-f]{40}$' -or
       ((& git -C $Repository rev-parse HEAD).Trim() -cne $ExpectedCommit)) {
        throw 'Candidate exporter requires exact checked-out disposable Windows source'
    }
    $archive=Join-Path $Work 'owned-main-candidate-source.zip'
    $scratch=Join-Path $Work 'owned-main-candidate-source'
    if((Test-Path -LiteralPath $archive) -or (Test-Path -LiteralPath $scratch)) { throw 'Refuse existing candidate export workspace' }
    & git -c core.autocrlf=false -c core.eol=lf -C $Repository archive --format=zip "--output=$archive" $ExpectedCommit
    if($LASTEXITCODE -ne 0) { throw 'Cannot archive exact disposable candidate source' }
    [IO.Compression.ZipFile]::ExtractToDirectory($archive,$scratch)
    $strict=[Text.UTF8Encoding]::new($false,$true)
    $anchors=@{
        'startup/windows_generation_boot.gd'='5465f5c4945a41f024b57e8b4abf790eb191531a74f159843fdf7622f372c924'
        'startup/windows_generation_startup_admission.gd'='6483a61f652a21ba253c0e81d24ecef40be23130c5d1d349b62d01196df22654'
    }
    foreach($relative in $anchors.Keys) {
        $path=Join-Path $scratch $relative
        $bytes=[IO.File]::ReadAllBytes($path)
        $lf=$strict.GetBytes($strict.GetString($bytes).Replace("`r`n","`n"))
        if([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($lf)).ToLowerInvariant() -cne $anchors[$relative]) {
            throw ('Owned candidate overlay base differs: '+$relative)
        }
        [IO.File]::WriteAllBytes($path,$lf)
    }
    $fixtures=Join-Path $Repository 'tests/fixtures/windows_generation'
    & git -C $scratch apply --unidiff-zero (Join-Path $fixtures 'disposable-main-overlay.patch')
    if($LASTEXITCODE -ne 0){throw 'Owned candidate Boot overlay failed'}
    $local=Join-Path $scratch 'test_only'
    [void][IO.Directory]::CreateDirectory($local)
    [IO.File]::Copy((Join-Path $fixtures 'fixture_owned_main_admission.gd.txt'),(Join-Path $local 'fixture_main_admission.gd'))
    $tree=Join-Path $scratch 'project.godot'
    $original=[IO.File]::ReadAllText($tree,$strict)
    $rx=[regex]::new('(?m)^config/version="1\.5\.0\.5"(?=\r?$)')
    if($rx.Matches($original).Count -ne 1 -or $original -notmatch '(?m)^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"' -or
       $original -match '(?m)^config/use_custom_user_dir\s*=\s*true\s*$' -or $original -match '(?m)^\[editor\]\s*$') {
        throw 'Unsafe or unexpected candidate project settings'
    }
    $changed=$rx.Replace($original,'config/version="1.5.0.9"',1)+"`n`n[editor]`nimport/use_multiple_threads=false`n"
    # Disposable export is never allowed to fall back to the product Main.
    $baseEntry=[regex]::new('(?m)^run/main_scene="res://main\.tscn"(?=\r?$)')
    if($baseEntry.Matches($changed).Count -ne 1) { throw 'Unexpected candidate fallback entry' }
    $changed=$baseEntry.Replace($changed,'run/main_scene="res://startup/windows_generation_boot.tscn"',1)
    [IO.File]::WriteAllText($tree,$changed,$strict)
    $presetPath=Join-Path $scratch 'export_presets.cfg'
    $presets=[IO.File]::ReadAllText($presetPath,$strict)
    $windows=[regex]::Match($presets,'(?s)\A\[preset\.0\].*?(?=\[preset\.1\])')
    if(!$windows.Success -or !$windows.Value.Contains('name="Windows Desktop"')) { throw 'Expected exact Windows candidate preset' }
    $section=$windows.Value
    $ownedFeatures=[regex]::new('(?m)^custom_features=""(?=\r?$)')
    if($ownedFeatures.Matches($section).Count -ne 1) { throw 'Unexpected candidate feature configuration' }
    $section=$ownedFeatures.Replace($section,'custom_features="trenvoq_generation_secondary,trenvoq_fixture_main_trial,trenvoq_fixture_owned_main_trial_v2"',1)
    $ownedSettings=[regex]::new('(?m)^(custom_template/debug|application/file_version|application/product_version|application/modify_resources|binary_format/embed_pck|debug/export_console_wrapper)=.*(?:\r?\n|\z)')
    $section=$ownedSettings.Replace($section,'').TrimEnd()
    $lf=[Environment]::NewLine
    $section+=$lf+'custom_template/debug="'+$OwnedTemplate.Replace('\','/')+'"'+$lf+'application/file_version="1.5.0.9"'+$lf+
        'application/product_version="1.5.0.9"'+$lf+'application/modify_resources=true'+$lf+'binary_format/embed_pck=true'+$lf+
        'debug/export_console_wrapper=0'+$lf+$lf
    [IO.File]::WriteAllText($presetPath,($section+$presets.Substring($windows.Length)),$strict)
    $result=Join-Path $Work 'owned-upgrade-candidate-1.5.0.9.exe'
    $quote=[char]34
    $args=@('--headless','--path',($quote+$scratch+$quote))
    $code=Invoke-AuroraBoundedProcess -FilePath $PinnedEditor -ArgumentList ($args+@('--import')) -Phase 'actual-owned-candidate-preimport' -TimeoutSeconds 180
    if($code -ne 0 -or !(Test-Path -LiteralPath (Join-Path $scratch '.godot/imported') -PathType Container)) { throw 'Owned candidate import failed' }
    $code=Invoke-AuroraBoundedProcess -FilePath $PinnedEditor -ArgumentList (Get-ExactOwnedMainExportArguments $args $result) -Phase 'actual-owned-candidate-export' -TimeoutSeconds 180 -FailureLogDirectory $Work
    if($code -ne 0 -or !(Test-Path -LiteralPath $result -PathType Leaf)) { throw 'Owned candidate export failed' }
    # Inspect the actual exported packed image with a separate, inert editor
    # MainLoop script. Never run candidate app outside its native Job/WFP gate.
    $inspect=Join-Path $fixtures 'inspect_owned_candidate_pack.gd'
    $inspectRun=Join-Path $Work 'owned-packed-inspection'
    [void][IO.Directory]::CreateDirectory($inspectRun)
    $packedLog=Join-Path $inspectRun 'inspector.log'
    $inspectArgs=@('--headless','--path',($quote+$inspectRun+$quote),
        '--log-file',($quote+$packedLog+$quote),'--main-pack',($quote+$result+$quote),
        '--script',($quote+$inspect+$quote))
    $code=Invoke-AuroraBoundedProcess -FilePath $PinnedEditor -ArgumentList $inspectArgs -Phase 'actual-owned-candidate-packed-boot' -TimeoutSeconds 60 -FailureLogDirectory $inspectRun
    if($code -ne 0 -or !(Test-Path -LiteralPath $packedLog -PathType Leaf) -or
       !(Select-String -Quiet -SimpleMatch -LiteralPath $packedLog 'TRENVOQ_PACKED_CANDIDATE_BOOT_OK explicit_base=true feature=true resources=true no_main=true')) {
        throw 'Exact packed candidate failed inert entry inspection'
    }
    Write-Host 'TRENVOQ_PACKED_CANDIDATE_BOOT_OK explicit_base=true feature=true resources=true no_main=true'
    $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($result)
    if($v.FileMajorPart -ne 1 -or $v.FileMinorPart -ne 5 -or $v.FileBuildPart -ne 0 -or $v.FilePrivatePart -ne 9) {
        throw 'Expected actual exported candidate Win32 version 1.5.0.9'
    }
    return $result
}
