[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Editor,
    [Parameter(Mandatory)][string]$Python,
    [Parameter(Mandatory)][string]$NativeHelper,
    [Parameter(Mandatory)][string]$HelperSha,
    [Parameter(Mandatory)][string]$HelperCommit,
    [switch]$SameKeyOwnedResumeFixture,
    [switch]$OwnedStageReviewFixture,
    [switch]$OwnedMainRollbackReviewFixture,
    [switch]$RetainedBootstrapReviewFixture,
    [switch]$ReviewGuardOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Require([bool]$ok,[string]$reason) { if (!$ok) { throw $reason } }
function Transform-Once([string]$text,[string]$anchor,[string]$replacement) {
    $i=$text.IndexOf($anchor,[StringComparison]::Ordinal)
    Require ($i -ge 0 -and $text.IndexOf($anchor,$i+$anchor.Length,[StringComparison]::Ordinal) -lt 0) ('Unexpected fixture compile anchor: '+$anchor)
    return $text.Substring(0,$i)+$replacement+$text.Substring($i+$anchor.Length)
}
function New-ReviewRegistrationOverlay([string]$text,[bool]$SameKeyOwnedResumeFixture) {
    Require (!$text.Contains("`r") -or !$text.Replace("`r`n",'').Contains("`r")) 'Unexpected bare CR in registration source'
    $newline=if($text.Contains("`r`n")){"`r`n"}else{"`n"}
    $text=$text.Replace("`r`n","`n")
    # Use one canonical newline during insertion (PowerShell here-strings may use EOL from the runner).
    $outputNewline=$newline
    $newline="`n"
    $text=Transform-Once $text '#include "register_types.h"' ('#include "register_types.h"' + $newline + '#include "owned_bootstrap.h"')
    $anchor='ClassDB::bind_method(D_METHOD("managed_update_ready"), &TrenvoqWindowsManagedNative::managed_update_ready);'
    $text=Transform-Once $text $anchor ($anchor + $newline + @'
        ClassDB::bind_method(D_METHOD("check_bootstrap_fixture", "bundle", "bundle_sig", "target", "target_sig"), &TrenvoqWindowsManagedNative::check_bootstrap_fixture);
'@)
    $anchor='bool managed_update_ready() const { return false; }'
    $text=Transform-Once $text $anchor ($anchor + $newline + @'
        int check_bootstrap_fixture(const PackedByteArray &bundle,const PackedByteArray &bsig,const PackedByteArray &target,const PackedByteArray &tsig) {
            auto fused=trenvoq_owned_bootstrap::ParentPins::open_read_only(bundle,bsig,target,tsig);
            if(!fused) return 0;
            return fused->materialize_then_discard_for_fixture()?2:1;
        }
'@)
    if($SameKeyOwnedResumeFixture) {
        $anchor='ClassDB::bind_method(D_METHOD("managed_update_ready"), &TrenvoqWindowsManagedNative::managed_update_ready);'
        $text=Transform-Once $text $anchor ($anchor + $newline + @'
        ClassDB::bind_method(D_METHOD("check_owned_resume_fixture", "bridge", "bridge_sig", "bundle", "bundle_sig", "target", "target_sig"), &TrenvoqWindowsManagedNative::check_owned_resume_fixture);
        ClassDB::bind_method(D_METHOD("fixture_owned_resume_counts"), &TrenvoqWindowsManagedNative::fixture_owned_resume_counts);
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
        ClassDB::bind_method(D_METHOD("fixture_owned_stage_review_native"), &TrenvoqWindowsManagedNative::fixture_owned_stage_review_native);
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
        ClassDB::bind_method(D_METHOD("check_exact_owned_main_rollback_fixture","bridge","bridge_sig","bundle","bundle_sig","target","target_sig","candidate","ticket","ticket_sig"), &TrenvoqWindowsManagedNative::check_exact_owned_main_rollback_fixture);
#endif
#endif
        ClassDB::bind_method(D_METHOD("fixture_owned_resume_lease_status"), &TrenvoqWindowsManagedNative::fixture_owned_resume_lease_status);
'@)
        $anchor='bool managed_update_ready() const { return false; }'
        $text=Transform-Once $text $anchor ($anchor + $newline + @'
        int64_t fixture_owned_resume_lease_status() const {
            return trenvoq_owned_bootstrap::fixture_dispatcher_lease_status();
        }
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
        bool fixture_owned_stage_review_native() const { return true; }
#ifdef TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION
        int check_exact_owned_main_rollback_fixture(const PackedByteArray &bridge,const PackedByteArray &bridge_sig,
                const PackedByteArray &bundle,const PackedByteArray &bundle_sig,const PackedByteArray &target,const PackedByteArray &target_sig,
                const PackedByteArray &candidate,const PackedByteArray &ticket,const PackedByteArray &ticket_sig) {
            using namespace trenvoq_owned_bootstrap;
            auto proof=SignedOwnerInventoryPins::verify(bridge,bridge_sig,bundle,bundle_sig,target,target_sig);
            if(!proof) return 0;
            return proof->run_owned_main_preparation_for_disposable_review_once(candidate,ticket,ticket_sig)?2:1;
        }
#endif
#endif
        int64_t fixture_owned_resume_counts() const {
            return trenvoq_owned_bootstrap::fixture_dispatcher_attempt_counts();
        }
        int check_owned_resume_fixture(const PackedByteArray &bridge,const PackedByteArray &bridge_sig,
                const PackedByteArray &bundle,const PackedByteArray &bundle_sig,const PackedByteArray &target,const PackedByteArray &target_sig) {
            using namespace trenvoq_owned_bootstrap;
            auto proof=SignedOwnerInventoryPins::verify(bridge,bridge_sig,bundle,bundle_sig,target,target_sig);
            if(!proof) return 0;
#ifdef TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
            return proof->run_owned_lease_stage_for_disposable_review_once()?2:1;
#else
            return proof->run_exact_owned_dispatcher_diagnostic_once()==DispatcherProbeReply::parsed_only?2:1;
#endif
        }
'@)
    }
    $text=$text.Replace("`r`n","`n")
    return $text.Replace("`n",$outputNewline)
}
function Get-DisposableReviewSources([xml]$Project,[bool]$Enabled) {
    if (!$Enabled) { return }
    Require ($null -ne $Project.DocumentElement -and $Project.DocumentElement.LocalName -ceq 'Project' -and
        $Project.DocumentElement.NamespaceURI -ceq '') 'Invalid disposable project root'
    $condition="'`$(TrenvoqDisposableReview)' == 'true'"
    $items=@($Project.SelectNodes('/Project/ItemGroup') | Where-Object {
        ([System.Xml.XmlElement]$_).GetAttribute('Condition') -ceq $condition
    })
    Require ($items.Count -eq 1) 'No exact disposable review source group'
    $names=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $children=@($items[0].SelectNodes('*'))
    foreach($child in $children) {
        $element=[System.Xml.XmlElement]$child
        $name=$element.GetAttribute('Link')
        Require ($element.Name -ceq 'Compile' -and $element.NamespaceURI -ceq '' -and
            $element.Attributes.Count -eq 2 -and $element.ChildNodes.Count -eq 0 -and
            $name -cmatch '^windows_(generation|managed)_[a-z0-9_]+[.]cs$' -and
            $element.GetAttribute('Include') -ceq ('../'+$name) -and $names.Add($name)) 'Invalid exact linked review source'
    }
    Require ($names.Count -eq 19 -and $names.Contains('windows_generation_review_local_server.cs') -and
        $names.Contains('windows_generation_preparation_layout.cs')) 'Missing review flow source'
    foreach ($child in $children) { ([System.Xml.XmlElement]$child).GetAttribute('Link') }
}
$expectedRef='refs/heads/review/trenvoq-managed-native-recovery'
if ($OwnedMainRollbackReviewFixture) {
    $expectedRef='refs/heads/review/trenvoq-original-lease-native-proof'
}
Require ($IsWindows -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and
    $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq $expectedRef -and
    -not [string]::IsNullOrWhiteSpace($env:RUNNER_TEMP)) 'Exact review-only Windows Actions fixture required'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if ($OwnedMainRollbackReviewFixture) {
    Require ($SameKeyOwnedResumeFixture -and $OwnedStageReviewFixture -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and
        $env:GITHUB_SHA -cmatch '^[0-9a-f]{40}$') 'Exact hosted combined review mode required'
    . (Join-Path $root 'tests/fixtures/windows_generation/external_custody/Assert-TqExactCustodyReview.ps1')
    Assert-TqExactCustodyReview -SourceRoot $root -EventPath $env:GITHUB_EVENT_PATH -ExpectedHead $env:GITHUB_SHA
}
if($RetainedBootstrapReviewFixture) {
    Require $OwnedMainRollbackReviewFixture 'Retained bootstrap proof requires the combined guarded Main review'
    . (Join-Path $root 'tests/fixtures/windows_generation/RetainedBootstrapFixturePacking.ps1')
}
if ($ReviewGuardOnly) {
    Require $OwnedMainRollbackReviewFixture 'Read-only guard probe is for combined review only'
    $raw=[IO.File]::ReadAllText((Join-Path $root 'native/godot_modules/trenvoq_windows_managed_native/register_types.cpp'))
    foreach($eol in @("`n","`r`n")) {
        $base=$raw.Replace("`r`n","`n").Replace("`n",$eol)
        foreach($sameKey in @($false,$true)) {
            $result=New-ReviewRegistrationOverlay $base $sameKey
            $owner=$result.IndexOf('class TrenvoqWindowsManagedNative : public Object',[StringComparison]::Ordinal)
            $candidate=$result.IndexOf('class TrenvoqFixtureOwnedMainNative : public Object',[StringComparison]::Ordinal)
            $baseCandidate=$base.IndexOf('class TrenvoqFixtureOwnedMainNative : public Object',[StringComparison]::Ordinal)
            Require ($owner -ge 0 -and $candidate -gt $owner -and $baseCandidate -ge 0 -and
                $result.Substring($candidate) -ceq $base.Substring($baseCandidate)) 'Candidate native registration was changed by owner overlay'
            $prefix=$result.Substring($owner,$candidate-$owner)
            Require ($prefix.Contains('bool managed_update_ready() const { return false; }') -and
                $prefix.Contains('D_METHOD("check_bootstrap_fixture",') -and
                $prefix.Contains('int check_bootstrap_fixture(')) 'Owner bootstrap binding/method missing'
            foreach($marker in @('check_owned_resume_fixture','fixture_owned_resume_lease_status','fixture_owned_resume_counts','fixture_owned_stage_review_native','check_exact_owned_main_rollback_fixture')) {
                Require (($prefix.Contains('D_METHOD("'+$marker+'"') -eq $sameKey) -and
                    ($prefix.Contains($marker+'(') -eq $sameKey)) ('Wrong owner overlay mode for '+$marker)
            }
        }
    }
    $projectRaw=[IO.File]::ReadAllText((Join-Path $root 'update/native/dispatcher/trenvoq_managed_dispatcher.csproj'))
    [xml]$exactProject=$projectRaw
    $links=@(Get-DisposableReviewSources $exactProject $true)
    Require ($links.Count -eq 19 -and @(Get-DisposableReviewSources $exactProject $false).Count -eq 0 -and
        $links -cnotcontains 'managed_dispatcher.cs' -and $links -cnotcontains 'windows_generation_signed_inventory.cs') 'Wrong selected review links'
    foreach($link in $links) {
        Require (Test-Path -LiteralPath (Join-Path $root ('update/native/'+$link)) -PathType Leaf) 'Missing checked review link on disk'
    }
    foreach($mode in @('duplicate-group','missing-link','unsafe-include','conditioned-compile')) {
        [xml]$mutated=$projectRaw
        $review=[System.Xml.XmlElement]@($mutated.SelectNodes('/Project/ItemGroup') | Where-Object { ([System.Xml.XmlElement]$_).HasAttribute('Condition') })[0]
        $first=[System.Xml.XmlElement]$review.SelectSingleNode('Compile')
        switch ($mode) {
            'duplicate-group' { [void]$mutated.DocumentElement.AppendChild($review.CloneNode($true)) }
            'missing-link' { $first.RemoveAttribute('Link') }
            'unsafe-include' { $first.SetAttribute('Include','../../other.cs') }
            'conditioned-compile' { $first.SetAttribute('Condition','false') }
        }
        $rejected=$false
        try { [void]@(Get-DisposableReviewSources $mutated $true) }
        catch {
            if ($_.Exception.Message -cnotin @('No exact disposable review source group','Invalid exact linked review source')) { throw }
            $rejected=$true
        }
        Require $rejected ('XML negative unexpectedly accepted: '+$mode)
    }
    Write-Host 'TRENVOQ_WINDOWS_REVIEW_XML_LINKS_OK exact=19 inactive=0 negatives=4'
    Write-Host 'TRENVOQ_WINDOWS_OWNER_REGISTER_OVERLAY_OK lf_crlf=true baseline_candidate_unchanged=true owner_both_modes=true'
    return
}
$source=(Resolve-Path -LiteralPath $Source).Path
$editor=(Resolve-Path -LiteralPath $Editor).Path
$py=(Resolve-Path -LiteralPath $Python).Path
$runner=(Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path
Require ((& git -C $root rev-parse HEAD).Trim() -ceq $env:GITHUB_SHA) 'Wrong review source'
Require ((& git -C $source rev-parse HEAD).Trim() -ceq 'a13da4feb8d8aefc283c3763d33a2f170a18d541') 'Wrong official Godot source'
Require ((& $editor --version) -match '^4\.7\.1\.stable\.official\.a13da4feb$') 'Wrong official editor'
Require ((& $py -c 'import SCons; print(SCons.__version__)').Trim() -ceq '4.9.1') 'Wrong SCons'
$helper=Get-Item -LiteralPath $NativeHelper
Require ($HelperCommit -ceq $env:GITHUB_SHA -and $HelperSha -cmatch '^[0-9a-f]{64}$' -and
    $helper.Name -ceq 'TrenvoqManagedDispatcher.exe' -and $helper.Directory.Parent.FullName -ieq $runner -and
    $helper.Directory.Name -cmatch '^tq-static-rcdata-custody-[0-9a-f]{32}$' -and
    -not ($helper.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
    -not ($helper.Directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Missing exact same-job helper'
$receipt=Get-Content -Raw -LiteralPath (Join-Path $helper.Directory.FullName 'fixture-receipt.json') | ConvertFrom-Json
Require ($receipt.schema -ceq 'trenvoq.windows.static.fixture.receipt.v1' -and $receipt.commit -ceq $env:GITHUB_SHA -and
    $receipt.sha256 -ceq $HelperSha -and $receipt.image -ceq $helper.Name -and $receipt.rid -ceq 'win-x64' -and
    $receipt.sdk -ceq '10.0.405' -and $receipt.ilcompiler -ceq '10.0.16' -and $receipt.runtime_requested -ceq '10.0.16' -and
    (Get-FileHash -LiteralPath $helper.FullName).Hash.ToLowerInvariant() -ceq $HelperSha) 'Unverified helper custody'

$work=Join-Path $runner ('tq-owned-bootstrap-'+[Guid]::NewGuid().ToString('N'))
$moduleDir=Join-Path $work 'modules'
$module=Join-Path $moduleDir 'trenvoq_windows_managed_native'
$project=Join-Path $work 'project'
$wire=Join-Path $work 'wire'
$profile=Join-Path $work 'profile'
$log=Join-Path $work 'fixture.log'
$drop=Join-Path $work 'drop'
$utf8=[Text.UTF8Encoding]::new($false)
$local=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData,[Environment+SpecialFolderOption]::DoNotVerify)
Require (-not [string]::IsNullOrWhiteSpace($local) -and [IO.Path]::IsPathFullyQualified($local)) 'Native test account has no LocalAppData'
$local=(Resolve-Path -LiteralPath $local).Path
$programs=Join-Path $local 'Programs'
$install=Join-Path $programs 'AuroraFox'
$peer=Join-Path $local 'TRENVOQ.ManagedUpdate'
$installed=Join-Path $install 'AuroraFox.exe'
$madePrograms=$false
$madeInstall=$false
$madePeer=$false
$child=$null
$joinedWorkspace=$null
$proofBuild=$null
$oldMode=$env:TRENVOQ_OWNED_RESUME_MODE
$oldAppData=$env:APPDATA
$oldWire=$env:TRENVOQ_NATIVE_PROOF_WIRE
$key=[Security.Cryptography.RSA]::Create(4096)
function Put([string]$path,[string]$value) { [IO.File]::WriteAllText($path,$value,$utf8) }
function SignFixture([byte[]]$bytes) {
    return ,$key.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
}

if($OwnedMainRollbackReviewFixture -and !$OwnedStageReviewFixture) { throw 'Owned Main rollback requires exact disposable stage mode' }
if($OwnedStageReviewFixture -and !$SameKeyOwnedResumeFixture) { throw 'Owned stage review requires disposable same-key runner' }

function New-OwnedResumeHelper([string]$temp,[string]$repo,[Security.Cryptography.RSA]$signer,[byte[]]$target) {
    $sourceTemp=Join-Path $temp 'same-key-native'
    $projectTemp=Join-Path $sourceTemp 'dispatcher'
    [void][IO.Directory]::CreateDirectory($projectTemp)
    $managedRoot=Join-Path $repo 'update/native'
    foreach($path in @('global.json','managed_dispatcher.cs','trenvoq_managed_dispatcher.csproj')) {
        [IO.File]::Copy((Join-Path (Join-Path $managedRoot 'dispatcher') $path),(Join-Path $projectTemp $path))
    }
    $source=[IO.File]::ReadAllText((Join-Path $managedRoot 'windows_generation_signed_inventory.cs'))
    $anchor=[regex]'(ReleaseDerBase64\s*=\s*")([A-Za-z0-9+/=]+)(")'
    $fields=$anchor.Matches($source)
    Require ($fields.Count -eq 1) 'No exact managed key field to replace'
    $value=$fields[0].Groups[2]
    $pub=[Convert]::ToBase64String($signer.ExportSubjectPublicKeyInfo())
    Require ($value.Success -and $value.Length -gt 0 -and $value.Value -cne $pub) 'Fixture key did not differ from pinned source'
    $source=$source.Substring(0,$value.Index)+$pub+$source.Substring($value.Index+$value.Length)
    $checkedFields=$anchor.Matches($source)
    Require ($checkedFields.Count -eq 1 -and $checkedFields[0].Groups[2].Value -ceq $pub) 'Helper fixture key source mismatch'
    Put (Join-Path $sourceTemp 'windows_generation_signed_inventory.cs') $source
    $projectFile=Join-Path $projectTemp 'trenvoq_managed_dispatcher.csproj'
    $reviewBuild=@()
    if($OwnedStageReviewFixture) {
        [xml]$stagedProject=[IO.File]::ReadAllText($projectFile)
        foreach($name in (Get-DisposableReviewSources $stagedProject $true)) {
            [IO.File]::Copy((Join-Path $managedRoot $name),(Join-Path $sourceTemp $name))
        }
        $reviewBuild=@('-p:TrenvoqDisposableReview=true')
    }
    Require (([IO.File]::ReadAllText($projectFile)).Contains('<TreatWarningsAsErrors>true</TreatWarningsAsErrors>',[StringComparison]::Ordinal)) 'NativeAOT audit guard removed'
    $out=Join-Path $sourceTemp 'out'
    Push-Location $projectTemp
    try {
        Require ((& dotnet --version).Trim() -ceq '10.0.405') 'Wrong exact .NET SDK for resumed fixture'
        & dotnet publish $projectFile -c Release -r win-x64 -o $out '-p:RuntimeFrameworkVersion=10.0.16' '-p:NuGetAudit=true' @reviewBuild | Out-Host
        Require ($LASTEXITCODE -eq 0) 'Same-key disposable NativeAOT helper compile failed'
        $assets=Get-Content -Raw -LiteralPath 'obj/project.assets.json' | ConvertFrom-Json -AsHashtable
        $buildKey=@($assets.libraries.Keys | Where-Object { $_ -match '(?i)^Microsoft\.DotNet\.ILCompiler/' })
        Require ($buildKey.Count -eq 1 -and $buildKey[0] -ceq 'Microsoft.DotNet.ILCompiler/10.0.16') 'Wrong exact ILCompiler pin'
    } finally { Pop-Location }
    $sole=Join-Path $sourceTemp 'one-image'
    [void][IO.Directory]::CreateDirectory($sole)
    $helper=Join-Path $sole 'TrenvoqManagedDispatcher.exe'
    $builtHelper=if($OwnedStageReviewFixture){'TrenvoqManagedDispatcherReviewOnly.exe'}else{'TrenvoqManagedDispatcher.exe'}
    [IO.File]::Copy((Join-Path $out $builtHelper),$helper)
    $before=(Get-FileHash -LiteralPath $helper -Algorithm SHA256).Hash.ToLowerInvariant()
    $other=[Security.Cryptography.RSA]::Create(4096)
    try {
        [byte[]]$same=SignFixture $target
        [byte[]]$foreign=$other.SignData($target,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
        Require ($same.Length -eq 512 -and $foreign.Length -eq 512) 'Wrong fixture signature length'
        foreach($control in @('same','cross','truncated')) {
            $inputBytes=[byte[]]::new(32+$target.Length+512)
            [Text.Encoding]::ASCII.GetBytes('TQD1').CopyTo($inputBytes,0)
            $words=@(2,$target.Length,512,1,5,0,9)
            for($i=0;$i -lt $words.Count;$i++){[BitConverter]::GetBytes([uint32]$words[$i]).CopyTo($inputBytes,4+4*$i)}
            $target.CopyTo($inputBytes,32)
            if($control -ceq 'cross'){$foreign.CopyTo($inputBytes,32+$target.Length)}else{$same.CopyTo($inputBytes,32+$target.Length)}
            if($control -ceq 'truncated'){$inputBytes=[byte[]]$inputBytes[0..16]}
            $wanted=switch($control){ 'same'{3};'cross'{2};default{1} }
            $si=[Diagnostics.ProcessStartInfo]::new($helper)
            $si.WorkingDirectory=$sole;$si.UseShellExecute=$false
            $si.RedirectStandardInput=$true;$si.RedirectStandardOutput=$true;$si.RedirectStandardError=$true
            foreach($n in @('GITHUB_ENV','GITHUB_OUTPUT','GITHUB_TOKEN','GH_TOKEN','ACTIONS_RUNTIME_TOKEN','ACTIONS_ID_TOKEN_REQUEST_TOKEN','ACTIONS_ID_TOKEN_REQUEST_URL')){
                [void]$si.Environment.Remove($n)
            }
            $proc=[Diagnostics.Process]::Start($si)
            $read=$null
            try {
                $read=[IO.MemoryStream]::new()
                $stdout=$proc.StandardOutput.BaseStream.CopyToAsync($read)
                $stderr=$proc.StandardError.ReadToEndAsync()
                $send=$proc.StandardInput.BaseStream.WriteAsync($inputBytes,0,$inputBytes.Length)
                Require ($send.Wait(5000)) 'Owned helper direct write timeout'
                $proc.StandardInput.Close()
                Require ($proc.WaitForExit(8000) -and $stdout.Wait(1000) -and $stderr.Wait(1000)) 'Owned helper direct timeout'
                $reply=$read.ToArray()
                Require ($proc.ExitCode -eq 0 -and $stderr.Result.Length -eq 0 -and $reply.Length -eq 8 -and
                    [Text.Encoding]::ASCII.GetString($reply,0,4) -ceq 'TQR1' -and [BitConverter]::ToUInt32($reply,4) -eq $wanted) ("Same-key direct NativeAOT fixture denied expected control: "+$control)
            } finally {
                if(!$proc.HasExited){$proc.Kill();[void]$proc.WaitForExit(2000)}
                $proc.Dispose()
                if($null -ne $read){$read.Dispose()}
            }
        }
        Require ((Get-FileHash -LiteralPath $helper -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $before) 'Verified helper changed'
    } finally { $other.Dispose() }
    Write-Host 'TRENVOQ_OWNER_SAME_KEY_PRELINK_NATIVE_OK same_key_parse_only=true cross_denied=true truncated_denied=true'
    return Get-Item -LiteralPath $helper
}

try {
    Require (!(Test-Path -LiteralPath $install) -and !(Test-Path -LiteralPath $peer)) 'Refuse existing install or peer'
    foreach ($directory in @($moduleDir,$project,$wire,$profile,$drop)) { [void][IO.Directory]::CreateDirectory($directory) }
    Copy-Item -LiteralPath (Join-Path $root 'native/godot_modules/trenvoq_windows_managed_native') -Destination $module -Recurse
    $header=Join-Path $module 'release_trust.h'
    $sourceHeader=[IO.File]::ReadAllText($header)
    $pattern=[regex]'(?s)-----BEGIN PUBLIC KEY-----.*?-----END PUBLIC KEY-----'
    $keyAnchor=$pattern.Match($sourceHeader)
    Require ($pattern.Matches($sourceHeader).Count -eq 1 -and
        (($keyAnchor.Value -replace '\s','') -ceq ([IO.File]::ReadAllText((Join-Path $root 'update/release_public.pub')) -replace '\s',''))) 'Unexpected product signing anchor'
    Put $header ($pattern.Replace($sourceHeader,([Text.RegularExpressions.MatchEvaluator]{param($m) $key.ExportSubjectPublicKeyInfoPem().Trim()}),1))
    if($OwnedMainRollbackReviewFixture) {
        # No SCons/link of the app until exact native WFP source compiles,
        # wins the two readbacks and leaves both dynamic filters absent.
        $probeRoot=Join-Path $work 'tq-owned-wfp-preflight'
        [void][IO.Directory]::CreateDirectory($probeRoot)
        $probeExe=Join-Path $probeRoot 'owned-wfp-probe.exe'
        $dummy=Join-Path $probeRoot 'review-executable.exe'
        [IO.File]::Copy((Join-Path ([Environment]::SystemDirectory) 'where.exe'),$dummy)
        $gcc=(Get-Command 'g++.exe' -ErrorAction Stop).Source
        $probeSource=Join-Path $root 'tests/fixtures/windows_generation/review_owned_wfp_preflight.cpp'
        & $gcc '-std=c++17' '-municode' '-static' "-I$module" $probeSource '-lole32' '-o' $probeExe
        Require ($LASTEXITCODE -eq 0) 'Exact WFP Windows preflight compile failed'
        & $probeExe ('\\?\'+$dummy)
        Require ($LASTEXITCODE -eq 0) 'Dynamic exact-image WFP v4/v6 or no-lasting-rule preflight failed'
    }
    [IO.File]::AppendAllText((Join-Path $module 'SCsub'),([Environment]::NewLine + 'env_modules.Append(CPPDEFINES=["TRENVOQ_NATIVE_BOOTSTRAP_MATERIALIZE_FIXTURE_ENABLED"])' + [Environment]::NewLine),$utf8)
    if($OwnedStageReviewFixture) {
        [IO.File]::AppendAllText((Join-Path $module 'SCsub'),('env_modules.Append(CPPDEFINES=["TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN"])'+[Environment]::NewLine),$utf8)
    }
    if($OwnedMainRollbackReviewFixture) {
        [IO.File]::AppendAllText((Join-Path $module 'SCsub'),('env_modules.Append(CPPDEFINES=["TRENVOQ_NATIVE_REVIEW_MAIN_CANDIDATE_ENABLED","TRENVOQ_NATIVE_REVIEW_WFP_ISOLATION"])'+[Environment]::NewLine),$utf8)
    }
    if($RetainedBootstrapReviewFixture) {
        [IO.File]::AppendAllText((Join-Path $module 'SCsub'),('env_modules.Append(CPPDEFINES=["TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF"])'+[Environment]::NewLine),$utf8)
        $proofBuild=Join-Path $runner ('tq-v3-helper-'+[Guid]::NewGuid().ToString('N'))
        $proofPublic=[Convert]::ToBase64String($key.ExportSubjectPublicKeyInfo())
        $proofHelper=Build-RetainedFixtureHelper $root $proofBuild $proofPublic
    }
    $register=Join-Path $module 'register_types.cpp'
    $text=[IO.File]::ReadAllText($register)
    $text=New-ReviewRegistrationOverlay $text ([bool]$SameKeyOwnedResumeFixture)
    if($SameKeyOwnedResumeFixture) {
        $rows=@(
            @{path='AuroraFox.exe';size=37;sha256=('a'*64)},@{path='api/install_api.ps1';size=8;sha256=('b'*64)},
            @{path='computer/install_computer.ps1';size=9;sha256=('c'*64)}
        )
        $blobs=@{}
        foreach($row in $rows) {
            $leaf='tq-v2-'+$row.sha256+'.part-000'
            $blobs[$row.sha256]=@{release_ref='v1.5.0.9';parts=@(
                @{name=$leaf;size=$row.size;sha256=$row.sha256;url=('https://github.com/Treninem/AI/releases/download/v1.5.0.9/'+$leaf)}
            )}
        }
        $joinedTarget=$utf8.GetBytes((@{schema_version=2;channel='stable';version='1.5.0.9';windows_managed=@{
            schema='trenvoq.windows.managed.v2';layout='trenvoq.windows.managed-core.v1';target_version='1.5.0.9';
            target_commit=('7'*40);min_compatible_version='1.5.0.5';managed_files=$rows;blobs=$blobs
        }}|ConvertTo-Json -Compress -Depth 10))
        $externalCustody=Join-Path $root "tests/fixtures/windows_generation/external_custody/Invoke-ExternalCustodyFixture.ps1"
        $proofB64=[Convert]::ToBase64String($joinedTarget)
        if($proofB64.Length -gt 16384){throw "External fixture metadata command exceeds bound"}
        & (Join-Path $PSHOME "pwsh.exe") -NoLogo -NoProfile -File $externalCustody -SourceRoot $root -ExpectedReviewCommit $env:GITHUB_SHA -ExpectedSdk "10.0.405" -ManagedTargetBase64 $proofB64
        Require ($LASTEXITCODE -eq 0) "External fixture isolated proof process failed"
        $helper=New-OwnedResumeHelper $work $root $key $joinedTarget
        $HelperSha=(Get-FileHash -LiteralPath $helper.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    Put $register $text

    # Compile the actual PE resource writer and its production internal
    # reader into one unit, *before* any SCons work. Reference to a separate
    # assembly would not make the reader's internal type/method accessible.
    $nativeFiles=@(
        'windows_generation_signed_inventory.cs','windows_generation_staged_admission.cs',
        'windows_generation_trial_containment.cs','windows_generation_inert_preflight.cs',
        'windows_generation_pending_journal.cs','windows_generation_transfer_selection.cs',
        'windows_managed_cache_storage.cs','windows_managed_cache_session.cs',
        'windows_generation_materialize_stage.cs','windows_generation_sibling_preparation.cs',
        'windows_generation_preparation_layout.cs','windows_generation_external_stage_pipeline.cs',
        'windows_generation_external_inert.cs','windows_managed_dispatcher_owner.cs',
        'windows_generation_preparation_dispatcher.cs','windows_generation_embedded_dispatcher_provision.cs'
    )
    $rcSources=@($nativeFiles | ForEach-Object { Join-Path (Join-Path $root 'update/native') $_ })
    $rcSources+=Join-Path $root 'tests/fixtures/windows_generation_static_rcdata_fixture.cs'
    foreach($entry in $rcSources) { Require (Test-Path -LiteralPath $entry -PathType Leaf) 'Missing exact resource fixture source' }
    if($SameKeyOwnedResumeFixture) {
        $tempParser=Join-Path $work 'same-key-native/windows_generation_signed_inventory.cs'
        $rcSources=@($rcSources | ForEach-Object {
            if([IO.Path]::GetFileName($_) -ceq 'windows_generation_signed_inventory.cs'){$tempParser}else{$_}
        })
        $rcSources+=Join-Path $root 'tests/fixtures/windows_generation_external_dispatcher_fixture.cs'
        $rcSources+=Join-Path $root 'tests/fixtures/windows_generation_embedded_dispatcher_provision_fixture.cs'
        $rcSources+=Join-Path $root 'tests/fixtures/windows_owner_joined_prestage.cs'
    }
    Add-Type -Path $rcSources
    if($RetainedBootstrapReviewFixture) {
        Assert-RetainedFixturePackagingContract (Join-Path $root 'tests/fixtures/windows_generation/RetainedBootstrapFixturePacking.ps1') $work
    }
    $writerType=[Trenvoq.Tests.StaticBridgeResourceFixture]
    $readerType=$writerType.Assembly.GetType('Trenvoq.Update.Native.WindowsGenerationStagedAdmission+SiblingPreparation+PreparedLayout',$true)
    Require ($readerType.Assembly -eq $writerType.Assembly -and $null -ne $readerType.GetMethod(
        'ReadOwnedDispatcherResource',[Reflection.BindingFlags]'Static,NonPublic')) 'Production RCDATA reader is not in the exact fixture unit'
    $helperBytes=[Trenvoq.Tests.StaticBridgeResourceFixture]::ReadPinnedHelper($helper.FullName,$HelperSha)
    # The official archive SHA was pinned by the job. Probe numeric RCDATA and
    # native VERSIONINFO on a throwaway copy of that PE, not on the editor or
    # on a production/cached build. This runs the actual internal reader.
    Require ($editor.EndsWith('_console.exe',[StringComparison]::OrdinalIgnoreCase)) 'Expected pinned official console editor'
    $stockEditor=$editor.Substring(0,$editor.Length-12)+'.exe'
    Require (Test-Path -LiteralPath $stockEditor -PathType Leaf) 'Missing matching pinned official editor PE'
    $preflightFolder=Join-Path $work 'rcdata-preflight'
    [void][IO.Directory]::CreateDirectory($preflightFolder)
    $preflightImage=Join-Path $preflightFolder 'fixture-static-debug.exe'
    [IO.File]::Copy($stockEditor,$preflightImage)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($preflightImage,$helperBytes,$HelperSha)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::AssertExactResourceAndVersion($preflightImage,$helperBytes.Length,$HelperSha)
    Require ($null -ne [IO.FileSystemAclExtensions].GetMethod('Create',[Type[]]@(
        [IO.DirectoryInfo],[Security.AccessControl.DirectorySecurity]
    ))) 'Protected directory creation API unavailable'
    Write-Output 'TRENVOQ_WINDOWS_RCDATA_PREFLIGHT_OK same_assembly=true actual_reader=true native_version=1.5.0.5 exact_helper=true before_link=true'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures/windows_owned_bootstrap_native_probe.gd') -Destination (Join-Path $project 'probe.gd')
    Put (Join-Path $project 'project.godot') @'
config_version=5
[application]
config/name="TQOwnedBootstrapNativeFixture"
run/main_scene="res://main.tscn"
[editor]
import/use_multiple_threads=false
[rendering]
renderer/rendering_method="gl_compatibility"
'@
    . (Join-Path $PSScriptRoot 'windows_bounded_process.ps1')
    $quote=[char]34
    $projectArgs=@('--headless','--path',($quote+$project+$quote))
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--check-only','--script','res://probe.gd')) -Phase 'combined-owned-bootstrap-parse' -TimeoutSeconds 60
    Require ($code -eq 0) 'Owned fixture GDScript preflight failed'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures/windows_owned_scanner_oracle_probe.gd') -Destination (Join-Path $project 'scanner_oracle.gd')
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--script','res://scanner_oracle.gd')) -Phase 'combined-owned-scanner-oracle' -TimeoutSeconds 60 -FailureLogDirectory $work
    Require ($code -eq 0) 'Owned fixture scanner positives and negatives failed'
    Push-Location $source
    try {
        $nativeBuild=@('platform=windows','arch=x86_64','target=template_debug','d3d12=no',"custom_modules=$moduleDir",'-j4')
        # Generate the known pinned Godot headers before compiling the exact
        # three fixture-bearing translation units, without building any renderer.
        $headers=@('core/version_generated.gen.h','core/object/gdvirtual.gen.h',
            'core/profiling/profiling.gen.h','core/extension/gdextension_interface.gen.h',
            'core/extension/gdextension_interface_dump.gen.h','core/extension/ext_wrappers.gen.h',
            'core/disabled_classes.gen.h','modules/modules_enabled.gen.h')
        & $py -m SCons @nativeBuild @headers
        if($LASTEXITCODE -ne 0){throw 'Pinned native generated header preflight failed'}
        $objects=@(@('managed_inventory','register_types','release_trust') | ForEach-Object {
            "bin/obj/external/trenvoq_windows_managed_native/$($_).windows.template_debug.x86_64.o"
        })
        & $py -m SCons @nativeBuild @objects
        if($LASTEXITCODE -ne 0 -or @($objects | Where-Object { !(Test-Path -LiteralPath $_ -PathType Leaf) }).Count -ne 0){
            throw 'Exact fixture-bearing native objects did not compile'
        }
        Write-Output 'TRENVOQ_WINDOWS_FIXTURE_OBJECT_PREFLIGHT_OK godot=a13da4feb windows_x64=true module_units=3 no_link=true'
        & $py -m SCons @nativeBuild
        if($LASTEXITCODE -ne 0){throw 'Static native Windows compile failed'}
    } finally { Pop-Location }
    $template=Join-Path $source 'bin/godot.windows.template_debug.x86_64.exe'
    Require (Test-Path -LiteralPath $template -PathType Leaf) 'Missing exact static template'
    $templateCopy=Join-Path $drop 'fixture-static-debug.exe'
    [IO.File]::Copy($template,$templateCopy)
    [Trenvoq.Tests.StaticBridgeResourceFixture]::EmbedBeforeExport($templateCopy,$helperBytes,$HelperSha)

    Put (Join-Path $project 'main.tscn') @'
[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://probe.gd" id="1"]
[node name="Probe" type="Node"]
script=ExtResource("1")
'@
    $preset=@'
[preset.0]
name="Fixture"
platform="Windows Desktop"
runnable=true
custom_features="trenvoq_owned_bootstrap_fixture"
export_filter="all_resources"
include_filter=""
exclude_filter=""
[preset.0.options]
custom_template/debug="@TEMPLATE@"
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
application/modify_resources=false
'@
    if($SameKeyOwnedResumeFixture) {
        $preset=$preset.Replace('custom_features="trenvoq_owned_bootstrap_fixture"', 'custom_features="trenvoq_owned_bootstrap_fixture,trenvoq_owned_resume_fixture"')
    }
    Put (Join-Path $project 'export_presets.cfg') ($preset.Replace('@TEMPLATE@',$templateCopy.Replace('\','/')))
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--import')) -Phase 'combined-owned-bootstrap-import' -TimeoutSeconds 180
    Require ($code -eq 0) 'Owned fixture import failed'
    $exe=Join-Path $drop 'AuroraFox.exe'
    $code=Invoke-AuroraBoundedProcess -FilePath $editor -ArgumentList ($projectArgs+@('--export-debug','Fixture',($quote+$exe+$quote))) -Phase 'combined-owned-bootstrap-export' -TimeoutSeconds 180
    Require ($code -eq 0 -and (Test-Path -LiteralPath $exe -PathType Leaf)) 'Owned fixture export failed'
    [Trenvoq.Tests.StaticBridgeResourceFixture]::AssertExactResourceAndVersion($exe,$helperBytes.Length,$HelperSha)
    $imageSha=(Get-FileHash -LiteralPath $exe).Hash.ToLowerInvariant()
    # Full authenticated test manifest; no locator or transport authority goes to native C++.
    $target=$utf8.GetBytes((@{schema_version=2;channel='stable';version='1.5.0.9';windows_managed=@{
        schema='trenvoq.windows.managed.v2';layout='trenvoq.windows.managed-core.v1';target_version='1.5.0.9';
        target_commit=('a'*40);min_compatible_version='1.5.0.5';managed_files=@(
            @{path='AuroraFox.exe';size=1;sha256=('a'*64)},@{path='api/install_api.ps1';size=1;sha256=('a'*64)},@{path='computer/install_computer.ps1';size=1;sha256=('a'*64)}
        );blobs=@{('a'*64)=@{}}
    }}|ConvertTo-Json -Compress -Depth 10))
    if($SameKeyOwnedResumeFixture){$target=$joinedTarget}
    if($OwnedMainRollbackReviewFixture) {
        . (Join-Path $PSScriptRoot 'fixtures/windows_generation/export_owned_main_review_candidate.ps1')
        $candidate=Export-ExactOwnedMainCandidate $root $work $editor $template $env:GITHUB_SHA
        $candidateOut=Join-Path $work 'owned-review-input'
        $ancillary=Join-Path $work 'owned-review-base-aux'
        foreach($leaf in @('api','computer')) { [void][IO.Directory]::CreateDirectory((Join-Path $ancillary $leaf)) }
        Put (Join-Path $ancillary 'api/install_api.ps1') '# exact owned review reusable API sentinel'
        Put (Join-Path $ancillary 'computer/install_computer.ps1') '# exact owned review reusable Computer sentinel'
        $fixtureNonce=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
        $writer=Join-Path $PSScriptRoot 'fixtures/windows_generation/review_owned_candidate_producer.py'
        & $py $writer --owner $exe --candidate $candidate --aux $ancillary --commit $env:GITHUB_SHA --nonce $fixtureNonce --output $candidateOut
        Require ($LASTEXITCODE -eq 0) 'Exact disposable candidate producer failed'
        $target=[IO.File]::ReadAllBytes((Join-Path $candidateOut 'target.json'))
        $fixtureTicket=[IO.File]::ReadAllBytes((Join-Path $candidateOut 'ticket.json'))
        [IO.File]::WriteAllBytes((Join-Path $wire 'candidate.exe'),[IO.File]::ReadAllBytes($candidate))
        $fixtureSignature=[byte[]](SignFixture $fixtureTicket)
        $deadNonce=[Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
        Require ($fixtureNonce -cne $deadNonce) 'Repeated private trial nonce'
        $deadOut=Join-Path $work 'owned-review-dead-input'
        & $py $writer --owner $exe --candidate $candidate --aux $ancillary --commit $env:GITHUB_SHA --nonce $deadNonce --output $deadOut
        Require ($LASTEXITCODE -eq 0) 'Exact disposable negative ticket producer failed'
        Require ((Get-FileHash -LiteralPath (Join-Path $deadOut 'target.json')).Hash -ceq
            (Get-FileHash -LiteralPath (Join-Path $candidateOut 'target.json')).Hash) 'Negative ticket changed immutable release bytes'
        $deadTicket=[IO.File]::ReadAllBytes((Join-Path $deadOut 'ticket.json'))
        $deadSignature=[byte[]](SignFixture $deadTicket)
    }
    $targetHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($target)).ToLowerInvariant()
    $meta=@{schema='trenvoq.windows.dispatcher.bundle.v2';channel='stable';bridge_version='1.5.0.5';bridge_sha256=$imageSha;
        target_version='1.5.0.9';target_manifest_sha256=$targetHash;
        helper=@{path='TrenvoqManagedDispatcher.exe';size=$helperBytes.Length;sha256=$HelperSha}}
    $bundle=$utf8.GetBytes(($meta|ConvertTo-Json -Compress -Depth 6))
    $meta.bridge_sha256='0'*64
    $wrong=$utf8.GetBytes(($meta|ConvertTo-Json -Compress -Depth 6))
    [IO.File]::WriteAllBytes((Join-Path $wire 'target.json'),$target)
    [IO.File]::WriteAllBytes((Join-Path $wire 'target.sig'),(SignFixture $target))
    [IO.File]::WriteAllBytes((Join-Path $wire 'bundle.json'),$bundle)
    [IO.File]::WriteAllBytes((Join-Path $wire 'bundle.sig'),(SignFixture $bundle))
    [IO.File]::WriteAllBytes((Join-Path $wire 'wrong-bundle.json'),$wrong)
    [IO.File]::WriteAllBytes((Join-Path $wire 'wrong-bundle.sig'),(SignFixture $wrong))

    function Remove-ExactOwnedReviewCase {
        if($joinedWorkspace) {
            # Only the VM-owned workspace just allocated and returned by native
            # setup. Reject links and unsafe shapes before deleting anything.
            Require ((Split-Path -Parent $joinedWorkspace) -ceq $peer -and
                (Split-Path -Leaf $joinedWorkspace) -cmatch '^tq-prep-[0-9a-f]{64}$') 'Refuse cleanup outside owned workspace'
            $todo=[Collections.Generic.Queue[string]]::new()
            $known=[Collections.Generic.List[object]]::new()
            $todo.Enqueue($joinedWorkspace)
            while($todo.Count) {
                $next=$todo.Dequeue()
                foreach($item in (Get-ChildItem -LiteralPath $next -Force)) {
                    Require ($known.Count -lt $(if($OwnedMainRollbackReviewFixture){512}else{64}) -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Refuse unsafe workspace cleanup'
                    $known.Add($item)
                    if($item.PSIsContainer){$todo.Enqueue($item.FullName)}
                }
            }
            for($i=$known.Count-1;$i -ge 0;$i--) {
                $item=$known[$i]
                if($item.PSIsContainer){[IO.Directory]::Delete($item.FullName,$false)}else{[IO.File]::Delete($item.FullName)}
            }
            [IO.Directory]::Delete($joinedWorkspace,$false)
        }
        if($madePeer) { [IO.Directory]::Delete($peer,$false) }
        if($madeInstall) {
            if(Test-Path -LiteralPath $installed) { [IO.File]::Delete($installed) }
            if($OwnedMainRollbackReviewFixture) {
                foreach($known in @('api/install_api.ps1','computer/install_computer.ps1')) {
                    $ownedFile=Join-Path $install $known
                    if(Test-Path -LiteralPath $ownedFile -PathType Leaf){ [IO.File]::Delete($ownedFile) }
                }
            }
            foreach($d in @('api','computer')) { $path=Join-Path $install $d; if(Test-Path -LiteralPath $path) { [IO.Directory]::Delete($path,$false) } }
            [IO.Directory]::Delete($install,$false)
        }
    }
    if (!(Test-Path -LiteralPath $programs)) { [void][IO.Directory]::CreateDirectory($programs); $madePrograms=$true }
    if($SameKeyOwnedResumeFixture) {
        $bridge=$utf8.GetBytes((@{version='1.5.0.5';channel='stable';windows_components=@{descriptor=@{
            schema='trenvoq.windows.components.v1';base_version='1.5.0.4';target_version='1.5.0.5';
            files=@(@{path='AuroraFox.exe';size=([IO.FileInfo]::new($exe).Length);sha256=$imageSha})
        }}}|ConvertTo-Json -Compress -Depth 10))
        $bridgeSig=SignFixture $bridge
        $targetSig=SignFixture $target
        $bundleSig=SignFixture $bundle
        [IO.File]::WriteAllBytes((Join-Path $wire 'bridge.json'),$bridge)
        [IO.File]::WriteAllBytes((Join-Path $wire 'bridge.sig'),$bridgeSig)
    }
    if($RetainedBootstrapReviewFixture) {
        $retained=Export-RetainedFixtureWire $work $editor $template $proofHelper $target $key (
            Join-Path $root 'tests/fixtures/windows_generation/retained_cache_fixture_probe.gd')
    }
    if($OwnedMainRollbackReviewFixture) { $key.Dispose() } # both immutable trial tickets were signed before either process.
    $cases=if($OwnedMainRollbackReviewFixture){@('dead_first','commit_rollback')}else{@('baseline')}
    $priorWorkspace=$null
    foreach($case in $cases) {
    $deadFirst=$case -ceq 'dead_first'
    if($OwnedMainRollbackReviewFixture) {
        $caseNonce=if($deadFirst){$deadNonce}else{$fixtureNonce}
        $caseTicket=if($deadFirst){$deadTicket}else{$fixtureTicket}
        $caseSignature=if($deadFirst){$deadSignature}else{$fixtureSignature}
        [IO.File]::WriteAllBytes((Join-Path $wire 'candidate-ticket.json'),$caseTicket)
        [IO.File]::WriteAllBytes((Join-Path $wire 'candidate-ticket.sig'),$caseSignature)
        $profile=Join-Path $work ('owned-case-profile-'+$case)
        [void][IO.Directory]::CreateDirectory($profile)
    }
    Require (!(Test-Path -LiteralPath $install) -and !(Test-Path -LiteralPath $peer)) 'Pre-existing state appeared'
    [void][IO.Directory]::CreateDirectory($install)
    $madeInstall=$true
    foreach($d in @('api','computer')) { [void][IO.Directory]::CreateDirectory((Join-Path $install $d)) }
    [IO.File]::Copy($exe,$installed)
    if($OwnedMainRollbackReviewFixture) {
        foreach($file in @('api/install_api.ps1','computer/install_computer.ps1')) {
            [IO.File]::Copy((Join-Path $ancillary $file),(Join-Path $install $file))
        }
    }
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm("O:$($sid)D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;$sid)")
    [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($peer),$acl)
    $madePeer=$true
    if($SameKeyOwnedResumeFixture) {
        $joinedWorkspace=[TrenvoqExternalDispatcherFixture]::PrepareExactOwnedAppForResume(
            $install,$peer,$bridge,$bridgeSig,$target,$targetSig,$bundle,$bundleSig)
        Require ((Split-Path -Parent $joinedWorkspace) -ceq $peer -and
            (Split-Path -Leaf $joinedWorkspace) -cmatch '^tq-prep-[0-9a-f]{64}$') 'Unexpected stage path returned'
        Require ($joinedWorkspace -cne $priorWorkspace) 'First-switch trials did not receive independent native namespace'
        $reviewStore=Join-Path $joinedWorkspace '.tq-generations'
        if($OwnedMainRollbackReviewFixture) {
            $scratch=Join-Path $joinedWorkspace ('tq-review-main-'+$caseNonce.Substring(0,32))
            Require (!(Test-Path -LiteralPath $scratch)) 'Refuse existing disposed Main profile namespace'
            [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($scratch),$acl)
        }
        if($OwnedStageReviewFixture) { $priorSlots=@(Get-ChildItem -LiteralPath $reviewStore -Force -Name | Sort-Object) }
        $leasePath=Join-Path $joinedWorkspace 'owner.lease'
        $lease=[IO.File]::Open($leasePath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $lease.Dispose() # Setup owner really released its own lease.
    }
    $env:APPDATA=$profile
    $env:TRENVOQ_NATIVE_PROOF_WIRE=$wire
    $psi=[Diagnostics.ProcessStartInfo]::new($installed)
    $psi.WorkingDirectory=$drop
    $psi.UseShellExecute=$false
    foreach($item in @('--headless','--log-file',$log)) { $psi.ArgumentList.Add($item) }
    foreach($n in @('GITHUB_ENV','GITHUB_OUTPUT','GITHUB_TOKEN','GH_TOKEN','ACTIONS_RUNTIME_TOKEN','ACTIONS_ID_TOKEN_REQUEST_TOKEN','ACTIONS_ID_TOKEN_REQUEST_URL')){
        [void]$psi.Environment.Remove($n)
    }
    if($SameKeyOwnedResumeFixture) {
        $modes=if($deadFirst){@('released_dead')}else{@('busy','released')}
        foreach($mode in $modes) {
            if(Test-Path -LiteralPath $log){[IO.File]::Delete($log)}
            Require ((Get-FileHash -LiteralPath $installed -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $imageSha) 'App executable changed before native test'
            $psi.Environment['TRENVOQ_OWNED_RESUME_MODE']=$mode
            if($OwnedMainRollbackReviewFixture){ $psi.Environment['TRENVOQ_OWNED_MAIN_REVIEW']='1' }
            else { [void]$psi.Environment.Remove('TRENVOQ_OWNED_MAIN_REVIEW') }
            if($OwnedStageReviewFixture){ $psi.Environment['TRENVOQ_OWNED_STAGE_REVIEW']='1' }
            else { [void]$psi.Environment.Remove('TRENVOQ_OWNED_STAGE_REVIEW') }
            $blocker=$null
            try {
                if($mode -ceq 'busy'){$blocker=[IO.File]::Open($leasePath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
                $child=[Diagnostics.Process]::Start($psi)
                Require ($child.WaitForExit(45000)) 'Owned resumed Windows fixture exceeded deadline'
                $needle=if($mode -ceq 'busy'){'TRENVOQ_WINDOWS_APP_OWNED_RESUME_BUSY_DENIED spawned=0 resumed=0 invalid_evidence_denied=true'}
                        elseif($deadFirst){'TRENVOQ_WINDOWS_APP_OWNED_DEAD_BEFORE_FIRST_SWITCH_OK live_exact_main_observed=true stopped_exact_child=true private_pointer_unchanged=true active=false ready=false'}
                        elseif($OwnedMainRollbackReviewFixture){'TRENVOQ_WINDOWS_APP_OWNED_MAIN_ROLLBACK_OK live_exact_main=true private_pointer_restored=true active=false ready=false'}
                        elseif($OwnedStageReviewFixture){'TRENVOQ_WINDOWS_APP_OWNED_STAGE_REVIEW_CLOSED spawned=1 resumed=1 invalid_evidence_denied=true active=false ready=false'}
                        else{'TRENVOQ_WINDOWS_APP_OWNED_RESUME_PARSED_ONLY spawned=1 resumed=1 invalid_evidence_denied=true activation=false ready=false'}
                if(Test-Path -LiteralPath $log){Get-Content -LiteralPath $log}
                Require ($child.ExitCode -eq 0 -and (Test-Path -LiteralPath $log) -and
                    (Select-String -Quiet -SimpleMatch -LiteralPath $log $needle)) ('Owned resumed fixture failed: '+$mode)
                $child.Dispose();$child=$null
            } finally { if($null -ne $blocker){$blocker.Dispose()} }
            $lease=[IO.File]::Open($leasePath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
            $lease.Dispose() # The app left no owned updater handle alive.
        }
        if($OwnedStageReviewFixture) {
            $afterSlots=@(Get-ChildItem -LiteralPath $reviewStore -Force -Name | Sort-Object)
            if($OwnedMainRollbackReviewFixture) {
                $difference=@(Compare-Object @($priorSlots+@('prior-sentinel')) @($afterSlots+@('prior-sentinel')))
                Require ($difference.Count -eq 1 -and $difference[0].SideIndicator -ceq '=>' -and
                    $difference[0].InputObject -cmatch '^generation-[0-9]{16}$') 'Expected exactly one private canonical, never active, review slot'
                $sealed=Join-Path $reviewStore $difference[0].InputObject
                Require ((Get-FileHash -LiteralPath (Join-Path $sealed 'AuroraFox.exe')).Hash -ceq
                    (Get-FileHash -LiteralPath $candidate).Hash) 'Canonical candidate bytes changed'
                foreach($file in @('api/install_api.ps1','computer/install_computer.ps1')) {
                    Require ((Get-FileHash -LiteralPath (Join-Path $sealed $file)).Hash -ceq
                        (Get-FileHash -LiteralPath (Join-Path $ancillary $file)).Hash) 'Reusable staged auxiliary bytes changed'
                }
                if($deadFirst) {
                    $pointerDir=Join-Path $joinedWorkspace ('tq-main-scratch-'+$caseNonce.Substring(0,32)+'-pointer')
                    $pointerInfo=Get-Item -LiteralPath $pointerDir
                    Require ($pointerInfo.PSIsContainer -and -not ($pointerInfo.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected negative pointer directory'
                    $contents=@(Get-ChildItem -LiteralPath $pointerDir -Force)
                    Require ($contents.Count -eq 1 -and $contents[0].Name -ceq 'fixture-current' -and
                        -not $contents[0].PSIsContainer -and $contents[0].Length -le 256 -and
                        -not ($contents[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Stopped-before-switch left a pointer write'
                    Require ([IO.File]::ReadAllText($contents[0].FullName) -ceq ("TQFX_CURRENT_V1 previous "+$imageSha+"`n")) 'Stopped-before-switch changed previous pointer bytes'
                    Write-Host 'TRENVOQ_WINDOWS_DEAD_FIRST_PRIVATE_POINTER_INSPECTED only_previous=true no_temp=true'
                }
            } else {
                Require (($priorSlots -join '|') -ceq ($afterSlots -join '|')) 'Owned helper left a new quarantine slot'
            }
        }
        $installedHelper=Join-Path $joinedWorkspace '.tq-dispatcher/TrenvoqManagedDispatcher.exe'
        Require ((Get-FileHash -LiteralPath $installedHelper -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $HelperSha -and
            !(Test-Path -LiteralPath (Join-Path $joinedWorkspace 'active')) -and
            !(Test-Path -LiteralPath (Join-Path $joinedWorkspace '.tq-generations/pending.v2')) -and
            @(Get-ChildItem -LiteralPath (Join-Path $joinedWorkspace '.tq-dispatcher-scratch') -Force).Count -eq 0) 'Joined fixture changed staged helper, wrote a pointer or left scratch state'
    } else {
    $child=[Diagnostics.Process]::Start($psi)
    Require ($child.WaitForExit(45000)) 'Owned Windows fixture exceeded deadline'
    if(Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log }
    Require ($child.ExitCode -eq 0 -and (Test-Path -LiteralPath $log) -and
        (Select-String -Quiet -SimpleMatch -LiteralPath $log 'TRENVOQ_WINDOWS_OWNED_BOOTSTRAP_COMBINED_OK exact_05=true scanner=true protected_materialization=true signed_target=true helper_started=false ready=false')) 'Native positive/negative fixture failed'
    Require (@(Get-ChildItem -LiteralPath $peer -Force).Count -eq 0) 'Materializer left contents in fixture peer'
    }
    Require ((Get-FileHash -LiteralPath $installed).Hash.ToLowerInvariant() -ceq $imageSha) 'Installed fixture image changed'
    Require (@(& git -C $root status --porcelain).Count -eq 0) 'Repository changed during test'
    $priorWorkspace=$joinedWorkspace
    Remove-ExactOwnedReviewCase
    $joinedWorkspace=$null; $madePeer=$false; $madeInstall=$false
    }
    if($RetainedBootstrapReviewFixture) {
        # Existing two rollback trials and their cleanup have completed. The
        # exact fixed Known Folder names are recreated with new identities;
        # prior private workspace, export and profile never get reused.
        Require (!(Test-Path -LiteralPath $install) -and !(Test-Path -LiteralPath $peer)) 'Historical fixture namespace still present'
        [void][IO.Directory]::CreateDirectory($install); $madeInstall=$true
        [IO.File]::Copy($retained.Bridge,$installed)
        foreach($leaf in @('api','computer')) {
            [void][IO.Directory]::CreateDirectory((Join-Path $install $leaf))
        }
        foreach($file in @('api/install_api.ps1','computer/install_computer.ps1')) {
            [IO.File]::Copy((Join-Path $ancillary $file),(Join-Path $install $file))
        }
        [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($peer),$acl)
        $madePeer=$true
        $data=@(foreach($name in @('bridge.json','bridge.sig','target.json','target.sig','bundle-setup-v2.json','bundle-setup-v2.sig')){
            ,([IO.File]::ReadAllBytes((Join-Path $retained.Wire $name)))
        })
        Require ($data.Count -eq 6) 'Expected exact setup envelope slots'
        $reservation=[TrenvoqExternalDispatcherFixture]::PrepareExactOwnedRetainedReservation(
            $install,$peer,$data[0],$data[1],$data[2],$data[3],$data[4],$data[5])
        $joinedWorkspace=$reservation.Workspace
        Require ((Split-Path -Parent $joinedWorkspace) -ceq $peer -and
            (Split-Path -Leaf $joinedWorkspace) -cmatch '^tq-prep-[0-9a-f]{64}$' -and
            $joinedWorkspace -cne $priorWorkspace) 'Proof reused a historical workspace'
        $leasePath=Join-Path $joinedWorkspace 'owner.lease'
        $retainedHelper=Join-Path $joinedWorkspace '.tq-dispatcher/TrenvoqManagedDispatcher.exe'
        $scratchDir=Join-Path $joinedWorkspace '.tq-dispatcher-scratch'
        $generationStore=Join-Path $joinedWorkspace '.tq-generations'
        $checkRetained={
            $expected=@('.tq-dispatcher','.tq-dispatcher-scratch','.tq-generations','managed-cache','owner.lease')
            $rootRows=@(Get-ChildItem -LiteralPath $joinedWorkspace -Force)
            Require ($rootRows.Count -eq $expected.Count -and @($rootRows | Where-Object {
                $_.Name -cnotin $expected -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    ($_.PSIsContainer -eq ($_.Name -ceq 'owner.lease'))
            }).Count -eq 0) 'Retained setup root shape changed (active/foreign objects prohibited)'
            $generationRows=@(Get-ChildItem -LiteralPath $generationStore -Force)
            Require ($generationRows.Count -eq 1 -and $generationRows[0].Name -ceq $reservation.Name -and
                $generationRows[0].PSIsContainer -and -not ($generationRows[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected generation entries or pending record'
            $reservation.VerifyExactEmptySlot()
            Require (@(Get-ChildItem -LiteralPath $scratchDir -Force).Count -eq 0) 'Retained dispatcher scratch is not empty'
            Require (@(Get-ChildItem -LiteralPath (Join-Path $joinedWorkspace 'managed-cache') -Force).Count -eq 0) 'Retained managed cache is not empty'
            $helpers=@(Get-ChildItem -LiteralPath (Join-Path $joinedWorkspace '.tq-dispatcher') -Force)
            Require ($helpers.Count -eq 1 -and $helpers[0].Name -ceq 'TrenvoqManagedDispatcher.exe' -and !$helpers[0].PSIsContainer -and
                !($helpers[0].Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Retained helper directory shape changed'
            $bridgeItem=Get-Item -LiteralPath $installed
            Require (!$bridgeItem.PSIsContainer -and !($bridgeItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Retained installed bridge path changed'
            Require ((Get-FileHash -LiteralPath $installed -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $retained.BridgeSha) 'Retained installed bridge hash changed'
            Require ((Get-FileHash -LiteralPath $retainedHelper -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $retained.HelperSha) 'Retained helper hash changed'
        }
        & $checkRetained
        foreach($mode in @('busy','success')) {
            $proofLog=Join-Path $retained.Area ('proof-'+$mode+'.log')
            $proofProfile=Join-Path $retained.Area ('profile-'+$mode)
            [void][IO.Directory]::CreateDirectory($proofProfile)
            $proc=[Diagnostics.ProcessStartInfo]::new($installed)
            $proc.WorkingDirectory=$retained.Area
            $proc.UseShellExecute=$false
            foreach($item in @('--headless','--log-file',$proofLog)){ $proc.ArgumentList.Add($item) }
            foreach($name in @('GITHUB_ENV','GITHUB_OUTPUT','GITHUB_TOKEN','GH_TOKEN','ACTIONS_RUNTIME_TOKEN','ACTIONS_ID_TOKEN_REQUEST_TOKEN',
                'ACTIONS_ID_TOKEN_REQUEST_URL','TRENVOQ_OWNED_RESUME_MODE','TRENVOQ_OWNED_MAIN_REVIEW','TRENVOQ_OWNED_STAGE_REVIEW')){
                [void]$proc.Environment.Remove($name)
            }
            $proc.Environment['APPDATA']=$proofProfile
            $proc.Environment['TRENVOQ_NATIVE_PROOF_WIRE']=$retained.Wire
            $proc.Environment['TRENVOQ_RETAINED_PROOF_EXPECT']=$mode
            $blocker=$null
            try {
                if($mode -ceq 'busy'){$blocker=[IO.File]::Open($leasePath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
                $child=[Diagnostics.Process]::Start($proc)
                Require ($child.WaitForExit(30000)) 'Retained proof controller exceeded deadline'
                if(Test-Path -LiteralPath $proofLog){Get-Content -LiteralPath $proofLog}
                $accepted=if($mode -ceq 'success'){'true'}else{'false'}
                Require ($child.ExitCode -eq 0 -and (Test-Path -LiteralPath $proofLog) -and
                    (Select-String -Quiet -SimpleMatch -LiteralPath $proofLog ('TRENVOQ_ORDINARY_RETAINED_PROOF accepted='+$accepted+' activated=false ready=false'))) ('Retained proof failed: '+$mode)
                $child.Dispose();$child=$null
            } finally { if($blocker){$blocker.Dispose()} }
            $lease=[IO.File]::Open($leasePath,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
            $lease.Dispose()
            & $checkRetained
        }
        Remove-ExactOwnedReviewCase
        $joinedWorkspace=$null; $madePeer=$false; $madeInstall=$false
        Require (!(Test-Path -LiteralPath $install) -and !(Test-Path -LiteralPath $peer)) 'Proof cleanup left a canonical path'
        Remove-RetainedFixtureBuildRoot $proofBuild
        $proofBuild=$null
    }
} finally {
    $key.Dispose()
    $env:APPDATA=$oldAppData
    $env:TRENVOQ_NATIVE_PROOF_WIRE=$oldWire
    $env:TRENVOQ_OWNED_RESUME_MODE=$oldMode
    if($child) {
        if(!$child.HasExited){ $child.Kill(); $child.WaitForExit(3000)|Out-Null }
        $child.Dispose()
    }
    if($joinedWorkspace -or $madePeer -or $madeInstall) { Remove-ExactOwnedReviewCase }
    if($madePrograms) { [IO.Directory]::Delete($programs,$false) }
    if($proofBuild -and (Test-Path -LiteralPath $proofBuild)){Remove-RetainedFixtureBuildRoot $proofBuild}
}
