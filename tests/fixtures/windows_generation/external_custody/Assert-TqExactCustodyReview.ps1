# Shared exact checkout / push-event guard for the isolated Windows review job.
# Callers separately require the hosted Windows runner, exact repository/ref
# and push event; this function checks Git ancestry and real push-event fields.
function Assert-TqExactCustodyReview {
    param([Parameter(Mandatory)][string]$SourceRoot,
          [Parameter(Mandatory)][string]$EventPath,
          [Parameter(Mandatory)][string]$ExpectedHead)
    Set-StrictMode -Version Latest
    $expectedParent='2127e8e3f22c82863c08fd63bb4772552da4896f'
    $expectedMessage='Verify Windows custody with separated audited apphost restores once'
    $expectedRef='refs/heads/review/trenvoq-original-lease-native-proof'
    if($ExpectedHead -cnotmatch '^[0-9a-f]{40}$') {throw 'Exact one-shot review head syntax required'}
    $head=@(& git -C $SourceRoot rev-parse --verify HEAD)
    if($LASTEXITCODE -ne 0 -or $head.Count -ne 1 -or $head[0] -cne $ExpectedHead) {
        throw 'Exact one-shot review checked source required'
    }
    $parent=@(& git -C $SourceRoot show -s --format=%P HEAD)
    if($LASTEXITCODE -ne 0 -or $parent.Count -ne 1 -or $parent[0] -cne $expectedParent) {
        throw 'Exact one-shot review single parent required'
    }
    $available=@(& git -C $SourceRoot rev-parse --verify "$expectedParent^{commit}")
    if($LASTEXITCODE -ne 0 -or $available.Count -ne 1 -or $available[0] -cne $expectedParent) {
        throw 'Exact one-shot review parent object required'
    }
    $message=@(& git -C $SourceRoot show -s --format=%B HEAD)
    if($LASTEXITCODE -ne 0 -or ($message -join "`n").TrimEnd("`n") -cne $expectedMessage) {
        throw 'Exact one-shot review Git subject/body required'
    }
    $evt=Get-Content -LiteralPath $EventPath -Raw | ConvertFrom-Json
    if($evt.repository.full_name -cne 'Treninem/AI' -or
       $evt.ref -cne $expectedRef -or $evt.before -cne $expectedParent -or
       $evt.after -cne $ExpectedHead -or $evt.head_commit.id -cne $ExpectedHead -or
       $evt.head_commit.message -cne $expectedMessage -or $evt.forced -ne $false -or
       $evt.created -ne $false -or $evt.deleted -ne $false) {
        throw 'Exact one-shot review ancestry and source required'
    }
}
