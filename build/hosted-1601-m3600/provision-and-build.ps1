[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repo)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) { throw $why } }
function Sha([string]$file,[string]$algorithm='SHA256') { (Get-FileHash -LiteralPath $file -Algorithm $algorithm).Hash.ToLowerInvariant() }
function Grab([string]$url,[string]$dest,[string]$hash,[string]$algorithm='SHA256') {
    Write-Host "Fetching pinned input: $url"
    try { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest -TimeoutSec 300 }
    catch { throw "Pinned download failed at ${url}: $($_.Exception.Message)" }
    Need ((Sha $dest $algorithm) -ceq $hash) ('Pinned dependency mismatch: '+[IO.Path]::GetFileName($dest))
}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and
      $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and
      $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1602-release-draft') 'Unsigned Windows compiler guard.'
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong workflow checkout.'
$sourceCommit='4c66f4471d90efe9abd04a5051af5b8d4b24a39b'
$statusProduct='8de1870ce35346014d478cf8fd864b8f60a09f49'
$revisedIconProduct='5379b3dedbef00429168bcd182606979a4229ee8'
$previousProduct='416f111f83a6c2150111bb09e89393f54720aa12'
$sourceTree='3f3cbb176c9a215212070b5877e6427071d05cd8'
$baseCommit='22ea3b90dbffb808548764eadeb3d4f37248c54b'
$versionRetryParent='8d3b9034da89aee24b8ba74d3dc8f62dbe6a3917'
$lastQualification='5194aa816b002751fe2bcb09a88c6af207edca8f'
$failedQualification='db46e14f7f6e70504f665f16f5e12e1d550a2143'
$failedNativeRun='0e449c741d8b9af454019e8e299956feba7b53f6'
$failedStatusQualification='dac80e35871eeb8e70a69cf9f23fc83ab3c0289f'
$failedAccessibleQualification='5f30881b5cfa4b06f6772d7512c7019f9bbd8638'
$failedBindingPreflight='4d19b225dfc328c6b36d246a0d4dc26234e81820'
$failedAncestryPreflight='ba1215fbc6badecdbebb3bfd80094c87e413558e'
$failedPinQualification='2fa984e1adc1ff2b8c2e55a76cb82c786eb9a048'
$failedAnswerQualification='4fcec5ac697cd7cb8d13e9cd288b5653f9d690b6'
$qualifiedAnswer='9f5510768fdf09ce47e556c894420a57a3b954fd'
Need ((& git -C $Repo rev-parse HEAD^1).Trim() -ceq $qualifiedAnswer -and @((& git -C $Repo rev-list --parents -n 1 HEAD).Trim().Split(' ')).Count -eq 2) 'Draft must preserve exact passed native qualification parent.'
Need ((& git -C $Repo rev-parse "${qualifiedAnswer}^{tree}").Trim() -ceq 'a8ffe4471e557e354768feaf5b6437e62144dea4' -and (& git -C $Repo rev-parse "${qualifiedAnswer}^1").Trim() -ceq $failedAnswerQualification -and @((& git -C $Repo rev-list --parents -n 1 $qualifiedAnswer).Trim().Split(' ')).Count -eq 2) 'Wrong passed native qualification ancestry.'
$draftPaths=@(& git -C $Repo diff --no-renames --name-only $qualifiedAnswer HEAD)
$reviewedDraftPaths=@(
    '.github/workflows/trenvoq-1602-native-qualification.yml',
    'build/hosted-1601-full-m3750/acquire.py',
    'build/hosted-1601-full-m3750/install.ps1',
    'build/hosted-1601-full-m3750/pilot.ps1',
    'build/hosted-1601-m3600/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1601-m3600/closed-rollback.ps1',
    'build/hosted-1601-m3600/closed-sign.ps1',
    'build/hosted-1601-m3600/closed-startup-handoff.ps1',
    'build/hosted-1601-m3600/direct-startup.ps1',
    'build/hosted-1601-m3600/installed-handoff.ps1',
    'build/hosted-1601-m3600/native-ui-review.ps1',
    'build/hosted-1601-m3600/prepare_release_draft.py',
    'build/hosted-1601-m3600/provision-and-build.ps1'
)
Need ($LASTEXITCODE -eq 0 -and $draftPaths.Count -eq $reviewedDraftPaths.Count -and @($draftPaths|Where-Object {$_ -cnotin $reviewedDraftPaths}).Count -eq 0 -and @($reviewedDraftPaths|Where-Object {$_ -cnotin $draftPaths}).Count -eq 0) 'Wrong release-only path scope.'
Need ((& git -C $Repo rev-parse "${failedAnswerQualification}^{tree}").Trim() -ceq '4dbe8b19e5993efc430e904f04e43ec4a552dda2' -and (& git -C $Repo rev-parse "${failedAnswerQualification}^1").Trim() -ceq $failedPinQualification -and @((& git -C $Repo rev-list --parents -n 1 $failedAnswerQualification).Trim().Split(' ')).Count -eq 2) 'Wrong preserved answer qualification ancestry.'
$answerRetryPaths=@(& git -C $Repo diff --no-renames --name-only $failedAnswerQualification $qualifiedAnswer)
Need ($LASTEXITCODE -eq 0 -and $answerRetryPaths.Count -eq 3 -and '.github/workflows/trenvoq-1602-native-qualification.yml' -cin $answerRetryPaths -and 'build/hosted-1601-m3600/provision-and-build.ps1' -cin $answerRetryPaths -and 'build/hosted-1601-full-m3750/pilot.ps1' -cin $answerRetryPaths) 'Wrong answer retry path scope.'
Need ((& git -C $Repo rev-parse "${failedPinQualification}^{tree}").Trim() -ceq 'ff7d9908f5be2812fc7f88f1b858a6a9b2e0761a' -and (& git -C $Repo rev-parse "${failedPinQualification}^1").Trim() -ceq $failedAncestryPreflight -and @((& git -C $Repo rev-list --parents -n 1 $failedPinQualification).Trim().Split(' ')).Count -eq 2) 'Wrong preserved pin qualification ancestry.'
$pinRetryPaths=@(& git -C $Repo diff --no-renames --name-only $failedPinQualification $failedAnswerQualification)
Need ($LASTEXITCODE -eq 0 -and $pinRetryPaths.Count -eq 2 -and '.github/workflows/trenvoq-1602-native-qualification.yml' -cin $pinRetryPaths -and 'build/hosted-1601-m3600/provision-and-build.ps1' -cin $pinRetryPaths) 'Wrong pin retry path scope.'
Need ((& git -C $Repo rev-parse "${failedAncestryPreflight}^{tree}").Trim() -ceq '813ae3bdbb33d7d5c826d57e4396b03c8a6ad61f' -and (& git -C $Repo rev-parse "${failedAncestryPreflight}^1").Trim() -ceq $failedBindingPreflight) 'Wrong preserved preflight source.'
Need ((& git -C $Repo rev-parse "${failedBindingPreflight}^{tree}").Trim() -ceq '1ab2f0dc330f57847be3f725987cd814de132232' -and (& git -C $Repo rev-parse "${failedBindingPreflight}^1").Trim() -ceq $failedAccessibleQualification) 'Wrong preserved binding retry.'
Need ((& git -C $Repo rev-parse "${failedAccessibleQualification}^{tree}").Trim() -ceq '0039a8f977e75626aba31b9e50656457dac8f2da' -and (& git -C $Repo rev-parse "${failedAccessibleQualification}^1").Trim() -ceq $failedStatusQualification -and (& git -C $Repo rev-parse "${failedAccessibleQualification}^2").Trim() -ceq $sourceCommit -and @((& git -C $Repo rev-list --parents -n 1 $failedAccessibleQualification).Trim().Split(' ')).Count -eq 3) 'Retry must preserve exact previous status qualification and revised product parents.'
$bindingRetryPaths=@(& git -C $Repo diff --no-renames --name-only $failedAccessibleQualification $failedBindingPreflight)
Need ($LASTEXITCODE -eq 0 -and $bindingRetryPaths.Count -eq 3 -and '.github/workflows/trenvoq-1602-native-qualification.yml' -cin $bindingRetryPaths -and 'build/hosted-1601-m3600/provision-and-build.ps1' -cin $bindingRetryPaths -and 'build/hosted-1601-m3600/native-ui-review.ps1' -cin $bindingRetryPaths) 'Wrong binding retry path scope.'
$preflightRetryPaths=@(& git -C $Repo diff --no-renames --name-only $failedBindingPreflight $failedAncestryPreflight)
Need ($LASTEXITCODE -eq 0 -and $preflightRetryPaths.Count -eq 1 -and '.github/workflows/trenvoq-1602-native-qualification.yml' -cin $preflightRetryPaths) 'Wrong synthetic preflight path scope.'
$ancestryRetryPaths=@(& git -C $Repo diff --no-renames --name-only $failedAncestryPreflight $failedPinQualification)
Need ($LASTEXITCODE -eq 0 -and $ancestryRetryPaths.Count -eq 2 -and '.github/workflows/trenvoq-1602-native-qualification.yml' -cin $ancestryRetryPaths -and 'build/hosted-1601-m3600/provision-and-build.ps1' -cin $ancestryRetryPaths) 'Wrong ancestry retry path scope.'
Need ((& git -C $Repo rev-parse "${failedStatusQualification}^{tree}").Trim() -ceq 'c31146cc11398bf88ee17c6035dc2d6252c1a456' -and (& git -C $Repo rev-parse "${failedStatusQualification}^1").Trim() -ceq $failedNativeRun -and (& git -C $Repo rev-parse "${failedStatusQualification}^2").Trim() -ceq $statusProduct) 'Wrong preserved status qualification ancestry.'
Need ((& git -C $Repo rev-parse "${statusProduct}^{tree}").Trim() -ceq '44091ed5add8b1cb5eb7f44ee98b59389712e7de') 'Wrong preserved status source tree.'
Need ((& git -C $Repo rev-parse "${failedNativeRun}^{tree}").Trim() -ceq '15e47ee848cad37b01439cd4bc898db1adb75206' -and (& git -C $Repo rev-parse "${failedNativeRun}^").Trim() -ceq $failedQualification) 'Wrong preserved native failure ancestry.'
Need ((& git -C $Repo rev-parse "${failedQualification}^{tree}").Trim() -ceq 'a3e90280f984562e1e4d39fad29f76e721b591eb') 'Wrong preserved failed qualification tree.'
Need ((& git -C $Repo rev-parse "${failedQualification}^1").Trim() -ceq $lastQualification -and (& git -C $Repo rev-parse "${failedQualification}^2").Trim() -ceq $revisedIconProduct -and @((& git -C $Repo rev-list --parents -n 1 $failedQualification).Trim().Split(' ')).Count -eq 3) 'Wrong exact prior review merge.'
$priorRetryPaths=@(& git -C $Repo diff --no-renames --name-only $failedQualification $failedNativeRun)
Need ($LASTEXITCODE -eq 0 -and $priorRetryPaths.Count -eq 2 -and '.github/workflows/trenvoq-1602-native-qualification.yml' -cin $priorRetryPaths -and 'build/hosted-1601-m3600/provision-and-build.ps1' -cin $priorRetryPaths) 'Wrong preserved prior harness fix.'
Need ((& git -C $Repo rev-parse "${lastQualification}^{tree}").Trim() -ceq '252936ebd95ebec2ec7811e8cce0dcbe54c6f486') 'Wrong preserved native evidence tree.'
Need ((& git -C $Repo rev-parse "${lastQualification}^").Trim() -ceq $versionRetryParent) 'Wrong version retry parent.'
Need ((& git -C $Repo rev-parse "${versionRetryParent}^{tree}").Trim() -ceq '38f527ab2fe833b885348cea1d2e982453488924') 'Wrong version retry parent tree.'
$lastRetry='fff9564ffa9e96e405b1b510b1b4a560bd26abf3'
Need ((& git -C $Repo rev-parse "${versionRetryParent}^").Trim() -ceq $lastRetry) 'Wrong latest retry parent.'
Need ((& git -C $Repo rev-parse "${lastRetry}^{tree}").Trim() -ceq '2cfa60c9852457a24680dd559c44f972ff4dd04d') 'Wrong latest retry tree.'
$previousRetry='efa9b77cfb8331a81b90f069e1caffa47b603a53'
Need ((& git -C $Repo rev-parse "${lastRetry}^").Trim() -ceq $previousRetry) 'Wrong current retry parent.'
$priorQualification='2f6ac27e7c50215e55082c1ae2ec27b7babd562b'
Need ((& git -C $Repo rev-parse "${previousRetry}^").Trim() -ceq $priorQualification) 'Wrong previous retry parent.'
Need ((& git -C $Repo rev-parse "${previousRetry}^{tree}").Trim() -ceq '94b9c2f5d487c94d426122bf7a84feb1d2113319') 'Wrong previous retry tree.'
$firstQualification='9b7ad0109081a99f1aa4f3ed733412c21a737646'
Need ((& git -C $Repo rev-parse "${priorQualification}^").Trim() -ceq $firstQualification) 'Wrong previous qualification parent.'
Need ((& git -C $Repo rev-parse "${firstQualification}^").Trim() -ceq $previousProduct) 'Wrong first qualification parent.'
Need ((& git -C $Repo rev-parse "${firstQualification}^{tree}").Trim() -ceq '95630259f58f28515f5c859c9e9fcac78a4696c3') 'Wrong first qualification tree.'
Need ((& git -C $Repo rev-parse "${priorQualification}^{tree}").Trim() -ceq 'addf5d45faa770c6ebc0276b3aa5e0494a7676b8') 'Wrong prior qualification tree.'
Need ((& git -C $Repo rev-parse "$statusProduct^").Trim() -ceq $revisedIconProduct -and (& git -C $Repo rev-parse "$revisedIconProduct^").Trim() -ceq $previousProduct) 'Wrong corrective product parent chain.'
Need ((& git -C $Repo rev-parse "${revisedIconProduct}^{tree}").Trim() -ceq '220eabd926028efbf56371f21c8c05042feba4ca') 'Wrong prior icon product tree.'
$statusDelta=@(& git -C $Repo diff --no-renames --name-only $revisedIconProduct $statusProduct)
$statusPins=@{
    'docs/AURORAFOX_ENGINEERING_MEMORY.md'='118a5cf870fc16bb814237a6c53fb5d5888602ef'
    'docs/PROJECT_MASTER_LOG.md'='f62b7ee23da4298aadb7fb99d68b43146f4d82ca'
    'scripts/computer_overlay.gd'='50dd68cfe06ee659de590f55e7cac2c9fc0a7c1b'
    'tests/qa_1602_computer_permission_status.gd'='efb45ac1ee224d87837ab8d1693e7e048aa29db8'
}
Need ($LASTEXITCODE -eq 0 -and $statusDelta.Count -eq $statusPins.Count -and @($statusDelta | Where-Object {$_ -cnotin $statusPins.Keys}).Count -eq 0) 'Unexpected corrective product delta.'
foreach($path in $statusPins.Keys){$blob=(& git -C $Repo rev-parse "${statusProduct}:$path").Trim(); Need ($LASTEXITCODE -eq 0 -and $blob -ceq $statusPins[$path]) ('Wrong reviewed corrective product blob: '+$path)}
Need ((& git -C $Repo rev-parse "$sourceCommit^").Trim() -ceq $statusProduct) 'Wrong accessible-status product parent.'
$accessibleDelta=@(& git -C $Repo diff --no-renames --name-only $statusProduct $sourceCommit)
$accessiblePins=@{
    'docs/AURORAFOX_ENGINEERING_MEMORY.md'='1664da3851596d79ae90fe1cefb7d021d5916648'
    'docs/PROJECT_MASTER_LOG.md'='cf5e1b3be7c2cc03673eea227e18f728d5f5f251'
    'scripts/computer_overlay.gd'='ef6a43124f9fdf765b5e48950380ab4f5d9bbd65'
    'tests/qa_1602_computer_permission_status.gd'='47948754a4596ff93499145e4ce946a961f5bde2'
}
Need ($LASTEXITCODE -eq 0 -and $accessibleDelta.Count -eq $accessiblePins.Count -and @($accessibleDelta | Where-Object {$_ -cnotin $accessiblePins.Keys}).Count -eq 0) 'Unexpected accessibility product delta.'
foreach($path in $accessiblePins.Keys){$blob=(& git -C $Repo rev-parse "${sourceCommit}:$path").Trim(); Need ($LASTEXITCODE -eq 0 -and $blob -ceq $accessiblePins[$path]) ('Wrong reviewed accessibility product blob: '+$path)}
Need ((& git -C $Repo rev-parse "${previousProduct}^{tree}").Trim() -ceq '99be4cf0a78fe8f0708fa820f2f983365ecd10b6') 'Wrong prior product tree.'
Need ((& git -C $Repo rev-parse "$previousProduct^").Trim() -ceq $baseCommit) 'Wrong released base parent.'
Need ((& git -C $Repo rev-parse "${sourceCommit}^{tree}").Trim() -ceq $sourceTree) 'Wrong exact product tree.'
Need ((& git -C $Repo rev-parse "${baseCommit}^{tree}").Trim() -ceq 'ab029bd8e91f62b4aecb5c392ed9291cc885b08d') 'Wrong released base tree.'
$priorDelta=@(& git -C $Repo diff --no-renames --name-only $baseCommit $previousProduct)
Need ($LASTEXITCODE -eq 0 -and $priorDelta.Count -eq 85) 'Unexpected first product delta.'
$productDelta=@(& git -C $Repo diff --no-renames --name-only $previousProduct $revisedIconProduct)
Need ($LASTEXITCODE -eq 0 -and $productDelta.Count -eq 82) 'Unexpected reviewed product delta.'
$productFiles=@(& git -C $Repo ls-tree -r --name-only $sourceCommit)
Need ($LASTEXITCODE -eq 0 -and $productFiles.Count -eq 7938) 'Wrong reviewed product path count.'
$expectedQualificationPaths=@(
    '.github/workflows/trenvoq-1602-native-qualification.yml',
    'build/hosted-1601-full-m3750/acquire.py',
    'build/hosted-1601-full-m3750/firewall_verify.py',
    'build/hosted-1601-full-m3750/install.ps1',
    'build/hosted-1601-full-m3750/pilot.ps1',
    'build/hosted-1601-full-m3750/test_acquire.py',
    'build/hosted-1601-full-m3750/test_firewall_verify.py',
    'build/hosted-1601-m3600/.gitattributes',
    'build/hosted-1601-m3600/baseline/verify_pe_icon.py',
    'build/hosted-1601-m3600/bridge_preflight.py',
    'build/hosted-1601-m3600/build_windows_hosted_unsigned_candidate.ps1',
    'build/hosted-1601-m3600/closed-rollback.ps1',
    'build/hosted-1601-m3600/closed-sign.ps1',
    'build/hosted-1601-m3600/closed-startup-handoff.ps1',
    'build/hosted-1601-m3600/direct-startup.ps1',
    'build/hosted-1601-m3600/installed-handoff.ps1',
    'build/hosted-1601-m3600/manifest_preflight.py',
    'build/hosted-1601-m3600/native-ui-review.ps1',
    'build/hosted-1601-m3600/owner_1514_second_pass_reconciled.gd',
    'build/hosted-1601-m3600/settings_voice_slider_platform_reconciled.gd',
    'build/hosted-1601-m3600/composer_tools_platform_reconciled.gd',
    'build/hosted-1601-m3600/settings_embedded_back_caption_reconciled.gd',
    'build/hosted-1601-m3600/ordinary_brand_icon.cs',
    'build/hosted-1601-m3600/ordinary_bridge_resource.cs',
    'build/hosted-1601-m3600/packages.win-x64.sha256',
    'build/hosted-1601-m3600/prepare.py',
    'build/hosted-1601-m3600/prepare_release_draft.py',
    'build/hosted-1601-m3600/prior/release_public.pub',
    'build/hosted-1601-m3600/prior/update.json',
    'build/hosted-1601-m3600/prior/update.sig',
    'build/hosted-1601-m3600/prior1600/release_public.pub',
    'build/hosted-1601-m3600/prior1600/update.json',
    'build/hosted-1601-m3600/prior1600/update.sig',
    'build/hosted-1601-m3600/provision-and-build.ps1',
    'build/hosted-1601-m3600/test_prepare.py',
    'build/hosted-1601-m3600/verify_fixed_version_1601.py',
    'build/hosted-1601-m3600/verify_pe_icon.py',
    'build/hosted-1601-m3600/voice_setup_label_premium.gd',
    'build/hosted-1601-m3600/file_setup_label_premium.gd',
    'build/hosted-1601-m3600/settings_api_inline_premium.gd',
    'build/hosted-1601-m3600/settings_knowledge_inline_premium.gd',
    'build/hosted-1601-m3600/settings_nested_heading_premium.gd'
)
$actualQualificationPaths=@(& git -C $Repo diff --no-renames --name-only $sourceCommit $head)
Need ($LASTEXITCODE -eq 0 -and $actualQualificationPaths.Count -eq $expectedQualificationPaths.Count -and @($actualQualificationPaths | Where-Object {$_ -cnotin $expectedQualificationPaths}).Count -eq 0 -and @($expectedQualificationPaths | Where-Object {$_ -cnotin $actualQualificationPaths}).Count -eq 0) 'Qualification delta is not the exact reviewed path set.'
# Pinned Git blobs for every other harness file; the guard itself is reviewed at the exact workflow commit.
$harnessPins=@{
    '.github/workflows/trenvoq-1602-native-qualification.yml'='7a6fcb5617c254766638c19a5725f1f8dccd0258'
    'build/hosted-1601-full-m3750/acquire.py'='b08bfcdda317611a03daf1be33776046c07fc3ee'
    'build/hosted-1601-full-m3750/firewall_verify.py'='f7b9cd078888fded0729c09bf4a3358fdf19db12'
    'build/hosted-1601-full-m3750/install.ps1'='d944f24f6a1413f82df33d4343684d2b6db9a1c8'
    'build/hosted-1601-full-m3750/pilot.ps1'='71e70df819c0808cae10a329bc59f63190408c31'
    'build/hosted-1601-full-m3750/test_acquire.py'='93d4b71df154dc29e8cdfd3916d93f48b382637a'
    'build/hosted-1601-full-m3750/test_firewall_verify.py'='0509dd051f1375eb4dbd43ae10e0bfff83e60195'
    'build/hosted-1601-m3600/.gitattributes'='acbe649314c519529f4685f581c51f3f9558349f'
    'build/hosted-1601-m3600/baseline/verify_pe_icon.py'='c253ddc8d6bd74c7e16ce2bcf17be56446de3014'
    'build/hosted-1601-m3600/bridge_preflight.py'='7ae1df6c91403520f53cb273a870bcb6450adc9e'
    'build/hosted-1601-m3600/build_windows_hosted_unsigned_candidate.ps1'='57106fae82aca7c6e5dd45fa48b178e4bc05dfc0'
    'build/hosted-1601-m3600/closed-rollback.ps1'='4a09ee988f81e4d8bfa3f4adf01e8feceab79003'
    'build/hosted-1601-m3600/closed-sign.ps1'='8833db7dabd2d51fd27605aac5750663de769ba4'
    'build/hosted-1601-m3600/closed-startup-handoff.ps1'='c48fa84c2fa53634fd911b7c400607cb636c25c3'
    'build/hosted-1601-m3600/composer_tools_platform_reconciled.gd'='c9f373ac898e736b4ad7afc079e911cddfa7dda4'
    'build/hosted-1601-m3600/direct-startup.ps1'='392f2fbf620a5e8f012ef5aec85c76dacc104613'
    'build/hosted-1601-m3600/file_setup_label_premium.gd'='74d501b5429f115f1247db173eb8959612306bf4'
    'build/hosted-1601-m3600/installed-handoff.ps1'='ebc9782bdba2baafad163f6a8ba9f7ca009f5c3c'
    'build/hosted-1601-m3600/manifest_preflight.py'='83a818c3df606e4ab7cf52c1e492f0525f50b68c'
    'build/hosted-1601-m3600/native-ui-review.ps1'='c4f01fa80f47ef87878b06c66c3c1bd76c62c0b0'
    'build/hosted-1601-m3600/ordinary_brand_icon.cs'='320a76b32118dc41d0dade95dbdeae5fea95d890'
    'build/hosted-1601-m3600/ordinary_bridge_resource.cs'='7acc9666aea230b095f1db1d3fa393f7c5fcf840'
    'build/hosted-1601-m3600/owner_1514_second_pass_reconciled.gd'='b7127ade88ac2ee6f6cf3a563b3833a755f8c120'
    'build/hosted-1601-m3600/packages.win-x64.sha256'='3c3060642b6119efe48f55ee85b7482d6b2ff8fb'
    'build/hosted-1601-m3600/prepare.py'='fbb2542943d2ae7dcc1cd7d69775caffb2eda91f'
    'build/hosted-1601-m3600/prepare_release_draft.py'='ae6daf962492be0b6bfc113ffb685167944f7a0d'
    'build/hosted-1601-m3600/prior/release_public.pub'='51978f08964455a8a973e2942a4642cf879ad5c4'
    'build/hosted-1601-m3600/prior/update.json'='c4b2b0677f2e2d0166db4086cb4ecd2f25f89f61'
    'build/hosted-1601-m3600/prior/update.sig'='9e3c69adaf7a69f8cccbf0eacf8f8e9177fdb3ac'
    'build/hosted-1601-m3600/prior1600/release_public.pub'='51978f08964455a8a973e2942a4642cf879ad5c4'
    'build/hosted-1601-m3600/prior1600/update.json'='dd6c1a1d2819142b3603d06f21c8fabf234733ba'
    'build/hosted-1601-m3600/prior1600/update.sig'='775f02d3951058b4e4b3dfeb7a21af99f0e51c65'
    'build/hosted-1601-m3600/settings_api_inline_premium.gd'='fd6ae501776b49551f328e73296cf705e461f14e'
    'build/hosted-1601-m3600/settings_embedded_back_caption_reconciled.gd'='d9e1fdf045f78906b186610702f934ab32bc9876'
    'build/hosted-1601-m3600/settings_knowledge_inline_premium.gd'='486bebb2ee84b64e2e8e303d7f0ba59ce1ee3955'
    'build/hosted-1601-m3600/settings_nested_heading_premium.gd'='7135f2bfd3caa5330860b7f1c6e32afa1a628f17'
    'build/hosted-1601-m3600/settings_voice_slider_platform_reconciled.gd'='62c5aad0afa7a5bcef4e0b009c822d1cb39a23d9'
    'build/hosted-1601-m3600/test_prepare.py'='3866e1ce90a720032e2ed304af3a1c395c677d10'
    'build/hosted-1601-m3600/verify_fixed_version_1601.py'='8fc19d8b5c86f59fcb61e4d88bc6a47078799224'
    'build/hosted-1601-m3600/verify_pe_icon.py'='c253ddc8d6bd74c7e16ce2bcf17be56446de3014'
    'build/hosted-1601-m3600/voice_setup_label_premium.gd'='89bee6306b74b59cf48f8426952770621c01c7f1'
}
foreach($path in $harnessPins.Keys){$blob=(& git -C $Repo rev-parse "${head}:$path").Trim(); Need ($LASTEXITCODE -eq 0 -and $blob -ceq $harnessPins[$path]) ('Wrong reviewed qualification blob: '+$path)}

Need ((Sha (Join-Path $PSScriptRoot 'owner_1514_second_pass_reconciled.gd')) -ceq '5ea8d24ea5741025c4f6f1fbc32536885ff5b67824ea3f0185e0233959e1e690') 'Exact reconciled deletion fixture not preserved on checkout.'
Need ((Sha (Join-Path $PSScriptRoot 'settings_voice_slider_platform_reconciled.gd')) -ceq '58a5aae6f2d1a2d66098fd0d9df7f68ff129c6c1f06bb361426996e47074cd81') 'Exact platform fixture not preserved on checkout: settings_voice_slider_platform_reconciled.gd.'
Need ((Sha (Join-Path $PSScriptRoot 'composer_tools_platform_reconciled.gd')) -ceq '808f14a49b5ba92d4559f1e4fa768715460c3247998d7b1e2084303c302ae7ac') 'Exact platform fixture not preserved on checkout: composer_tools_platform_reconciled.gd.'
Need ((Sha (Join-Path $PSScriptRoot 'settings_embedded_back_caption_reconciled.gd')) -ceq 'b9e174d550e241b15fcfeeaec5635c58dbae62b4bdf817abf0c65eb6400dd48d') 'Exact caption fixture not preserved on checkout.'
Need ((Sha (Join-Path $PSScriptRoot 'voice_setup_label_premium.gd')) -ceq '909725d10c04f4004b970086138acbefdd259580b60c1e76605b64ea770ad1a4') 'Exact premium fixture bytes not preserved on checkout: voice_setup_label_premium.gd.'
Need ((Sha (Join-Path $PSScriptRoot 'file_setup_label_premium.gd')) -ceq '474f20b48e99ee2becfc55b88904cbb158096f951a804a2842241660b3c3b5c5') 'Exact premium fixture bytes not preserved on checkout: file_setup_label_premium.gd.'
Need ((Sha (Join-Path $PSScriptRoot 'settings_api_inline_premium.gd')) -ceq '96fb9ec9df6f69c7401039df07d3ec6a11dccf876d99eaff6c7b0aab56a532d8') 'Exact premium fixture bytes not preserved on checkout: settings_api_inline_premium.gd.'
Need ((Sha (Join-Path $PSScriptRoot 'settings_knowledge_inline_premium.gd')) -ceq '44ec012e7a0b8012202decd7000e8d62cffce7b7b993374c6f456cb2f09f08bb') 'Exact premium fixture bytes not preserved on checkout: settings_knowledge_inline_premium.gd.'
Need ((Sha (Join-Path $PSScriptRoot 'settings_nested_heading_premium.gd')) -ceq '0a7d55176890fe88deef8d38edc90ff67a9ff8493abf0384f2016e6e31dd07a4') 'Exact premium fixture bytes not preserved on checkout: settings_nested_heading_premium.gd.'
$dirty=@(& git -C $Repo status --porcelain --untracked-files=all)
Need ($LASTEXITCODE -eq 0 -and $dirty.Count -eq 0) 'Unclean harness checkout.'
# Check all newly authored PowerShell syntax BEFORE any expensive provision/build.
$fixtureScript=Join-Path $PSScriptRoot 'direct-startup.ps1'
foreach($checked in @($PSCommandPath,$fixtureScript,(Join-Path $PSScriptRoot 'build_windows_hosted_unsigned_candidate.ps1'))) {
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($checked,[ref]$tokens,[ref]$errors)
    Need ($errors.Count -eq 0) ('PowerShell syntax failure: '+$checked)
}
# All new PS scripts and signer C# compile before expensive provisioning, without secrets.
foreach($n in @('native-ui-review.ps1','closed-sign.ps1','closed-rollback.ps1','closed-startup-handoff.ps1','installed-handoff.ps1','../hosted-1601-full-m3750/install.ps1')) {
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $n),[ref]$tokens,[ref]$errors)
    Need ($errors.Count -eq 0) ('Closed qualification syntax failure: '+$n)
}
$uiSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'native-ui-review.ps1') -Raw
$uiMatch=[regex]::Match($uiSource,"(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@")
Need $uiMatch.Success 'Native UI review helper source missing.'
Add-Type -AssemblyName System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition $uiMatch.Groups[1].Value
Write-Host 'TQ1602_NATIVE_REVIEW_COMPILE_OK_NO_INPUT_SENT'
$signerSource=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'closed-sign.ps1') -Raw
$match=[regex]::Match($signerSource,"(?s)Add-Type -TypeDefinition @'\r?\n(.*?)\r?\n'@")
Need $match.Success 'Could not identify bounded signing helper source.'
Add-Type -TypeDefinition $match.Groups[1].Value
$openssl=(Get-Command openssl.exe -ErrorAction SilentlyContinue)
if(!$openssl) {
    $gitBin=Join-Path $env:ProgramFiles 'Git/usr/bin'
    Need (Test-Path -LiteralPath (Join-Path $gitBin 'openssl.exe') -PathType Leaf) 'Windows standard OpenSSL unavailable.'
    $env:PATH=$env:PATH+';'+$gitBin
    Add-Content -LiteralPath $env:GITHUB_PATH -Value $gitBin
}
& openssl version
Need ($LASTEXITCODE -eq 0) 'OpenSSL unavailable.'
& py -3.12 -m unittest discover -s $PSScriptRoot -p 'test_prepare.py'
Need ($LASTEXITCODE -eq 0) 'Closed package preflight failed.'
& py -3.12 (Join-Path $PSScriptRoot 'manifest_preflight.py') (Join-Path $PSScriptRoot 'prior')
Need ($LASTEXITCODE -eq 0) 'Prior signature/manifest metadata preflight failed.'
& py -3.12 (Join-Path $PSScriptRoot 'bridge_preflight.py') (Join-Path $PSScriptRoot 'prior1600') (Join-Path $PSScriptRoot 'prior')
Need ($LASTEXITCODE -eq 0) 'Sequential bridge preflight failed.'
Write-Host 'TRENVOQ_M3550_HARNESS_PARSE_AND_NO_SECRET_SIGNER_COMPILE_OK'

Write-Host 'M3730_HARNESS_AST_OK_NO_SECRET_IN_BUILD'

# Prove the exact registry creation primitive works before the expensive build.
$reg=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryView]::Registry64)
$probeRoot='Software\TRENVOQ-RegistryProbe-'+[Guid]::NewGuid().ToString('N')
$probeLeaf=$probeRoot+'\MissingParent\Leaf'
$ownsProbe=$false
try {
    Need (!(Test-Path -LiteralPath ('HKCU:\'+$probeRoot))) 'Probe path already exists.'
    $ownsProbe=$true
    $probe=$reg.CreateSubKey($probeLeaf)
    Need ($null -ne $probe) 'Registry ancestor probe failed.'
    try {
        $probe.SetValue('InstallLocation','fixture-only',[Microsoft.Win32.RegistryValueKind]::String)
        Need ([string]$probe.GetValue('InstallLocation') -ceq 'fixture-only') 'Registry probe readback failed.'
    } finally { $probe.Dispose() }
    Need ((Get-ItemPropertyValue -LiteralPath ('HKCU:\'+$probeLeaf) -Name InstallLocation -ErrorAction Stop) -ceq 'fixture-only') 'Registry provider probe readback failed.'
} finally { if($ownsProbe) { $reg.DeleteSubKeyTree($probeRoot,$false) }; $reg.Dispose() }
Need (!(Test-Path -LiteralPath ('HKCU:\'+$probeRoot))) 'Registry probe cleanup failed.'
Write-Host 'TRENVOQ_M3460_REGISTRY_MISSING_ANCESTOR_PROBE_OK'

$scratch=Join-Path $env:RUNNER_TEMP ('tq-hosted-inputs-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3620_INPUT_ROOT=$scratch"
 $angleZip=Join-Path $scratch 'angle.zip'
 Grab 'https://github.com/godotengine/godot-angle-static/releases/download/chromium/7219/godot-angle-static-x86_64-gcc-release.zip' $angleZip 'ebf94e32334b04fa76b3907727c7a69c35adb713cf0a5d194c83c7ad955217bd'
 Need ((Get-Item -LiteralPath $angleZip).Length -eq 4739323) 'Unexpected ANGLE asset bytes.'
 $angleRoot=Join-Path $scratch 'angle'
 Expand-Archive -LiteralPath $angleZip -DestinationPath $angleRoot
 $libs=@{
  'libGLES.windows.x86_64.a'='e840d55299525bb489daa37938f3f4982e9f2e88d2bfda4808a2443d5f412067'
  'libANGLE.windows.x86_64.a'='1d94ce96252a6c9e76e9cccb4491cb942f70226d991e0c68f0be9c137ef13dac'
  'libEGL.windows.x86_64.a'='a0453a1c3fb34664ba927eea3e724f5680abb1ed4c1cadd7c2ad792871720a2b'
 }
 Need (@(Get-ChildItem -LiteralPath $angleRoot -Recurse -File).Count -eq 3) 'Unexpected ANGLE archive members.'
 foreach($lib in $libs.Keys){Need ((Sha (Join-Path $angleRoot $lib)) -ceq $libs[$lib]) 'ANGLE member hash mismatch.'}
 Write-Host 'M3720_ANGLE_STATIC_PIN_OK'
 # Exact official AccessKit package for the pinned Godot MinGW SDK.
 $accessZip=Join-Path $scratch 'accesskit.zip'
 Grab 'https://github.com/godotengine/godot-accesskit-c-static/releases/download/0.21.2/accesskit-c-0.21.2.zip' $accessZip '02a08691b78fc6f8f88f6546e997b9f90b4ecbedf5ca5c621dbab144a4b18964'
 Need ((Get-Item -LiteralPath $accessZip).Length -eq 95929259) 'Unexpected AccessKit archive bytes.'
 $accessRoot=Join-Path $scratch 'accesskit/accesskit-c-0.21.2'
 [void][IO.Directory]::CreateDirectory($accessRoot)
 $accessPins=@{
  'lib/windows/x86_64/mingw/static/libaccesskit.a'='18505b6dfcf907390a306d2a773dc9c66294cf8bc8bd09ebe87e431b8fbf0160'
  'include/accesskit.h'='ad663585317feb694494fe1544d356feb186b74c8169717a067e0a254960270b'
  'LICENSE-MIT'='23f18e03dc49df91622fe2a76176497404e46ced8a715d9d2b67a7446571cca3'
  'LICENSE.chromium'='845022e0c1db1abb41a6ba4cd3c4b674ec290f3359d9d3c78ae558d4c0ed9308'
  'LICENSE-APACHE'='62c7a1e35f56406896d7aa7ca52d0cc0d272ac022b5d2796e7d6905db8a3636a'
 }
 # Extract only exact reviewed members; never trust archive destination paths.
 Add-Type -AssemblyName System.IO.Compression.FileSystem
 $zip=[IO.Compression.ZipFile]::OpenRead($accessZip)
 try {
  foreach($member in $accessPins.Keys){
   $entries=@($zip.Entries | Where-Object FullName -CEQ ('accesskit-c-0.21.2/'+$member))
   Need ($entries.Count -eq 1) 'Missing or duplicate AccessKit SDK member.'
   $dest=Join-Path $accessRoot $member
   [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dest))
   [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0],$dest,$false)
   Need ((Sha $dest) -ceq $accessPins[$member]) 'AccessKit member hash mismatch.'
  }
 } finally {$zip.Dispose()}
 Write-Host 'M3810_ACCESSKIT_STATIC_SDK_PIN_OK'
$source=Join-Path $scratch 'source'
& git -c core.autocrlf=false -C $Repo worktree add --detach $source $sourceCommit
Need ($LASTEXITCODE -eq 0) 'Could not materialize reviewed source.'
& (Join-Path $source 'tests/version_sync_test.ps1')
$numeric=(Get-Content -LiteralPath (Join-Path $source 'project/version.json') -Raw|ConvertFrom-Json).numeric
Need ($numeric -ceq '1.6.0.2') 'Unexpected canonical candidate version.'
$policyRelative='native/godot_modules/trenvoq_windows_managed_native/ordinary_prior_startup_policy.h'
$basePolicyPin='919682ced8f9c231bdf6aabb45a4df1a159e0c09'
$policyPin='46c36943d9289f717d6e728da86ab08f2d0699cb'
Need ((& git -C $Repo rev-parse "${baseCommit}:$policyRelative").Trim() -ceq $basePolicyPin -and (& git -C $Repo rev-parse "${sourceCommit}:$policyRelative").Trim() -ceq $policyPin) 'Unexpected literal 1.6.0.2 startup-admission blob; refuse build.'
$policyPath=Join-Path $source $policyRelative
Need ((Sha $policyPath) -ceq '5c6c3c1714ed705bee4c86da042b4ea1da08046d0b9c89746ae99a90242f0e7c') 'Native startup admission policy changed; refuse build.'
Write-Host 'TRENVOQ_1602_NATIVE_POLICY_LITERAL_VERSION_REVIEWED_COMPILE_ONLY'

$godot=Join-Path $scratch 'godot-source'
$godotPin='a13da4feb8d8aefc283c3763d33a2f170a18d541'
& git init -q $godot
Need ($LASTEXITCODE -eq 0) 'Godot staging failed.'
& git -C $godot fetch --depth=1 --no-tags https://github.com/godotengine/godot.git $godotPin
Need ($LASTEXITCODE -eq 0) 'Pinned Godot fetch failed.'
& git -C $godot checkout --detach $godotPin
Need ($LASTEXITCODE -eq 0) 'Pinned Godot checkout failed.'
$editor=Join-Path $scratch 'godot-editor.zip'
Grab 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_win64.exe.zip' $editor 'c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
$dotnetZip=Join-Path $scratch 'dotnet.zip'
Grab 'https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.405/dotnet-sdk-10.0.405-win-x64.zip' $dotnetZip '0f6f74b00a3a610520f722ae54ef00fdd5039df797eae23f42ed705a0d7d156759ca4aedbf888f5039d60d75e9a547e330e03e3f73a567a06c519fb09237c282' 'SHA512'
$dotnetRoot=Join-Path $scratch 'dotnet'
Expand-Archive -LiteralPath $dotnetZip -DestinationPath $dotnetRoot
$dotnet=Join-Path $dotnetRoot 'dotnet.exe'
$env:DOTNET_ROOT=$dotnetRoot
$env:DOTNET_NOLOGO='1'
$env:DOTNET_CLI_TELEMETRY_OPTOUT='1'
$venv=Join-Path $scratch 'py'
& py -3.12 -m venv $venv
Need ($LASTEXITCODE -eq 0) 'Runner Python 3.12 not installed.'
$py=Join-Path $venv 'Scripts/python.exe'
$wheel=Join-Path $scratch 'scons-4.9.1-py3-none-any.whl'
Grab 'https://files.pythonhosted.org/packages/45/92/50b739021983b131dcacd57aa8b04d31c5acc2e7e0eb4ed4a362f438c6b7/scons-4.9.1-py3-none-any.whl' $wheel 'd2db1a22eb6039e97cbbb0106f18f435af033d0aad190299c9688378e2810a5e'
& $py -I -m pip --disable-pip-version-check install --no-deps --no-index $wheel
Need ($LASTEXITCODE -eq 0) 'Pinned SCons install failed.'
$feed=Join-Path $scratch 'nupkgs'
[void][IO.Directory]::CreateDirectory($feed)
$ledger=Join-Path $PSScriptRoot 'packages.win-x64.sha256'
$ledgerPin='8f28b4762bc89279475aaeffa932a7031f562c63d17d824e866e418985ec1822'
Need ((Sha $ledger) -ceq $ledgerPin) 'Dependency ledger digest mismatch.'
$rows=@(Get-Content -LiteralPath $ledger)
Need ($rows.Count -eq 10) 'Unexpected Windows NativeAOT dependency count.'
foreach ($row in $rows) {
    $m=[regex]::Match($row,'^([a-f0-9]{64})  ([a-z0-9.-]+?)\.([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)\.nupkg$')
    Need $m.Success 'Malformed pinned package line.'
    $id=$m.Groups[2].Value; $version=$m.Groups[3].Value
    $file="$id.$version.nupkg"
    Grab "https://api.nuget.org/v3-flatcontainer/$id/$version/$file" (Join-Path $feed $file) $m.Groups[1].Value
}
$builder=Join-Path $PSScriptRoot 'build_windows_hosted_unsigned_candidate.ps1'
$result=@(& $builder -Repo $source -ProductCommit $sourceCommit -GodotSource $godot -EditorZip $editor -Python $py -Dotnet $dotnet -DotnetSha256 (Sha $dotnet) -PackageFeed $feed -PackageInventory $ledger -PackageInventorySha256 $ledgerPin -AngleRoot $angleRoot -AccessKitRoot $accessRoot)
$reports=@($result | Where-Object { $_ -is [Collections.IDictionary] -and $_.Contains('candidate_root') })
Need ($reports.Count -eq 1) 'No single unsigned candidate directory.'
$built=$reports[0]['candidate_root']
$exe=Join-Path $built 'AuroraFox.exe'
$proof=Join-Path $built 'provenance.json'
$details=Get-Content -Raw -LiteralPath $proof | ConvertFrom-Json
Need ($details.source_commit -ceq $sourceCommit -and $details.source_tree -ceq $sourceTree -and $details.maintenance_revision -ceq '1.6.0.2' -and $details.weights_bundled -eq $false -and
    $details.angle_archive_sha256 -ceq 'ebf94e32334b04fa76b3907727c7a69c35adb713cf0a5d194c83c7ad955217bd' -and $details.angle_link_map_sha256 -cmatch '^[a-f0-9]{64}$' -and $details.accesskit_archive_sha256 -ceq '02a08691b78fc6f8f88f6546e997b9f90b4ecbedf5ca5c621dbab144a4b18964' -and $details.accesskit_link_map_sha256 -ceq $details.angle_link_map_sha256 -and $details.signed -eq $false -and $details.product_started -eq $false -and (Sha $exe) -ceq $details.executable_sha256) 'Incorrect unsigned artifact.'
Write-Host ('TRENVOQ_1602_UNSIGNED_QUALIFICATION_SHA256='+$details.executable_sha256)
Write-Host ('TRENVOQ_1602_UNSIGNED_QUALIFICATION_BYTES='+$details.executable_bytes)
Write-Host ('TRENVOQ_1602_UNSIGNED_QUALIFICATION_SOURCE='+$details.source_commit)
Write-Host ('TRENVOQ_1602_UNSIGNED_QUALIFICATION_TREE='+$details.source_tree)
# Direct diagnostics only, no predecessor package, signing or component swap.
$artifactRoot=[IO.Path]::GetFullPath($built)
Add-Content -LiteralPath $env:GITHUB_ENV -Value @("TQ_M3620_BUILD_ROOT=$artifactRoot","TQ_M3620_INPUT_ROOT=$scratch")
& $fixtureScript -Exe $exe -ExpectedSha256 $details.executable_sha256 -Source $source
Need ((Sha $exe) -ceq $details.executable_sha256) 'Build artifact was modified.'
Write-Host 'M3730_SAME_JOB_DIRECT_GATES_OK_BEFORE_SIGNATURE'

# Same-job exact predecessor input; no engine or model downloads.
$oldZip=Join-Path $scratch 'prior-overlay.zip'
Grab 'https://github.com/Treninem/AI/releases/download/v1.6.0.1/TRENVOQ-AI-Windows-components.zip' $oldZip 'e23887ca3f179a5acd16489496a93a41ecc4429c72935ef18706b3a17f56cb92'
$offer=Join-Path $scratch 'closed-offer'
& $py (Join-Path $PSScriptRoot 'prepare.py') $built (Join-Path $PSScriptRoot 'prior') $oldZip $offer
Need ($LASTEXITCODE -eq 0) 'Exact prepared offer failed.'
& $py (Join-Path $PSScriptRoot 'bridge_preflight.py') (Join-Path $PSScriptRoot 'prior1600') (Join-Path $PSScriptRoot 'prior') --oldzip $oldZip --offer $offer
Need ($LASTEXITCODE -eq 0) 'Exact published 1600 to 1601 to 1602 bridge input failed.'
$manifest=Join-Path $offer 'update.json'
$manifestSha=Sha $manifest
Need ($manifestSha -cmatch '^[a-f0-9]{64}$') 'Offer identity missing.'
$m=Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
$r=$m.windows_components; $descriptor=$r.descriptor
$oldFile=@($r.base_files | Where-Object path -CEQ 'AuroraFox.exe')
$newFile=@($descriptor.files | Where-Object path -CEQ 'AuroraFox.exe')
Need ($m.version -ceq '1.6.0.2' -and @($m.windows_component_variants).Count -eq 7 -and $descriptor.base_version -ceq '1.6.0.1' -and $descriptor.target_commit -ceq $sourceCommit -and $oldFile.Count -eq 1 -and $newFile.Count -eq 1) 'Exact offer metadata mismatch.'
Need ($newFile[0].sha256 -ceq (Sha $exe) -and $newFile[0].size -eq (Get-Item -LiteralPath $exe).Length -and $oldFile[0].sha256 -ceq (Sha (Join-Path $offer 'prior.exe'))) 'Offer executable identity mismatch.'
$overlay=Join-Path $offer 'TRENVOQ-AI-Windows-components.zip'
Need ((Sha $overlay) -ceq $descriptor.overlay.sha256 -and (Get-Item -LiteralPath $overlay).Length -eq $descriptor.overlay.size -and $r.asset.sha256 -ceq $descriptor.overlay.sha256 -and @($r.asset.parts).Count -eq 1 -and $r.asset.parts[0].sha256 -ceq $descriptor.overlay.sha256) 'Independent offer overlay binding mismatch.'
foreach($item in @($r)+@($m.windows_component_variants)) {
    $from=@($item.base_files | Where-Object path -CNE 'AuroraFox.exe')
    $to=@($item.descriptor.files | Where-Object path -CNE 'AuroraFox.exe')
    Need ($from.Count -eq 2 -and $to.Count -eq 2 -and (ConvertTo-Json -Compress -InputObject $from) -ceq (ConvertTo-Json -Compress -InputObject $to)) 'Engine/model reuse mismatch.'
}
# Only runner-private paths and a digest pass to next step, never secret material.
Add-Content -LiteralPath $env:GITHUB_ENV -Value @("TQ_CLOSED_OFFER=$offer","TQ_EXACT_SOURCE=$source","TQ_UNSIGNED_MANIFEST_SHA=$manifestSha")
Write-Host "TRENVOQ_M3550_UNSIGNED_OFFER_INDEPENDENT_BYTE_CHECK_OK manifest_sha256=$manifestSha NO_SIGNATURE_YET NO_RELEASE NO_ARTIFACT_UPLOAD"
 
