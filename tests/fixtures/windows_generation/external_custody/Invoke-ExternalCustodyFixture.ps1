# Invoke within the reviewed existing Windows job, before any user/package action.
param(
    [Parameter(Mandatory)][string]$SourceRoot,
    [Parameter(Mandatory)][string]$ExpectedReviewCommit,
    [Parameter(Mandatory)][string]$ExpectedSdk,
    [Parameter(Mandatory)][string]$ManagedTargetBase64
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if(!$IsWindows -or $env:GITHUB_ACTIONS -cne 'true' -or
   $env:GITHUB_REPOSITORY -cne 'Treninem/AI' -or
   $env:GITHUB_REF -cne 'refs/heads/review/trenvoq-original-lease-native-proof' -or
   $ExpectedReviewCommit -cnotmatch '^[0-9a-f]{40}$' -or
   $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:GITHUB_EVENT_NAME -cne 'push' -or
   $env:GITHUB_SHA -cne $ExpectedReviewCommit){
    throw 'Exact isolated review checkout required'
}
. (Join-Path $PSScriptRoot 'Assert-TqExactCustodyReview.ps1')
Assert-TqExactCustodyReview -SourceRoot $SourceRoot -EventPath $env:GITHUB_EVENT_PATH -ExpectedHead $ExpectedReviewCommit
if($ManagedTargetBase64.Length -gt 16384){throw 'External fixture command transport exceeds bound'}
[byte[]]$ManagedTargetBytes=[Convert]::FromBase64String($ManagedTargetBase64)
if([Convert]::ToBase64String($ManagedTargetBytes) -cne $ManagedTargetBase64 -or
   $ManagedTargetBytes.Length -eq 0 -or
    [string]::IsNullOrWhiteSpace($env:RUNNER_TEMP)){throw 'Invalid controlled fixture target or runner state'}
$runner=(Get-Item -LiteralPath $env:RUNNER_TEMP)
if($runner.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Runner temp reparse forbidden'}
$id=[Guid]::NewGuid().ToString('N')
$build=Join-Path $runner.FullName ('tq-custody-build-'+$id)
$proof=Join-Path $runner.FullName ('tq-custody-proof-'+$id)
if((Test-Path -LiteralPath $proof) -or (Test-Path -LiteralPath $build)){throw 'Refuse reused fixture roots'}
$priv=[Security.Cryptography.RSA]::Create(4096)
$utf8=[Text.UTF8Encoding]::new($false)
$created=$false
try {
    function Sign([byte[]]$bytes) {
        return ,$priv.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    }
    function JsonBytes($object) {return ,$utf8.GetBytes(($object|ConvertTo-Json -Compress -Depth 20))}
    $public=[Convert]::ToBase64String($priv.ExportSubjectPublicKeyInfo())
    $buildArgs=@{SourceRoot=$SourceRoot;BuildRoot=$build;FixturePublicSpkiBase64=$public;ExpectedSdk=$ExpectedSdk}
    $images=@(& (Join-Path $PSScriptRoot 'Build-ExternalCustodyApphosts.ps1') @buildArgs)
    if($images.Count -ne 2){throw 'Unexpected disposable build output'}
    $owner=@($images|Where-Object Leaf -CEQ 'AuroraFox.exe')
    $helper=@($images|Where-Object Leaf -CEQ 'TrenvoqManagedDispatcher.exe')
    if($owner.Count -ne 1 -or $helper.Count -ne 1){throw 'Missing exact two distinct apphosts'}
    $owner=$owner[0];$helper=$helper[0]
    if($owner.Sha256 -ceq $helper.Sha256){throw "Fixture PE roles did not build distinct exact images"}
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetSecurityDescriptorSddlForm("O:$($sid)D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;$sid)")
    [void][IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($proof),$acl)
    $created=$true
    foreach($d in @('install','peer','helper','scratch')){
        [void][IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new((Join-Path $proof $d)),$acl)
    }
    $install=Join-Path $proof 'install'; $peer=Join-Path $proof 'peer'; $scratch=Join-Path $proof 'scratch'
    $ownImage=Join-Path $install 'AuroraFox.exe'
    $helperImage=Join-Path (Join-Path $proof 'helper') 'TrenvoqManagedDispatcher.exe'
    [IO.File]::Copy($owner.Path,$ownImage)
    [IO.File]::Copy($helper.Path,$helperImage)
    foreach($pair in @(@($ownImage,$owner.Sha256),@($helperImage,$helper.Sha256))){
        if((Get-FileHash -LiteralPath $pair[0] -Algorithm SHA256).Hash.ToLowerInvariant() -cne $pair[1]){
            throw 'Apphost changed between build and proof'
        }
    }
    $targetHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($ManagedTargetBytes)).ToLowerInvariant()
    $targetVersion=($utf8.GetString($ManagedTargetBytes)|ConvertFrom-Json).version
    [byte[]]$bridge=JsonBytes @{version='1.5.0.5';channel='stable';windows_components=@{descriptor=@{
        schema='trenvoq.windows.components.v1';base_version='1.5.0.4';target_version='1.5.0.5';
        files=@(@{path=$owner.Leaf;size=$owner.Bytes;sha256=$owner.Sha256})}}}
    [byte[]]$bundle=JsonBytes @{schema='trenvoq.windows.dispatcher.bundle.v2';channel='stable';bridge_version='1.5.0.5';
        bridge_sha256=$owner.Sha256;target_version=$targetVersion;target_manifest_sha256=$targetHash;
        helper=@{path=$helper.Leaf;size=$helper.Bytes;sha256=$helper.Sha256}}
    [byte[][]]$envelopes=@($bridge,(Sign $bridge),$ManagedTargetBytes,(Sign $ManagedTargetBytes),$bundle,(Sign $bundle))
    $priv.Dispose(); $priv=$null # no private key exists while starting apphosts
    $sameSources=@(Get-ChildItem -LiteralPath (Join-Path $build 'source') -Filter '*.cs' |Select-Object -ExpandProperty FullName)
    $sameSources+=Join-Path $PSScriptRoot 'ExternalCustodyFixtureEntry.cs'
    Add-Type -Path $sameSources
    [Trenvoq.Update.Native.ExternalCustodyFixtureEntry]::Run($install,$peer,$helperImage,$scratch,$envelopes,$targetVersion)
    if((Get-FileHash -LiteralPath $ownImage -Algorithm SHA256).Hash.ToLowerInvariant() -cne $owner.Sha256 -or
       (Get-FileHash -LiteralPath $helperImage -Algorithm SHA256).Hash.ToLowerInvariant() -cne $helper.Sha256){
        throw 'Controller changed an installed fixture image'
    }
    Write-Output 'TRENVOQ_WINDOWS_EXTERNAL_CUSTODY_OK separate_jobs=true owner_dead_refused=true exact_retained_lease=true workspace_unchanged=true stable_provider=false'
} finally {
    if($null -ne $priv){$priv.Dispose()}
    if($created){Remove-Item -LiteralPath $proof -Recurse -Force}
    if(Test-Path -LiteralPath $build){Remove-Item -LiteralPath $build -Recurse -Force}
}
