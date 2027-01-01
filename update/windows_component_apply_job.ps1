[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InstallRoot,
    [Parameter(Mandatory=$true)][int]$ParentPid,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{64}$')][string]$JobNonce
)
# Private installed-app helper, not a release entry point. The caller verifies the
# manifest signature and scopes the sole changed managed path before creating this
# job. Local writes by other processes of the same installed-app SID are outside
# this helper's threat boundary.
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Native Windows required.' }
. (Join-Path $PSScriptRoot 'windows_component_replace.ps1')

function Read-TrenvoqCandidateInput {
    $requestPath = Join-Path $PSScriptRoot 'activate.json'
    if ((Get-Item -LiteralPath $requestPath).Length -gt 8192) { throw 'Component activation request too large.' }
    $r = [IO.File]::ReadAllText($requestPath) | ConvertFrom-Json
    if ($r -isnot [pscustomobject] -or @($r.PSObject.Properties).Count -notin @(4,5) -or
        $r.package_sha256 -cnotmatch '^[0-9a-f]{64}$' -or
        ($r.package_bytes -isnot [int] -and $r.package_bytes -isnot [long]) -or $r.package_bytes -lt 1 -or $r.package_bytes -gt 17179869184L -or
        $r.spec -isnot [pscustomobject] -or $r.job_nonce -cne $JobNonce) { throw 'Invalid component activation request.' }
    $parsed = @{}
    foreach ($field in $r.spec.PSObject.Properties) { $parsed[$field.Name] = $field.Value }
    Assert-TrenvoqComponentReplaceSpec $parsed
    if ($parsed.nonce -cne $JobNonce) { throw 'Activation nonce mismatch.' }
    $previous = $null
    if ($r.PSObject.Properties['previous']) {
        if ($r.previous -isnot [pscustomobject]) { throw 'Invalid predecessor spec.' }
        $previous = @{}
        foreach ($field in $r.previous.PSObject.Properties) { $previous[$field.Name] = $field.Value }
        Assert-TrenvoqComponentReplaceSpec $previous
    } elseif (@($r.PSObject.Properties).Count -ne 4) { throw 'Unexpected component activation fields.' }
    return @{spec=$parsed; previous=$previous; digest=$r.package_sha256; size=[long]$r.package_bytes}
}

$install = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
$app = Join-Path $install 'AuroraFox.exe'
$resolved = Read-TrenvoqCandidateInput
$spec = $resolved.spec
$package = Join-Path $PSScriptRoot 'overlay.zip'
$proofPath = Join-Path $PSScriptRoot 'signed-input.bin'
if ((Get-Item -LiteralPath $proofPath).Length -gt 8396808) { throw 'Signed activation input too large.' }
$signedInput = [IO.File]::ReadAllBytes($proofPath)
if ($signedInput.Length -lt 137) { throw 'Missing original signed activation input.' }
$bodyBytes = [BitConverter]::ToUInt32($signedInput,0)
$sigBytes = [BitConverter]::ToUInt32($signedInput,4)
if ($bodyBytes -lt 1 -or $bodyBytes -gt 8388608 -or $sigBytes -lt 128 -or $sigBytes -gt 8192 -or
    8L + $bodyBytes + $sigBytes -ne $signedInput.Length) { throw 'Malformed signed activation input.' }
$sha = [Security.Cryptography.SHA256]::Create()
try { $verified = ([BitConverter]::ToString($sha.ComputeHash($signedInput,8,[int]$bodyBytes))).Replace('-','').ToLowerInvariant() }
finally { $sha.Dispose() }
if ($verified -cne $spec.manifest_sha256) { throw 'Activation input no longer matches the app-verified manifest.' }
$stateOut = Join-Path $PSScriptRoot 'status.json'
$ready = Join-Path $PSScriptRoot 'ready-to-quit.json'
function Test-TrenvoqOwnerSignal([string]$Name) {
    $record=Read-TrenvoqComponentRecord (Join-Path $PSScriptRoot $Name)
    if ($null -eq $record) { return $false }
    $signal=ConvertFrom-Json -InputObject $record
    if ($signal -isnot [pscustomobject] -or @($signal.PSObject.Properties).Count -ne 2 -or
        $signal.nonce -cne $JobNonce -or $signal.pid -ne $PID) { throw 'Invalid owner signal.' }
    return $true
}
$target = @([ordered]@{path='AuroraFox.exe';size=$spec.new_bytes;sha256=$spec.new_sha256})
$targetJson = ConvertTo-Json -Compress -InputObject $target
$parent = [Diagnostics.Process]::GetProcessById($ParentPid)
$child = $null; $lease=$null; $didBegin=$false; $didExit=$false; $isCommitted=$false
try {
    # Release the process only after retaining a handle to the exact owner.
    $null = $parent.Handle
    if ($parent.HasExited -or -not [string]::Equals($parent.MainModule.FileName,$app,[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Activation owner is not the expected running application.'
    }
    Initialize-TrenvoqComponentReplaceIO
    if (Test-TrenvoqOwnerSignal 'cancel-request.json') { throw 'Owner cancelled before staging.' }
    $stageArgs = @{InstallRoot=$install;Package=$package;PackageSize=$resolved.size;PackageSha256=$resolved.digest
        VerifiedTargetJson=$targetJson;ChangedPathsJson='["AuroraFox.exe"]';VerifiedAppPathsJson='["AuroraFox.exe"]';Mode='ExecutableOnly'}
    $staged = & (Join-Path $PSScriptRoot 'windows_component_stage.ps1') @stageArgs | ConvertFrom-Json
    if ($staged.ok -ne $true -or $staged.phase -cne 'VerifyStaging' -or @($staged.files).Count -ne 1 -or
        $staged.files[0].sha256 -cne $spec.new_sha256) { throw 'The verified executable stage is not ready.' }
    $open = @{InstallRoot=$install;StageRoot=$staged.staged_root;VerifiedSpec=$spec}
    if ($null -ne $resolved.previous) { $open.VerifiedPrevious=$resolved.previous }
    if (Test-TrenvoqOwnerSignal 'cancel-request.json') { throw 'Owner cancelled after staging.' }
    $lease = Open-TrenvoqComponentReplaceLease @open -PreviewOnly
    # Refuse a stale base or unresolved older transaction while the app is
    # still running. Begin repeats this preflight under the same lease.
    $expectedOld = "$($spec.old_bytes):$($spec.old_sha256)"
    if ([TrenvoqComponentReplaceIO]::Seen($lease.Live) -cne $expectedOld -or
        (Test-Path -LiteralPath $lease.Prepared) -or (Test-Path -LiteralPath $lease.Committed) -or
        (Test-Path -LiteralPath $lease.Restored) -or (Test-Path -LiteralPath $lease.Backup)) {
        throw 'No exact clean component base; the application stays open.'
    }
    if (Test-Path -LiteralPath (Join-Path $lease.Root 'signed-input.bin')) { throw 'Unexpected signed-input evidence.' }
    foreach ($candidatePath in @($lease.Live,$lease.Stage,$lease.Prepared,$lease.Backup,$lease.Receipt)) {
        if ($candidatePath.Length -gt 240) { throw 'Component path is too long; the application stays open.' }
    }
    if (Test-TrenvoqOwnerSignal 'cancel-request.json') { throw 'Owner cancelled before handoff.' }
    Write-TrenvoqComponentRecord $ready (ConvertTo-Json -Compress -InputObject @{nonce=$JobNonce;pid=$PID})
    $ownerDeadline=[Diagnostics.Stopwatch]::StartNew()
    $consentAcknowledged=$false
    while (-not $parent.HasExited -and $ownerDeadline.Elapsed.TotalSeconds -lt 30) {
        if (Test-TrenvoqOwnerSignal 'cancel-request.json') { throw 'Owner cancelled before exit.' }
        if (-not $consentAcknowledged -and (Test-TrenvoqOwnerSignal 'owner-quit.json')) {
            Write-TrenvoqComponentRecord (Join-Path $PSScriptRoot 'owner-ack.json') (ConvertTo-Json -Compress -InputObject @{nonce=$JobNonce;pid=$PID})
            $consentAcknowledged=$true
            $ownerDeadline.Restart()
        }
        $null=$parent.WaitForExit(100)
    }
    if (-not $parent.HasExited) { throw 'Application did not close when ready for component activation.' }
    if (-not $consentAcknowledged -or (Test-TrenvoqOwnerSignal 'cancel-request.json') -or -not (Test-TrenvoqOwnerSignal 'owner-quit.json')) {
        throw 'Application closed without activation consent.'
    }
    $didExit=$true
    Complete-TrenvoqComponentReplaceLeaseReservation -Lease $lease -VerifiedPrevious $resolved.previous
    $savedProof = [IO.File]::Open((Join-Path $lease.Root 'signed-input.bin'),'CreateNew','Write','None')
    try { $savedProof.Write($signedInput,0,$signedInput.Length); $savedProof.Flush($true) }
    finally { $savedProof.Dispose() }
    $didBegin=$true
    $activation = Invoke-TrenvoqComponentReplace -Lease $lease -Action Begin
    if ($activation.state -cne 'await_bound_startup') { throw 'No verified replacement process may be launched.' }
    $childArgs = @('--','--trenvoq-component-ready',$activation.version,$activation.nonce)
    $generation = [IO.Path]::GetFileName($lease.Root)
    if ($generation -cmatch '^generation-000[1-8]$') { $childArgs += $generation }
    $child = Start-Process -FilePath $activation.executable -WorkingDirectory $install -PassThru -ArgumentList $childArgs
    $deadline = [Diagnostics.Stopwatch]::StartNew()
    while (-not $child.HasExited -and $deadline.Elapsed.TotalSeconds -lt 90 -and -not (Test-Path -LiteralPath $activation.receipt -PathType Leaf)) {
        Start-Sleep -Milliseconds 100
    }
    if ($child.HasExited) { throw "Bound startup proof not verified. Candidate exited (code $($child.ExitCode))." }
    if (-not (Test-Path -LiteralPath $activation.receipt -PathType Leaf)) {
        throw 'Bound startup proof not verified. Deadline elapsed without readiness receipt.'
    }
    $accepted = Invoke-TrenvoqComponentReplace -Lease $lease -Action Accept -Candidate $child
    if ($accepted.state -cne 'committed') { throw 'Updater could not commit the component change.' }
    $isCommitted=$true
    Write-TrenvoqComponentRecord $stateOut (ConvertTo-Json -Compress -InputObject @{nonce=$JobNonce;state='updated';process_id=$child.Id})
} catch {
    $reason=$_.Exception.Message
    try {
        # Only the exact Process owned by this invocation may be stopped.
        # Unknown process/filesystem state retains all native evidence.
        if (-not $isCommitted -and $child -and -not $child.HasExited) { $child.Kill(); $null=$child.WaitForExit(10000) }
        if (-not $isCommitted -and $didBegin -and $didExit -and (!$child -or $child.HasExited)) {
            $restored = Invoke-TrenvoqComponentReplace -Lease $lease -Action Recover
            if ($restored.state -ceq 'old_ready_to_relaunch') { $null = Start-Process -FilePath $restored.executable -WorkingDirectory $install }
        }
        if (-not $isCommitted -and $didExit -and -not $didBegin -and
            ([TrenvoqComponentReplaceIO]::Seen($lease.Live)) -ceq $expectedOld -and
            -not (Test-Path -LiteralPath $lease.Prepared) -and -not (Test-Path -LiteralPath $lease.Backup)) {
            $null=Start-Process -FilePath $lease.Live -WorkingDirectory $install
        }
        if (-not (Test-Path -LiteralPath $stateOut)) {
            Write-TrenvoqComponentRecord $stateOut (ConvertTo-Json -Compress -InputObject @{nonce=$JobNonce;state='failed';message=$reason})
        }
    } catch { Write-Error -ErrorAction Continue $_ }
    throw "Component activation did not complete: $reason"
} finally {
    if ($child) { $child.Dispose() }
    if ($parent) { $parent.Dispose() }
    if ($lease) { Close-TrenvoqComponentReplaceLease -Lease $lease }
}
